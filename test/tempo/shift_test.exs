defmodule Tempo.ShiftTest do
  use ExUnit.Case, async: true

  import Tempo.Sigils

  alias Tempo.ConversionError
  alias Tempo.Duration
  alias Tempo.Interval
  alias Tempo.IntervalSet
  alias Tempo.Spans

  # Shifting: one arithmetic over values, spans, sets and masks, with and
  # without a year, and through free time (`plans/architecture-redesign.md`,
  # section 7.5 and section 17).

  # Spans whose ends are written to each calendar unit, in a year of the
  # calendar's own, and steps of a fixed length.
  @ends [
    {[], [year: 1]},
    {[month: 3], [month: 4]},
    {[quarter: 1], [quarter: 2]},
    {[week: 12], [week: 13]},
    {[day_of_year: 60], [day_of_year: 88]},
    {[month: 3, day: 27], [month: 3, day: 29]},
    {[month: 3, day: 27, hour: 9], [month: 3, day: 29]}
  ]

  @steps [[hour: 1], [hour: -1], [minute: 30], [second: 1]]

  defp shifted(value, by) do
    Tempo.shift(value, by)
    |> ok()
  end

  defp span(from, to, calendar, zone) do
    Interval.new(from: value(from, calendar, zone), to: value(to, calendar, zone))
    |> ok()
  end

  # `[year: 1]` is a year on from the calendar's year.
  defp value([year: later], calendar, zone) when later < 10 do
    placed([year: year(calendar) + later], calendar, zone)
  end

  defp value(units, calendar, zone) do
    placed(Keyword.put_new(units, :year, year(calendar)), calendar, zone)
  end

  defp placed(units, calendar, nil) do
    Tempo.new([calendar: calendar] ++ units)
    |> ok()
  end

  defp placed(units, calendar, zone) do
    Tempo.new([calendar: calendar, zone: zone] ++ units)
    |> ok()
  end

  defp year(Calendrical.Hebrew) do
    5786
  end

  defp year(_gregorian) do
    2026
  end

  defp extent(span) do
    span
    |> Spans.extent()
    |> ok()
  end

  defp moved({start, stop}, step) do
    ticks =
      step
      |> Duration.new!()
      |> Duration.to_microseconds()
      |> ok()

    {start + ticks, stop + ticks}
  end

  defp ok({:ok, value}) do
    value
  end

  # One showing of a reading in Amsterdam, named by the zone's abbreviation then.
  defp amsterdam(naive, abbreviation) do
    case DateTime.from_naive(naive, "Europe/Amsterdam", Tz.TimeZoneDatabase) do
      {:ok, datetime} -> datetime
      {:ambiguous, first, second} -> Enum.find([first, second], &(&1.zone_abbr == abbreviation))
    end
  end

  describe "a value" do
    test "is moved at its resolution, extended to the duration's finest unit" do
      assert shifted(~o"2026-06-15", day: 1) == ~o"2026-06-16"
      assert shifted(~o"2026", day: 1) == ~o"2026-01-02"
      assert shifted(~o"2026", hour: 1) == ~o"2026-01-01T01"
      assert shifted(~o"2026-06-15T10:30", hour: 1) == ~o"2026-06-15T11:30"
    end

    test "a part of a second is extended to the duration's finer part" do
      assert Tempo.shift(~o"2026-06-15T10:00:00.5", ~o"PT0.25S") ==
               {:ok, ~o"2026-06-15T10:00:00.75"}
    end

    test "counts years and months through the calendar, with the day clamped" do
      assert shifted(~o"2026-01-31", month: 1) == ~o"2026-02-28"
      assert shifted(~o"2024-02-29", year: 1) == ~o"2025-02-28"
      assert shifted(~o"2026-06-15T10:30", month: 1) == ~o"2026-07-15T10:30"
    end

    test "stays on its own axis" do
      assert shifted(~o"2026-W25", day: 1) == ~o"2026Y25W2K"
      assert shifted(~o"2026Y25W3K", day: 1) == ~o"2026Y25W4K"
      assert shifted(~o"2026Y25W7K", day: 1) == ~o"2026Y26W1K"
      assert shifted(~o"2026Y100O", day: 1) == ~o"2026Y101O"
      assert shifted(~o"2026Y-1M15D", day: 1) == ~o"2026Y12M16D"
    end

    test "moves the clock as elapsed time in its zone" do
      assert shifted(~o"2026-03-29T01:30[Europe/Paris]", hour: 1) ==
               ~o"2026-03-29T03:30[Europe/Paris]"

      assert shifted(~o"2026-03-28T10:00[Europe/Paris]", day: 1) ==
               ~o"2026-03-29T10:00[Europe/Paris]"

      assert shifted(~o"2026-06-15T10Z", hour: 1) == ~o"2026-06-15T11Z"
    end

    test "carries its annotations and qualifications" do
      assert shifted(~o"2018±2Y6M15D", day: 1) == ~o"2018±2Y6M16D"
      assert shifted(~o"1950S2Y6M", month: 1) == ~o"1950S2Y7M"
      assert shifted(~o"2026Y6~M15DT10H", day: 1) == ~o"2026Y6~M16DT10H"
    end

    test "is shifted by a duration, its text or its units alike" do
      by_units = shifted(~o"2026-06-15T10:30", day: 1)
      assert shifted(~o"2026-06-15T10:30", ~o"P1D") == by_units
      assert shifted(~o"2026-06-15T10:30", "P1D") == by_units
    end

    test "ending in a group is not counted from" do
      assert {:error, %ConversionError{reason: :group}} = Tempo.shift(~o"2026Y2G3MU", day: 1)
    end
  end

  describe "a value with no year" do
    test "is shifted when every year agrees" do
      assert shifted(~o"1M31D", day: 1) == ~o"2M1D"
      assert shifted(~o"6M", day: 1) == ~o"6M2D"
      assert shifted(~o"15D", day: 1) == ~o"16D"
      assert shifted(~o"1M31D", year: 1) == ~o"1M31D"
      assert shifted(~o"T23:00", hour: 2) == ~o"T01:00"
      assert shifted(~o"T10", minute: 30) == ~o"T10:30"
      assert shifted(~o"7K", day: 1) == ~o"1K"
      assert shifted(~o"X*Y6M15D", day: 1) == ~o"X*Y6M16D"
    end

    test "is an error when the answer depends on the year" do
      assert {:error, %ConversionError{reason: :needs_a_year}} = Tempo.shift(~o"1M31D", month: 1)
      assert {:error, %ConversionError{reason: :needs_a_year}} = Tempo.shift(~o"2M28D", day: 1)
    end
  end

  describe "a value that names several" do
    test "is one value where its units hold them all" do
      assert shifted(~o"2026Y6M{1,15}D", day: 1) == ~o"2026Y6M{2,16}D"
      assert shifted(~o"2026Y6M{1..5}D", day: 1) == ~o"2026Y6M{2..6}D"
      assert shifted(~o"2026Y{6,7}M15D", month: 1) == ~o"2026Y{7,8}M15D"
      assert shifted(~o"2026Y{6,7}M", month: 1) == ~o"2026Y{7,8}M"
      assert shifted(~o"{2026,2027}Y", year: 1) == ~o"{2027,2028}Y"
      assert shifted(~o"{2026,2027}Y12M31D", day: 1) == ~o"{2027,2028}Y1M1D"
      assert shifted(~o"2026Y{6,7}M{1,15}D", day: 1) == ~o"2026Y{6,7}M{2,16}D"
      assert shifted(~o"2026Y6M15DT{9,17}H", hour: 1) == ~o"2026Y6M15DT{10,18}H"
      assert shifted(~o"2026Y{6,7}M30D", day: 1) == ~o"2026Y7M{1,31}D"
      assert shifted(~o"2026Y{1..-1}M15DT10HZ", day: 1) == ~o"2026Y{1..-1}M16DT10HZ"
    end

    test "is one value once where several land on it" do
      assert shifted(~o"2026Y1M{28..31}D", month: 1) == ~o"2026Y2M28D"
      assert shifted(~o"2024Y2M{28,29}D", year: 1) == ~o"2025Y2M28D"
    end

    test "is a set of the values where no one value holds them" do
      assert shifted(~o"2026Y6M{15,30}D", day: 1) == ~o"{2026-06-16,2026-07-01}"
      assert shifted(~o"2026Y{11,12}M", month: 1) == ~o"{2026-12,2027-01}"
    end

    test "carries a margin of error and significant digits" do
      assert shifted(~o"2018±2Y6M{1,15}D", day: 1) == ~o"2018±2Y6M{2,16}D"
      assert shifted(~o"2018±2Y6M{1,15}D", month: 1) == ~o"2018±2Y7M{1,15}D"
      assert shifted(~o"1950S2Y6M{1,15}D", day: 1) == ~o"1950S2Y6M{2,16}D"
    end
  end

  describe "a mask" do
    test "stays where the shift passes it by" do
      assert shifted(~o"2026Y6MX*D", hour: 1) == ~o"2026Y6MX*DT1H"
      assert shifted(~o"2026Y6M1XD", hour: 1) == ~o"2026Y6M1XDT1H"
      assert shifted(~o"2026YXXM", day: 1) == ~o"2026YXXM2D"
      assert shifted(~o"2026YXXM15D", day: 1) == ~o"2026YXXM16D"
      assert shifted(~o"202XY", month: 1) == ~o"202XY2M"
      assert shifted(~o"202XY6M15D", day: 1) == ~o"202XY6M16D"
      assert shifted(~o"2026Y6M15DTX*H", minute: 1) == ~o"2026Y6M15DTX*H1M"
      assert shifted(~o"2026Y25WX*K", hour: 1) == ~o"2026Y25WX*KT1H"
    end

    test "is one of the values it lands on where the shift carries it" do
      assert shifted(~o"2026Y6M1XD", day: 1) == ~o"[2026Y6M11D..2026Y6M20D]"
      assert shifted(~o"202XY", year: 1) == ~o"[2021Y..2030Y]"
      assert shifted(~o"2026Y2XW", week: 1) == ~o"[2026Y21W..2026Y30W]"
      assert %Tempo{form: {:one, members}} = shifted(~o"2026Y6MX*D", day: 1)
      assert Enum.count(members) == 30
    end
  end

  describe "a span" do
    test "has both its ends moved" do
      assert shifted(~o"2026-01/2026-03", month: 1) == ~o"2026-02/2026-04"
      assert shifted(~o"2026/2028", year: -1) == ~o"2025/2027"
      assert shifted(~o"2026-06-15T10/2026-06-16", day: 2) == ~o"2026-06-17T10/2026-06-18"

      assert shifted(~o"2026-06-15T10:30/2026-06-15T12:45", day: 1) ==
               ~o"2026-06-16T10:30/2026-06-16T12:45"
    end

    test "keeps its length in days a month or a year on" do
      assert shifted(~o"2026-01-29/2026-01-31", month: 1) == ~o"2026-02-28/2026-03-02"
    end

    test "keeps a duration end, an open end and a count" do
      assert shifted(~o"2026-06-01/P1M", month: 1) == ~o"2026-07-01/P1M"
      assert shifted(~o"P1M/2026-07-01", day: 1) == ~o"P1M/2026-07-02"
      assert shifted(~o"2026-06-01/..", day: 1) == ~o"2026-06-02/.."
      assert shifted(~o"../2026-06-01", day: 1) == ~o"../2026-06-02"
      assert shifted(~o"R3/2026-06-01/P1D", day: 1) == ~o"R3/2026-06-02/P1D"
    end

    test "and a set are moved member by member" do
      assert shifted(~o"{2026-01,2026-03}", month: 1) == ~o"{2026-02,2026-04}"

      assert shifted(~o"{2026-01-10/2026-01-12,2026-03-10/2026-03-12}", hour: 1) ==
               ~o"{2026-01-10T01/2026-01-13T01,2026-03-10T01/2026-03-13T01}"
    end

    # An end written to a calendar unit is read through it (law 9), so a step
    # finer than that unit moves the moment it closes at.
    test "keeps its last day, week or month under a finer step" do
      assert shifted(~o"2026-06-15/2026-06-17", hour: 1) == ~o"2026-06-15T01/2026-06-18T01"
      assert shifted(~o"2026-06-15/2026-06-17", hour: -1) == ~o"2026-06-14T23/2026-06-17T23"
      assert shifted(~o"2026-06-15/2026-06-15", hour: 1) == ~o"2026-06-15T01/2026-06-16T01"
      assert shifted(~o"2026-06-15T09/2026-06-17", hour: 1) == ~o"2026-06-15T10/2026-06-18T01"
      assert shifted(~o"2026-06/2026-08", day: 1) == ~o"2026-06-02/2026-09-01"
      assert shifted(~o"2026-06/2026-08", month: 1, day: 1) == ~o"2026-07-02/2026-10-01"
      assert shifted(~o"2026-W25/2026-W26", day: 1) == ~o"2026-W25-2/2026-W27-1"
      assert shifted(~o"2026/2027", month: 1) == ~o"2026-02/2028-01"
      assert shifted(~o"2026Y1q/2026Y2q", month: 1) == ~o"2026-02/2026-07"
      assert shifted(~o"6M/8M", day: 1) == ~o"6M2D/9M1D"
    end

    test "with several values at an end keeps the last period of each" do
      assert shifted(~o"2018Y5M1D/2018Y5M{20,25}D", hour: 1) ==
               ~o"2018Y5M1DT1H/2018Y5M{21,26}DT1H"

      assert shifted(~o"2018Y5M1D/2018Y5M{20,25}D", month: 1) ==
               ~o"{2018-06-01/2018-06-20,2018-06-01/2018-06-25}"
    end

    test "of a length from several values is moved as it is written" do
      assert shifted(~o"2026Y6M{1,15}D/P1M", month: 1) == ~o"2026Y7M{1,15}D/P1M"
      assert shifted(~o"R3/2026Y6MXXD/P1M", month: 1) == ~o"R3/2026Y7MXXD/P1M"
      assert {:ok, _several} = Tempo.shift(~o"R/2026Y6M{1,15}D/P1M/2026-12", day: -1)
    end

    test "keeps its length under an exact step, whatever its ends are written to" do
      for calendar <- [Calendar.ISO, Calendrical.Hebrew],
          zone <- [nil, "Europe/Paris", "Australia/Lord_Howe"],
          {from, to} <- @ends,
          step <- @steps do
        span = span(from, to, calendar, zone)

        assert {step, extent(shifted(span, step))} ==
                 {step, moved(extent(span), step)}
      end
    end

    test "of weeks keeps its days a month and a day on" do
      span = span([year: 5786, week: 12], [year: 5786, week: 13], Calendrical.Hebrew, nil)

      assert Tempo.duration(shifted(span, month: 1, day: 1)) == ~o"P14D"
    end
  end

  describe "a quarter" do
    test "moved by months is a quarter where one begins, and else a month" do
      assert shifted(~o"2026Y1q", month: 3) == ~o"2026Y2q"
      assert shifted(~o"2026Y1q", month: 1) == ~o"2026-02"
      assert shifted(~o"2026Y1q", month: -1) == ~o"2025-12"
      assert shifted(~o"2026Y1q", year: 1) == ~o"2027Y1q"
      assert shifted(~o"1q", month: 1) == ~o"2M"
    end

    test "moved by the clock is an hour of its first day" do
      assert shifted(~o"2026Y2q", hour: 1) == ~o"2026-04-01T01"
      assert shifted(~o"2026Y2q", month: 1, hour: 1) == ~o"2026-05-01T01"
    end

    test "of a leap year may hold four months, all of them kept at a span's end" do
      assert shifted(~o"5784Y1q/5784Y2q[u-ca=hebrew]", day: 1) ==
               ~o"5784Y1M2D/5784Y8M1D[u-ca=hebrew]"
    end
  end

  describe "a recurrence" do
    test "keeps its occurrences under a step finer than its end" do
      for {recurrence, step} <- [
            {~o"R/2026-06-15/P1D/2026-06-20", [hour: 1]},
            {~o"R/2026-06/P1M/2026-08", [day: 1]},
            {~o"R/2026-06-15/P1D/2026-06", [day: 1]},
            {~o"R/2026-06-15T00/PT6H/2026-06-20", [minute: 30]},
            {~o"R/2026-06-15T00:00/PT30M/2026-06-20", [hour: 1]},
            {~o"R/2026-06-15T00:00/PT30M/2026-06-20", [minute: -45]}
          ] do
        expected = Enum.map(recurrence, &shifted(&1, step))
        occurrences = Enum.to_list(shifted(recurrence, step))

        assert Enum.count(occurrences) == Enum.count(expected)
        assert Tempo.equal?(List.last(occurrences), List.last(expected))
      end
    end
  end

  describe "skipping a busy set" do
    @meeting ~o"2026-06-15T10:00/2026-06-15T11:00"

    test "a clear path is a plain shift" do
      assert shifted(~o"2026-06-15T07:00", hour: 1, skipping: @meeting) == ~o"2026-06-15T08:00"
    end

    test "a busy span in the path costs nothing to cross" do
      assert shifted(~o"2026-06-15T09:30", hour: 1, skipping: @meeting) == ~o"2026-06-15T11:30"
    end

    test "consuming exactly the free run lands on the busy start" do
      assert shifted(~o"2026-06-15T09:00", hour: 1, skipping: @meeting) == ~o"2026-06-15T10:00"
    end

    test "an origin inside a busy span first moves to its end" do
      assert shifted(~o"2026-06-15T10:30", minute: 30, skipping: @meeting) == ~o"2026-06-15T11:30"

      assert shifted(~o"2026-06-15T10:30", second: 0, skipping: @meeting) ==
               ~o"2026-06-15T11:00:00"
    end

    test "the exclusive end of a busy span is free" do
      assert shifted(~o"2026-06-15T11:00", minute: 15, skipping: @meeting) == ~o"2026-06-15T11:15"
    end

    test "a negative duration walks backward through free time" do
      assert shifted(~o"2026-06-15T11:30", hour: -1, skipping: @meeting) == ~o"2026-06-15T09:30"

      assert shifted(~o"2026-06-15T10:30", minute: -15, skipping: @meeting) ==
               ~o"2026-06-15T09:45"

      arrived = shifted(~o"2026-06-15T09:30", hour: 1, skipping: @meeting)
      assert shifted(arrived, hour: -1, skipping: @meeting) == ~o"2026-06-15T09:30"
    end

    test "a day of free time jumps whole busy days" do
      busy_days = [~o"2026-06-16", ~o"2026-06-17"]
      assert shifted(~o"2026-06-15T20:00", day: 1, skipping: busy_days) == ~o"2026-06-18T20:00"
    end

    test "a date steps from free day to free day" do
      weekend = ~o"{2026-06-13,2026-06-14,2026-06-15}"
      assert shifted(~o"2026-06-12", day: 1, skipping: weekend) == ~o"2026-06-16"
      assert shifted(~o"2026-06-12", week: 1, skipping: weekend) == ~o"2026-06-22"
    end

    test "a bounded recurrence is a busy set" do
      busy = ~o"R2/2026-01-04T23:00/PT1H"
      assert shifted(~o"2026-01-04T22:00", hour: 4, skipping: busy) == ~o"2026-01-05T04:00"
    end

    test "a month or a year of free time has no fixed length" do
      assert {:error, %ConversionError{reason: {:inexact, :month}}} =
               Tempo.shift(~o"2026-06-15T09:30", month: 1, skipping: @meeting)
    end
  end

  describe "trunc, round, extend, at_resolution and split" do
    test "truncate to a unit the value is written in or lies within" do
      assert Tempo.trunc(~o"2022-11-21T09:30:00", :year) == {:ok, ~o"2022"}
      assert Tempo.trunc(~o"2026Y25W3K", :month) == {:ok, ~o"2026-06"}
      assert Tempo.trunc(~o"2026", :month) == {:ok, ~o"2026"}
      assert Tempo.trunc(~o"6M15D", :month) == {:ok, ~o"6M"}

      assert Tempo.trunc(~o"2026-06-15T10/2026-06-15T17", :day) ==
               {:ok, ~o"2026-06-15/2026-06-15"}

      assert {:error, %ConversionError{reason: :needs_a_year}} = Tempo.trunc(~o"6M15D", :week)
    end

    test "round to the nearer period" do
      assert Tempo.round(~o"2022-11-21T09:30:00") == {:ok, ~o"2022-11-21"}
      assert Tempo.round(~o"2022-11-21", :year) == {:ok, ~o"2023"}
      assert Tempo.round(~o"2026-01-16", :month) == {:ok, ~o"2026-01"}
      assert Tempo.round(~o"2026-08-16T10:00:00", :week) == {:ok, ~o"2026-W34"}

      assert {:error, %ConversionError{reason: {:finer_than_written, :day}}} =
               Tempo.round(~o"2026", :day)

      assert {:error, %ConversionError{reason: :several}} = Tempo.round(~o"2026Y6MXD", :month)
    end

    test "extend to the next unit, or down to one" do
      assert Tempo.extend(~o"2026-W25") == {:ok, ~o"2026Y25W{1..7}K"}
      assert Tempo.extend(~o"T10") == {:ok, ~o"T10H{0..59}M"}
      assert Tempo.extend(~o"2026-06-15", :hour) == {:ok, ~o"2026Y6M15DT{0..23}H"}

      assert {:error, %ConversionError{reason: :no_finer_unit}} =
               Tempo.extend(~o"2026-06-15T10:30:45")
    end

    test "extend refuses what is no unit, naming it" do
      for unit <- [:bogus, "day", ~o"P2D"] do
        assert {:error, %ArgumentError{message: message}} = Tempo.extend(~o"2026-06-15", unit)
        assert message =~ "is not a unit of a value"
      end
    end

    test "split keeps what each part carries" do
      assert Tempo.split(~o"2026-06~-15") == {~o"2026-06~-15", nil}
      assert {:error, %ConversionError{}} = Tempo.split(~o"2026-06-15/2026-06-16")
    end

    test "extend on the value's own axis, and to another axis as the period it starts in" do
      assert Tempo.at_resolution(~o"2027", :day_of_week) == {:ok, ~o"2027-W01-1"}
      assert Tempo.at_resolution(~o"20C", :decade) == {:ok, ~o"200J"}
      assert Tempo.at_resolution(~o"2026", :quarter) == {:ok, ~o"2026Y33M"}
      assert Tempo.at_resolution(~o"2026-W23", :second) == {:ok, ~o"2026-W23-1T00:00:00"}
      assert Tempo.at_resolution(~o"2026-166", :minute) == {:ok, ~o"2026-166T00:00"}
      assert Tempo.at_resolution(~o"2026-06", :week) == {:ok, ~o"2026-W23"}
      assert Tempo.at_resolution(~o"2026-06", :day_of_year) == {:ok, ~o"2026-152"}
      assert Tempo.at_resolution(~o"2026Y34M", :day) == {:ok, ~o"2026-04-01"}

      assert {:error, %ConversionError{reason: :needs_a_year}} =
               Tempo.at_resolution(~o"6M", :week)

      assert {:error, %ConversionError{reason: :several}} =
               Tempo.at_resolution(~o"2026Y{6,7}M", :week)
    end

    test "a span written at a finer unit keeps the last of it in its end" do
      summer = ~o"2026-06/2026-08"

      assert Tempo.at_resolution(summer, :day) == {:ok, ~o"2026-06-01/2026-08-31"}
      assert Tempo.at_resolution(summer, :hour) == {:ok, ~o"2026-06-01T00/2026-09-01T00"}
      assert Tempo.at_resolution(summer, :week) == {:ok, ~o"2026-W23/2026-W36"}
      assert Tempo.at_resolution(~o"2026/2027", :quarter) == {:ok, ~o"2026Y1q/2027Y4q"}
      assert Tempo.at_resolution(~o"6M/8M", :day) == {:ok, ~o"6M1D/8M31D"}

      assert Tempo.at_resolution(~o"R/2026-06/P1M/2026-08", :day) ==
               {:ok, ~o"R/2026-06-01/P1M/2026-08-31"}
    end

    test "a season or a traditional month is named only by a value written in one" do
      {:ok, hebrew} = Tempo.to_calendar(~o"2026-06-15", Calendrical.Hebrew)

      for {value, unit} <- [{~o"2026-06-15", :season}, {hebrew, :traditional_month}] do
        assert {:error, %ConversionError{reason: {:not_written_in, ^unit}}} =
                 Tempo.trunc(value, unit)

        assert {:error, %ConversionError{reason: {:not_written_in, ^unit}}} =
                 Tempo.round(value, unit)

        assert {:error, %ConversionError{reason: {:not_written_in, ^unit}}} =
                 Tempo.at_resolution(value, unit)
      end

      # A year begins in neither, and is coarser than both.
      for unit <- [:season, :traditional_month] do
        assert {:error, %ConversionError{reason: {:not_written_in, ^unit}}} =
                 Tempo.at_resolution(~o"2026", unit)

        assert Tempo.trunc(~o"2026", unit) == {:ok, ~o"2026"}
      end

      assert Tempo.trunc(~o"2026Y22M", :season) == {:ok, ~o"2026Y22M"}
    end
  end

  describe "a change of the clock" do
    test "the clock part of a duration is elapsed time, the date part the wall clock's" do
      noon = ~o"2024-03-09T12:00[America/New_York]"

      assert Tempo.shift(noon, ~o"P1D") == {:ok, ~o"2024-03-10T12:00[America/New_York]"}
      assert Tempo.shift(noon, ~o"PT24H") == {:ok, ~o"2024-03-10T13:00[America/New_York]"}
      assert Tempo.shift(noon, hour: 24) == {:ok, ~o"2024-03-10T13:00[America/New_York]"}
      assert Tempo.shift(noon, ~o"P1DT1H") == {:ok, ~o"2024-03-10T13:00[America/New_York]"}

      assert Tempo.shift(~o"2024-03-10T13:00[America/New_York]", ~o"-PT24H") == {:ok, noon}

      assert Tempo.shift(~o"2024-11-02T12:00[America/New_York]", ~o"PT24H") ==
               {:ok, ~o"2024-11-03T11:00[America/New_York]"}
    end

    test "a day back across the clock going back is the same time yesterday (elixir#16051)" do
      evening = ~o"2026-10-25T21:30[Europe/Amsterdam]"

      assert Tempo.shift(evening, day: -1) == {:ok, ~o"2026-10-24T21:30[Europe/Amsterdam]"}
      assert Tempo.shift(evening, hour: -24) == {:ok, ~o"2026-10-24T22:30[Europe/Amsterdam]"}
      assert Tempo.shift(evening, hour: -25) == {:ok, ~o"2026-10-24T21:30[Europe/Amsterdam]"}
    end

    test "a day onto a reading the clock skips is read by the offset before it" do
      assert Tempo.shift(~o"2026-03-28T02:30[Europe/Amsterdam]", day: 1) ==
               {:ok, ~o"2026-03-29T03:30[Europe/Amsterdam]"}
    end

    test "a day onto a reading the clock shows twice is its first showing" do
      assert {:ok, landed} = Tempo.shift(~o"2026-10-24T02:30[Europe/Amsterdam]", day: 1)
      assert Tempo.to_datetime(landed) == {:ok, amsterdam(~N[2026-10-25 02:30:00], "CEST")}
    end

    test "elapsed time onto the second showing of a reading is that showing" do
      second = amsterdam(~N[2026-10-25 02:30:00], "CET")

      for {from, by} <- [
            {~o"2026-10-25T02:30[Europe/Amsterdam]", [hour: 1]},
            {~o"2026-10-25T01:30[Europe/Amsterdam]", [minute: 120]},
            {~o"2026-10-25T03:30[Europe/Amsterdam]", [hour: -1]},
            {~o"2026-10-26T02:30[Europe/Amsterdam]", [day: -1, hour: 1]}
          ] do
        assert {:ok, landed} = Tempo.shift(from, by)
        assert Tempo.to_datetime(landed) == {:ok, second}
      end

      busy = ~o"2026-10-26/2026-10-27[Europe/Amsterdam]"

      assert {:ok, landed} =
               Tempo.shift(~o"2026-10-25T02:30[Europe/Amsterdam]", ~o"PT1H", skipping: busy)

      assert Tempo.to_datetime(landed) == {:ok, second}
    end

    test "an interval moved onto the second showing keeps its length" do
      hour = ~o"2026-10-25T01:30/2026-10-25T02:30[Europe/Amsterdam]"

      assert {:ok, moved} = Tempo.shift(hour, hour: 1)
      assert Tempo.duration(moved) == ~o"PT60M"
    end

    test "a floating value has no change of the clock to cross" do
      assert Tempo.shift(~o"2024-03-09T12:00", ~o"PT24H") == {:ok, ~o"2024-03-10T12:00"}
    end
  end

  describe "a recurring interval (ISO 8601-1 3.1.1.11)" do
    test "its occurrences are consecutive across the end of a short month" do
      assert Tempo.to_interval(~o"R3/2026-01-31/P1M") ==
               {:ok, ~o"{2026-01-31/2026-02-27,2026-02-28/2026-03-30,2026-03-31/2026-04-29}"}

      assert Tempo.to_interval(~o"R3/2026-01-31T10/P1M") ==
               {:ok,
                ~o"{2026-01-31T10/2026-02-28T10,2026-02-28T10/2026-03-31T10,2026-03-31T10/2026-04-30T10}"}
    end

    test "counted back from its end" do
      assert Tempo.to_interval(~o"R3/P1M/2026-05-31") ==
               {:ok, ~o"{2026-03-01/2026-03-31,2026-04-01/2026-04-30,2026-05-01/2026-05-31}"}
    end

    test "each is a day long on the clock of a zone that changes" do
      assert Tempo.to_interval(~o"R2/2026-03-07T10/P1D[America/New_York]") ==
               {:ok,
                ~o"{2026-03-07T10/2026-03-08T10,2026-03-08T10/2026-03-09T10}[America/New_York]"}
    end
  end

  describe "a value with a gap or several groups" do
    test "is shifted member by member, and written as it was where that says the same" do
      assert Tempo.shift(~o"2026-06T17", month: 1) == {:ok, ~o"2026Y7M{1..30}DT17H"}
      assert Tempo.shift(~o"2026-07T17", month: 1) == {:ok, ~o"2026-08T17"}
      assert Tempo.shift(~o"2026-06T17", hour: 1) == {:ok, ~o"2026-06T18"}
      assert Tempo.shift(~o"2026YT17H", year: 1) == {:ok, ~o"2027YT17H"}

      assert {:ok, moved} = Tempo.shift(~o"2026-06T17", day: 1)
      assert {:ok, members} = Tempo.members(moved)
      assert Enum.count(members) == 30
      assert hd(members) == ~o"2026-06-02T17"
      assert List.last(members) == ~o"2026-07-01T17"
    end

    test "several groups are extended each, as a set" do
      assert Tempo.extend(~o"2026Y{1,2}G3MU") ==
               {:ok, %{~o"2026Y{1,2}G3MU" | form: {:all, [~o"2026Y{1..3}M", ~o"2026Y{4..6}M"]}}}

      assert {:error, %ConversionError{reason: :several}} = Tempo.extend(~o"{1,2}G3MU")
    end
  end

  describe "a day shifted by days of free time" do
    # The weekends of 2027, Good Friday and Easter Monday (Easter is 28
    # March), and the Monday after Anzac Day, which fell on a Sunday.
    defp days_off do
      {:ok, weekends} = Tempo.select(~o"2027", Tempo.weekends!(:AU))
      holidays = IntervalSet.new!([~o"2027-03-26", ~o"2027-03-29", ~o"2027-04-26"])
      {:ok, days_off} = Tempo.union(weekends, holidays)
      days_off
    end

    test "lands on a free day, stepping over the busy ones" do
      assert shifted(~o"2027-04-23", day: 1, skipping: days_off()) == ~o"2027-04-27"
      assert Tempo.shift(~o"2027-04-23", ~o"P1D", skipping: days_off()) == {:ok, ~o"2027-04-27"}
      assert shifted(~o"2027-04-23", day: 5, skipping: days_off()) == ~o"2027-05-03"
      assert shifted(~o"2027-03-25", day: 1, skipping: days_off()) == ~o"2027-03-30"
    end

    test "an origin on a busy day first moves to the edge of its busy days" do
      assert shifted(~o"2027-04-23", day: 0, skipping: days_off()) == ~o"2027-04-23"
      assert shifted(~o"2027-04-24", day: 0, skipping: days_off()) == ~o"2027-04-27"
      assert shifted(~o"2027-04-24", day: 1, skipping: days_off()) == ~o"2027-04-28"
    end

    test "backward, as free time is walked back" do
      assert shifted(~o"2027-03-25", day: -1, skipping: days_off()) == ~o"2027-03-24"
      assert shifted(~o"2027-03-22", day: -1, skipping: days_off()) == ~o"2027-03-19"
      assert shifted(~o"2027-03-30", day: -1, skipping: days_off()) == ~o"2027-03-25"

      # A day back from Easter Sunday is the Thursday before Good Friday.
      assert shifted(~o"2027-03-28", day: -1, skipping: days_off()) == ~o"2027-03-25"
    end

    test "a finer origin or duration walks free time by the clock" do
      assert shifted(~o"2027-04-23T16:30", hour: 1, skipping: days_off()) == ~o"2027-04-23T17:30"
      assert shifted(~o"2027-04-23", hour: 3, skipping: days_off()) == ~o"2027-04-23T03"
    end

    test "a busy set with no end is read as far as the shift reaches" do
      {:ok, weekends} = Tempo.select(~o"2026-06-18/..", Tempo.weekends!(:US))
      assert shifted(~o"2026-06-18", day: 3, skipping: weekends) == ~o"2026-06-23"
    end
  end

  describe "a shift by no units" do
    test "is the expression as it was" do
      for expression <- [
            ~o"2026-01-01",
            ~o"T12",
            ~o"2026/2027",
            ~o"{2026,2028}Y",
            ~o"R3/2026-01-01/P1D",
            ~o"2026-01-01T10[Europe/Paris]"
          ] do
        assert Tempo.shift(expression, []) == {:ok, expression}
      end

      assert Tempo.shift!(~o"T12", []) == ~o"T12"
      assert Tempo.shift(~o"2026-01-01", [], skipping: ~o"2026-01-02") == {:ok, ~o"2026-01-01"}
    end
  end
end
