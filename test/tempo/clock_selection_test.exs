defmodule Tempo.ClockSelectionTest do
  use ExUnit.Case, async: true

  # A time of day selected in a day of a zone is the moment the zone's clock
  # shows that time: none where the clock skips it, and the first where it
  # shows it twice, as a value written to that time is read (decision 36,
  # RFC 5545 section 3.3.5). The engine finds a reading by arithmetic where the clock keeps
  # one offset through the day, and walks the day where it changes, so the
  # days are ordinary days and days the clock changes, in zones whose offsets
  # are whole hours, half hours and three quarters of an hour.
  #
  # The measure is `DateTime`, which reads the zone database apart from the
  # library: each wall time of the day it is asked for is the moment, or the
  # first of the two, or none, it gives.

  import Tempo.Sigils

  alias Tempo.{Interval, IntervalSet, RRule}

  @days [
    {"America/Chicago", ~D[2026-03-08]},
    {"America/Chicago", ~D[2026-11-01]},
    {"America/Chicago", ~D[2026-06-15]},
    {"Europe/Paris", ~D[2026-03-29]},
    {"Europe/Paris", ~D[2026-10-25]},
    {"Asia/Kolkata", ~D[2026-06-15]},
    {"Australia/Lord_Howe", ~D[2026-04-05]},
    {"Australia/Lord_Howe", ~D[2026-10-04]},
    {"Pacific/Chatham", ~D[2026-04-05]},
    {"Pacific/Chatham", ~D[2026-09-27]},
    {"Asia/Kathmandu", ~D[2026-01-01]}
  ]

  @selections [
    {[minute: 59], for(hour <- 0..23, do: {hour, 59, 0})},
    {[minute: 15], for(hour <- 0..23, do: {hour, 15, 0})},
    {[hour: 2, minute: 30], [{2, 30, 0}]},
    {[hour: 1, minute: 45], [{1, 45, 0}]},
    {[second: 30], for(hour <- 0..23, minute <- 0..59, do: {hour, minute, 30})}
  ]

  # Nights the clock goes back, Havana's at an hour past midnight.
  @nights [
    {"Europe/Paris", ~D[2026-10-25]},
    {"America/New_York", ~D[2026-11-01]},
    {"America/Havana", ~D[2026-11-01]},
    {"America/Santiago", ~D[2026-04-05]},
    {"Asia/Beirut", ~D[2026-10-25]},
    {"Australia/Lord_Howe", ~D[2026-04-05]},
    {"Pacific/Chatham", ~D[2026-04-05]}
  ]

  # The clock went back from 00:01 to 23:01, so that the day the change is on
  # shows an hour of the day before.
  @over_midnight [{"America/St_Johns", ~D[2010-11-06]}, {"America/St_Johns", ~D[2010-11-07]}]

  @clock for hour <- [0, 1, 2, 3, 23], minute <- [0, 15, 30, 45], do: {hour, minute}

  # The moment the zone's clock first shows each wall time of a day.
  defp shown(zone, day, times) do
    times
    |> Enum.flat_map(fn {hour, minute, second} ->
      case DateTime.new(day, Time.new!(hour, minute, second), zone) do
        {:ok, moment} -> [moment]
        {:ambiguous, first, _second_showing} -> [first]
        {:gap, _before, _after} -> []
      end
    end)
    |> Enum.map(&DateTime.to_unix/1)
    |> Enum.sort()
  end

  defp selected(zone, day, parts) do
    {:ok, value} = Tempo.new(year: day.year, month: day.month, day: day.day, zone: zone)
    {:ok, selection} = Tempo.selection(parts)
    {:ok, set} = Tempo.select(value, selection)

    set
    |> IntervalSet.members()
    |> Enum.map(fn member ->
      {:ok, moment} = Tempo.to_datetime(member)
      DateTime.to_unix(moment)
    end)
    |> Enum.sort()
  end

  for {zone, day} <- @days do
    test "a time of day in #{zone} on #{day} is the moment its clock first shows it" do
      for {parts, times} <- @selections do
        assert {unquote(zone), parts, selected(unquote(zone), unquote(Macro.escape(day)), parts)} ==
                 {unquote(zone), parts, shown(unquote(zone), unquote(Macro.escape(day)), times)}
      end
    end
  end

  describe "an hourly rule across a change of the clock" do
    # Each occurrence is an hour after the last, the hours that pass: on a
    # day the clock goes back the half past of the repeated hour comes twice,
    # and on a day it goes forward the skipped hour has none.
    for {zone, start} <- [
          {"America/Chicago", ~N[2026-11-01 00:30:00]},
          {"America/Chicago", ~N[2026-03-08 00:30:00]},
          {"Pacific/Chatham", ~N[2026-04-05 01:50:00]},
          {"Europe/Paris", ~N[2026-10-25 01:15:00]}
        ] do
      test "in #{zone} from #{start} is every hour that passes" do
        {:ok, first} = DateTime.from_naive(unquote(Macro.escape(start)), unquote(zone))

        {:ok, from} =
          Tempo.new(
            year: first.year,
            month: first.month,
            day: first.day,
            hour: first.hour,
            minute: first.minute,
            zone: unquote(zone)
          )

        {:ok, rule} = RRule.parse("FREQ=HOURLY;COUNT=6", from: from)

        given =
          Enum.map(rule, fn occurrence ->
            {:ok, moment} = Tempo.to_datetime(Interval.from(occurrence))
            DateTime.to_unix(moment)
          end)

        assert given == for(n <- 0..5, do: DateTime.to_unix(first) + n * 3600)
      end
    end
  end

  describe "a daily rule across a change of the clock" do
    # One occurrence a day: the first showing of a time the clock shows
    # twice, and none on the day it skips the time (RFC 5545 section 3.3.10).
    test "at a time shown twice is its first showing" do
      {:ok, from} =
        Tempo.new(year: 2026, month: 10, day: 31, hour: 1, minute: 30, zone: "America/Chicago")

      {:ok, rule} = RRule.parse("FREQ=DAILY;COUNT=3", from: from)

      expected =
        for day <- [~D[2026-10-31], ~D[2026-11-01], ~D[2026-11-02]] do
          case DateTime.new(day, ~T[01:30:00], "America/Chicago") do
            {:ok, moment} -> DateTime.to_unix(moment)
            {:ambiguous, first, _second} -> DateTime.to_unix(first)
          end
        end

      assert Enum.map(rule, &unix/1) == expected
    end

    test "at a time skipped has no occurrence that day" do
      {:ok, from} =
        Tempo.new(year: 2026, month: 3, day: 7, hour: 2, minute: 30, zone: "America/Chicago")

      {:ok, rule} = RRule.parse("FREQ=DAILY;COUNT=3", from: from)

      expected =
        for day <- [~D[2026-03-07], ~D[2026-03-09], ~D[2026-03-10]] do
          {:ok, moment} = DateTime.new(day, ~T[02:30:00], "America/Chicago")
          DateTime.to_unix(moment)
        end

      assert Enum.map(rule, &unix/1) == expected
    end
  end

  defp unix(occurrence) do
    {:ok, moment} = Tempo.to_datetime(Interval.from(occurrence))
    DateTime.to_unix(moment)
  end

  # Decision 157: each end of an interval is a time of day, and so its first
  # showing. An end that came before the start is the next day's, and never
  # the second showing of the same night.
  describe "an interval on a night the clock goes back" do
    for {zone, day} <- @nights do
      test "ends at the first showing of its end after its start in #{zone}" do
        zone = unquote(zone)
        day = unquote(Macro.escape(day))
        {:ok, night} = Tempo.new(year: day.year, month: day.month, day: day.day, zone: zone)

        for from <- @clock, to <- @clock, from != to do
          expected = [{first_showing(day, from, zone), end_after(day, from, to, zone)}]
          interval = Interval.new!(from: time(from), to: time(to))

          assert {from, to, moments(Tempo.select(night, interval))} == {from, to, expected}

          assert {from, to, moments(Tempo.to_interval(interval, within: night))} ==
                   {from, to, expected}
        end
      end
    end
  end

  describe "a period that holds the second showing of a time and not the first" do
    test "gives the second, of a time and of an interval that starts at one" do
      for period <- [
            ~o"2026-10-25T02+01:00[Europe/Paris]",
            ~o"2026-10-25T02+01:00/T05+01:00[Europe/Paris]"
          ],
          {selector, expected} <- [
            {~o"T02:15", ~o"2026-10-25T02:15+01:00[Europe/Paris]"},
            {~o"T02:15/T02:45", ~o"2026-10-25T02:15+01:00/T02:45+01:00[Europe/Paris]"},
            {~o"T02:15/T04", ~o"2026-10-25T02:15+01:00/2026-10-25T04:00+01:00[Europe/Paris]"},
            {~o"T02:15/PT1H", ~o"2026-10-25T02:15+01:00/T03:15+01:00[Europe/Paris]"},
            {~o"T02:30/T02:15", ~o"2026-10-25T02:30+01:00/2026-10-26T02:15+01:00[Europe/Paris]"}
          ] do
        assert {:ok, selected} = Tempo.select(period, selector)
        assert Tempo.equal?(selected, expected), "#{inspect(selector)} in #{inspect(period)}"
        assert Tempo.equal?(selected, Tempo.to_interval!(selector, within: period))
        assert {:ok, ^selected} = Tempo.from_iso8601(Tempo.to_iso8601!(selected))
      end
    end

    test "an hourly rule of every hour of the day is the hourly rule" do
      from = ~o"2026-10-25T00:00[Europe/Paris]"
      hours = Enum.map_join(0..23, ",", &Integer.to_string/1)

      {:ok, hourly} = RRule.parse("FREQ=HOURLY;COUNT=30", from: from)
      {:ok, named} = RRule.parse("FREQ=HOURLY;BYHOUR=#{hours};COUNT=30", from: from)

      assert Tempo.members(named) == Tempo.members(hourly)
    end
  end

  test "a list of times names each once, its first showing, as the time alone does" do
    for {zone, day} <- @days ++ @nights ++ @over_midnight,
        hours <- [2, [0, 1, 2, 3, 22, 23]],
        minutes <- [[30], [0, 15, 45, 50]] do
      list =
        Tempo.new!(
          year: day.year,
          month: day.month,
          day: day.day,
          hour: hours,
          minute: minutes,
          zone: zone
        )

      times = for hour <- List.wrap(hours), minute <- minutes, do: {hour, minute, 0}
      {:ok, members} = Tempo.members(list)

      moments =
        Enum.map(members, fn member ->
          {:ok, moment} = Tempo.to_datetime(member)
          DateTime.to_unix(moment)
        end)

      assert {list, moments} == {list, shown(zone, day, times)}
    end
  end

  test "a list of times with the later shift is their second showings" do
    assert Tempo.members(~o"2026Y10M25DT2H{0,50}MZ1H[Europe/Paris]") ==
             {:ok,
              [
                ~o"2026Y10M25DT2H0MZ1H[Europe/Paris]",
                ~o"2026Y10M25DT2H50MZ1H[Europe/Paris]"
              ]}
  end

  test "a list of days gives a time on each once, and a walk of the day has both hours" do
    assert Enum.count(~o"2026Y10M{24,25}DT2H30M[Europe/Paris]") == 2
    assert Enum.count(~o"2026-10-25[Europe/Paris]") == 25
  end

  defp time({hour, minute}) do
    Tempo.new!(hour: hour, minute: minute)
  end

  defp moments({:ok, placed}) do
    {:ok, members} = Tempo.members(placed)

    Enum.map(members, fn member ->
      {:ok, from} = member |> Interval.from() |> Tempo.to_datetime()
      {:ok, to} = member |> Interval.to() |> Tempo.to_datetime()
      {DateTime.to_unix(from), DateTime.to_unix(to)}
    end)
  end

  defp end_after(day, from, to, zone) do
    same_day = first_showing(day, to, zone)

    if same_day > first_showing(day, from, zone) do
      same_day
    else
      day
      |> Date.add(1)
      |> first_showing(to, zone)
    end
  end

  defp first_showing(day, {hour, minute}, zone) do
    case DateTime.new(day, Time.new!(hour, minute, 0), zone) do
      {:ok, moment} -> DateTime.to_unix(moment)
      {:ambiguous, first, _second} -> DateTime.to_unix(first)
    end
  end
end
