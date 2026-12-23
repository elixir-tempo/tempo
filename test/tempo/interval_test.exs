defmodule Tempo.IntervalTest do
  use ExUnit.Case, async: true

  import Tempo.Sigils

  alias Tempo.{ConversionError, Interval, IntervalEndpointsError}

  # `Tempo.Interval.new/1` makes a span from two ends, or says why they make none.

  describe "new/1" do
    test "two values, a value and a length, or one open end" do
      assert Interval.new(from: ~o"2026-06-01", to: ~o"2026-06-30") ==
               {:ok, ~o"2026-06-01/2026-06-30"}

      assert Interval.new(from: ~o"2026-06-01", to: ~o"P1M") == {:ok, ~o"2026-06-01/P1M"}
      assert Interval.new(from: ~o"P1M", to: ~o"2026-06-30") == {:ok, ~o"P1M/2026-06-30"}
      assert Interval.new(from: ~o"2026-06-01") == {:ok, ~o"2026-06-01/.."}
      assert Interval.new(to: ~o"2026-06-30") == {:ok, ~o"../2026-06-30"}
    end

    test "keeps the caller's metadata" do
      {:ok, booking} =
        Interval.new(from: ~o"2026-06-01", to: ~o"2026-06-03", metadata: %{room: 4})

      assert Tempo.metadata(booking) == %{room: 4}
    end

    test "ends that make no span are refused, each for its reason" do
      for {ends, reason} <- [
            {[from: ~o"2026-06-30", to: ~o"2026-06-01"], :order},
            {[from: ~o"P1D", to: ~o"P2D"], :duration},
            {[], :open},
            {[from: ~o"2026-06-01", to: ~o"P0D"], :empty},
            {[from: ~o"2026-06-01", to: ~o"5786-03-15[u-ca=hebrew]"], :calendars},
            {[from: ~o"2026-06-01[Europe/Paris]", to: ~o"2026-06-30[America/New_York]"], :zones}
          ] do
        assert {^ends, {:error, %IntervalEndpointsError{reason: ^reason}}} =
                 {ends, Interval.new(ends)}
      end
    end

    test "an end that is neither a value nor a length is refused" do
      assert {:error, %IntervalEndpointsError{}} =
               Interval.new(from: ~o"2026-06-01", to: :tomorrow)
    end

    test "an interval or a set is not an end" do
      for ends <- [
            [from: ~o"2026-06-01/2026-06-02", to: ~o"2026-06-30"],
            [from: ~o"2026-06-01", to: ~o"{2026-06-29,2026-06-30}"],
            [from: ~o"R3/2026-06-01/P1D"],
            [to: ~o"2026-06-01/2026-06-02"]
          ] do
        assert {^ends, {:error, %IntervalEndpointsError{}}} = {ends, Interval.new(ends)}
      end
    end

    test "the error says what is wrong and what to do" do
      {:error, error} = Interval.new(from: ~o"2026-06-30", to: ~o"2026-06-01")
      assert Exception.message(error) =~ "ends before it starts"

      {:error, error} = Interval.new(from: ~o"2026-06-01", to: ~o"P0D")
      assert Exception.message(error) =~ "has no length"
    end

    test "the raising form raises that error" do
      assert Interval.new!(from: ~o"2026-06-01", to: ~o"2026-06-30") == ~o"2026-06-01/2026-06-30"

      assert_raise IntervalEndpointsError, fn ->
        Interval.new!(from: ~o"2026-06-30", to: ~o"2026-06-01")
      end
    end
  end

  describe "the ends of an interval" do
    test "are what was written" do
      june = ~o"2026-06-01/2026-06-30"
      assert Interval.from(june) == ~o"2026-06-01"
      assert Interval.to(june) == ~o"2026-06-30"
      assert Interval.endpoints(june) == {~o"2026-06-01", ~o"2026-06-30"}
      assert Interval.endpoints(~o"2026-06-01/..") == {~o"2026-06-01", :open}
    end

    test "an end given by a duration finer than the other end is written to the duration's part" do
      # Written in tenths, the end would be 0.7 and the interval a fifth of a
      # second where a quarter was asked for.
      assert Tempo.to_interval(~o"2026-06-15T10:00:00.5/PT0.25S") ==
               {:ok, ~o"2026-06-15T10:00:00.5/2026-06-15T10:00:00.75"}

      assert Tempo.to_interval(~o"PT0.25S/2026-06-15T10:00:00.5") ==
               {:ok, ~o"2026-06-15T10:00:00.25/2026-06-15T10:00:00.5"}
    end
  end

  # ISO 8601-1 §5.5.1 (and its Amendment 1, 2022): a time shift written on the
  # start applies to an end written without one.
  describe "an end that names several values" do
    test "makes no member that would end before it starts" do
      assert Tempo.members(~o"2015-02-27/2015-02-X8") == {:ok, [~o"2015-02-27/2015-02-28"]}
      assert Tempo.members(~o"2018Y5M{1,20}D/2018Y5M11D") == {:ok, [~o"2018-05-01/2018-05-11"]}
      assert Tempo.members(~o"2018Y5M20D/2018Y5M{11,25}D") == {:ok, [~o"2018-05-20/2018-05-25"]}
      assert Tempo.members(~o"2018Y{3,9}M/2018Y5M") == {:ok, [~o"2018-03/2018-05"]}

      assert Tempo.members(~o"2018Y5M1DT12H/2018Y5M1DT{9,12,17}H") ==
               {:ok, [~o"2018-05-01T12/2018-05-01T17"]}
    end

    test "is as long, and covers what, its members do" do
      interval = ~o"2018Y5M{1,20}D/2018Y5M11D"

      assert Tempo.duration(~o"2018Y5M20D/2018Y5M{11,25}D") == ~o"P6D"
      assert Tempo.intersection(interval, ~o"2018-05") == {:ok, ~o"{2018-05-01/2018-05-11}"}

      {:ok, members} = Tempo.to_interval(interval)
      assert {:ok, ^members} = Tempo.from_iso8601(Tempo.to_iso8601!(members))
    end

    test "is an error where every member would end before it starts, as one is" do
      for text <- [
            "2018Y5M20D/2018Y5M{1..11}D",
            "2018Y5M{12..20}D/2018Y5M11D",
            "2018-1X/2018-05",
            "2018-05-20/2017-XX-XX",
            "2018Y{23,24}M/2018Y22M",
            "2018Y5M1DT12H/2018Y5M1DT{9,12}H",
            "R3/2018Y5M{12,20}D/2018Y5M11D"
          ] do
        assert {^text, {:error, %IntervalEndpointsError{reason: :order}}} =
                 {text, Tempo.from_iso8601(text)}
      end

      assert {:error, %IntervalEndpointsError{reason: :order}} =
               Interval.new(~o"2018Y5M20D", ~o"2018Y5M{1..11}D")
    end

    test "with no year runs on through the cycle, as one does" do
      assert Tempo.members(~o"T{9,17}H/T12H") == {:ok, [~o"T9H/T12H", ~o"T17H/T12H"]}
      assert Tempo.members(~o"10M/{2,12}M") == {:ok, [~o"10M/2M", ~o"10M/12M"]}
    end

    test "steps a recurrence forward only" do
      assert Enum.to_list(~o"R3/2018Y5M20D/2018Y5M{11,25}D") ==
               [~o"2018-05-20/2018-05-25", ~o"2018-05-26/2018-05-31", ~o"2018-06-01/2018-06-06"]
    end

    test "of any year is asked only as far as a set may hold" do
      assert {:ok, [first | _]} = Tempo.members(~o"XXXX-XX-XX/0000")
      assert first == ~o"0000-01-01/0000"

      assert {:error, %ConversionError{reason: :too_many_values}} =
               Tempo.members(~o"2018/XXXX-XX-XX")
    end

    test "beside an end with no place in the calendar is an error, and does not raise" do
      assert {:error, %ConversionError{reason: :season}} =
               Tempo.members(~o"5778Y{4,5}M/5778Y26M[u-ca=hebrew]")
    end
  end

  describe "a time shift written on the start" do
    test "is the shift of an end written with none" do
      assert ~o"2018-01-15T12:00:00+05:00/2018-02-20T12:00:00" ==
               ~o"2018-01-15T12:00:00+05:00/2018-02-20T12:00:00+05:00"

      assert Tempo.duration(~o"2018-01-15T12:00+05:00/2018-02-20T12:00") == ~o"PT51840M"
      assert Tempo.duration(~o"2018-01-15T12:00+05:00/T13:00") == ~o"PT60M"
      assert Tempo.duration(~o"2018Y1M15DT12HZ5H0M/2018Y2M20DT12H") == ~o"PT864H"
    end

    test "is the shift of an end written as a date" do
      assert ~o"2018-01-15T12:00+05:00/2018-02-20" == ~o"2018Y1M15DT12H0MZ5H0M/2018Y2M20DZ5H0M"
    end

    test "leaves an end written with its own shift as it is" do
      assert Tempo.duration(~o"2018-01-15T12:00+05:00/2018-01-15T13:00+03:00") == ~o"PT180M"
    end

    test "is the shift of the end of a recurrence's first interval" do
      assert ~o"R2/2018-01-15T12:00+05:00/2018-01-15T13:00" ==
               ~o"R2/2018-01-15T12:00+05:00/2018-01-15T13:00+05:00"
    end

    test "is not carried in a zone, which gives each end its own offset" do
      # The clocks in Paris go forward on 25 March 2018.
      assert Tempo.duration(~o"2018-03-24T12:00+01:00/2018-03-26T12:00[Europe/Paris]") ==
               ~o"PT2820M"
    end

    test "is carried by Interval.new/1 as by the reader" do
      assert Interval.new(from: ~o"2018-01-15T12:00+05:00", to: ~o"2018-02-20T12:00") ==
               {:ok, ~o"2018-01-15T12:00+05:00/2018-02-20T12:00"}
    end

    test "is not carried back from an end: a start with no shift is on no frame with it" do
      assert {:error, %Tempo.FrameError{reason: :floating_and_zoned}} =
               Tempo.from_iso8601("2018-01-15T12:00/2018-01-15T13:00+05:00")

      assert {:error, %Tempo.FrameError{reason: :floating_and_zoned}} =
               Interval.new(from: ~o"2018-01-15T12:00", to: ~o"2018-01-15T13:00+05:00")
    end
  end

  # ISO 8601-1 §5.3.2, as Amendment 1 (2022) restores it: 24:00 is the last
  # instant of a day, which is the next day's first.
  describe "24:00, the end of a day" do
    test "is the next day's first instant, at either end" do
      day = ~o"2022-04-19T00:00:00/2022-04-20T00:00:00"

      assert ~o"2022-04-19T00:00:00/2022-04-19T24:00:00" == day
      assert ~o"2022-04-18T24:00:00/2022-04-19T24:00:00" == day
      assert ~o"2022-04-18T24:00:00/2022-04-20T00:00:00" == day
      assert Tempo.duration(~o"2026-06-15T09/2026-06-15T24") == ~o"PT15H"
    end

    test "is written as the next day's first unit, in the form the end was written in" do
      assert Tempo.to_iso8601(~o"2026-06-15T09/2026-06-15T24") == {:ok, "2026Y6M15DT9H/16DT0H"}
      assert ~o"2026-12-31T22/2026-12-31T24" == ~o"2026-12-31T22/2027-01-01T00"
      assert ~o"2026-W25-1T09/2026-W25-1T24" == ~o"2026-W25-1T09/2026-W25-2T00"
      assert ~o"2026-166T09/2026-166T24" == ~o"2026-166T09/2026-167T00"

      assert ~o"2026-06-15T09/2026-06-15T24:00:00.000" ==
               ~o"2026-06-15T09/2026-06-16T00:00:00.000"
    end

    test "ends where the next day begins in a zone that skips its midnight" do
      # Chile's clocks went from 00:00 to 01:00 on 6 September 2026.
      evening = ~o"2026-09-05T22/2026-09-05T24[America/Santiago]"

      assert Tempo.duration(evening) == ~o"PT2H"
      assert Interval.to(evening) == ~o"2026-09-06T01[America/Santiago]"
    end

    test "takes nothing but zeros below the hour" do
      assert {:error, %Tempo.InvalidDateError{unit: :hour, reason: {:out_of_range, 24, 0..23}}} =
               Tempo.from_iso8601("2026-06-15T09/2026-06-15T24:30")
    end

    test "is an instant, and an error written alone" do
      for text <- ["2026-06-15T24:00", "2026-06-15T24", "T24:00:00"] do
        assert {:error, %Tempo.InvalidDateError{reason: :end_of_day}} = Tempo.from_iso8601(text)
      end

      assert {:error, %Tempo.InvalidDateError{reason: :end_of_day}} =
               Tempo.new(year: 2026, month: 6, day: 15, hour: 24)
    end
  end

  describe "instants/1" do
    # An interval of dates runs from the first's midnight to the midnight
    # after the last, as `Date` counts them.
    test "of dates ends as the day after the last begins" do
      for first <- Date.range(~D[2026-02-25], ~D[2026-03-03]),
          last <- Date.range(first, Date.add(first, 4)) do
        span = Interval.new!(from: Tempo.from_elixir!(first), to: Tempo.from_elixir!(last))

        assert Interval.instants(span) ==
                 {:ok,
                  {NaiveDateTime.new!(first, ~T[00:00:00]),
                   NaiveDateTime.new!(Date.add(last, 1), ~T[00:00:00])}}
      end
    end

    test "of times of day at a shift are the moments, at UTC" do
      {:ok, from} = DateTime.new(~D[2026-06-15], ~T[09:00:00], "Etc/UTC")
      {:ok, to} = DateTime.new(~D[2026-06-15], ~T[17:30:00], "Etc/UTC")

      span = Interval.new!(from: Tempo.from_elixir!(from), to: Tempo.from_elixir!(to))
      assert Interval.instants(span) == {:ok, {from, to}}
    end

    test "of a zoned interval are its readings in the zone" do
      {:ok, {from, to}} =
        Interval.instants(~o"2026-03-29T01:00/2026-03-29T04:00[Europe/Paris]")

      # The clocks go forward an hour at 02:00 that night: three readings, two hours.
      assert DateTime.diff(to, from, :hour) == 2
      assert {from.hour, to.hour, to.time_zone} == {1, 4, "Europe/Paris"}
    end

    test "keep a fraction of a second, and an open end is nil" do
      assert Interval.instants(~o"2026-06-15T09:30:15.25/2026-06-15T10") ==
               {:ok, {~N[2026-06-15 09:30:15.250000], ~N[2026-06-15 10:00:00]}}

      assert Interval.instants(~o"2026-06/..") == {:ok, {~N[2026-06-01 00:00:00], nil}}
      assert Interval.instants(~o"../..") == {:ok, {nil, nil}}
    end

    test "of what is no interval with a year is refused" do
      assert {:error, %ConversionError{reason: :needs_a_year}} =
               Interval.instants(~o"6M/8M")

      assert {:error, %ConversionError{reason: :several}} =
               Interval.instants(~o"2026")

      assert {:error, %ConversionError{reason: :not_an_expression}} =
               Interval.instants(~D[2026-06-15])
    end
  end

  describe "an interval whose start is written to a wider unit than its length" do
    # The end was written to the start's unit: a day from January was the
    # whole of January.
    test "is as long as its length" do
      for {interval, expected} <- [
            {~o"2018-01/P1D", ~o"2018-01-01"},
            {~o"2018-01/P1W", ~o"2018-01-01/2018-01-07"},
            {~o"2018/P2M", ~o"2018-01/2018-02"},
            {~o"2018/P1M1D", ~o"2018-01-01/2018-02-01"},
            {~o"P1D/2018-01", ~o"2018-01-31"},
            {~o"P1M/2018", ~o"2018-12"},
            {~o"2018-W02/P2D", ~o"2018-01-08/2018-01-09"},
            {~o"2018-W02/PT1H", ~o"2018-01-08T00"},
            {~o"PT1H/2018-W02", ~o"2018-01-14T23"}
          ] do
        {:ok, resolved} = Tempo.to_interval(interval)
        assert {interval, Tempo.equal?(resolved, expected)} == {interval, true}
      end
    end

    test "keeps its start's unit where the length fills it" do
      assert Tempo.to_interval(~o"2018-01/P31D") == Tempo.to_interval(~o"2018-01")
      assert Tempo.to_interval(~o"2018/P12M") == Tempo.to_interval(~o"2018")
    end
  end

  describe "a length before a time of day with no date" do
    test "starts on the clock, and is the span its two readings make" do
      for {length, readings} <- [
            {~o"PT12H/T09", ~o"T21/T09"},
            {~o"PT24H/T09", ~o"T09/T09"},
            {~o"PT90M/T01", ~o"T23:30/T01:00"},
            {~o"PT1H/T00", ~o"T23/T24"},
            {~o"PT25H/T09", ~o"T08/PT25H"},
            {~o"PT12H/1KT9H", ~o"7KT21H/1KT9H"},
            {~o"PT12H/1M1DT9H", ~o"12M31DT21H/1M1DT9H"}
          ] do
        assert {length, Tempo.equal?(length, readings)} == {length, true}
        assert {length, Tempo.duration(length)} == {length, Tempo.duration(readings)}
      end

      assert Enum.take(~o"PT12H/T09", 4) == [~o"T21", ~o"T22", ~o"T23", ~o"T00"]
      assert Tempo.overlaps?(~o"PT12H/T09", ~o"T22")
      refute Tempo.overlaps?(~o"PT12H/T09", ~o"T12")
      assert Tempo.intersection(~o"PT12H/T09", ~o"T22") == {:ok, ~o"{T22}"}
    end
  end

  describe "a length of more than a turn of the clock, with no date" do
    test "is kept, since two readings cannot say it" do
      assert Tempo.to_interval(~o"T09/PT25H") == {:ok, ~o"T09/PT25H"}
      assert Tempo.to_interval(~o"PT25H/T09") == {:ok, ~o"T08/PT25H"}
      assert Tempo.to_interval(~o"T09/PT24H") == {:ok, ~o"T09/T09"}
      assert Tempo.duration(~o"T09/PT25H") == ~o"PT25H"
      assert Tempo.duration(~o"T09/PT48H") == ~o"PT48H"
      assert Tempo.at_least?(~o"T09/PT25H", ~o"PT25H")
    end

    test "is all of the clock to a set operation, once" do
      assert Tempo.difference(~o"T00/T24", ~o"T09/PT48H") == {:ok, ~o"{}"}
      assert Tempo.intersection(~o"T09/PT48H", ~o"T12") == {:ok, ~o"{T12}"}
    end

    test "is the length of each occurrence of a recurrence" do
      assert Tempo.members(~o"R2/T09/PT25H") == {:ok, [~o"T09/PT25H", ~o"T10/PT25H"]}

      # One written to its end runs back from it.
      assert Tempo.members(~o"R2/PT25H/T09") == {:ok, [~o"T07/PT25H", ~o"T08/PT25H"]}
    end
  end

  describe "a length that does not run forward" do
    test "makes an interval that ends before it starts, which is none" do
      for text <- [
            "T09/PT-3H",
            "T09/-PT3H",
            "PT-3H/T09",
            "2026-06-15T09/PT-3H",
            "2026-06-15/P-3D",
            "P-3D/2026-06-15",
            "1M/P-1M",
            "R3/2026-06-15/P-1D",
            "R3/2026-06-15T09/PT-3H/F1D",
            "R/../P-1D/FLT9HN"
          ] do
        assert {^text, {:error, %IntervalEndpointsError{reason: :order}}} =
                 {text, Tempo.from_iso8601(text)}
      end

      assert {:error, %IntervalEndpointsError{reason: :order}} =
               Interval.new(from: ~o"T09", to: ~o"PT-3H")

      assert {:error, %IntervalEndpointsError{reason: :order}} =
               Tempo.every([day: -1], from: ~o"2026-06-15")
    end

    test "is told by what parts of either sign come to" do
      assert Tempo.duration(~o"2026-06-15T09/P1DT-3H") == ~o"PT21H"
      assert {:ok, _} = Tempo.from_iso8601("2026-06-15/P1M-7D")

      assert {:error, %IntervalEndpointsError{reason: :order}} =
               Tempo.from_iso8601("2026-06-15/P1M-40D")

      assert {:error, %IntervalEndpointsError{reason: :order}} =
               Tempo.from_iso8601("T09/PT1H-90M")

      assert {:error, %IntervalEndpointsError{reason: :empty}} =
               Tempo.from_iso8601("2026-06-15T09/P1DT-24H")
    end

    test "is still a length, and a window a selection opens back from a date" do
      assert Tempo.shift(~o"2026-06-15T09", ~o"PT-3H") == {:ok, ~o"2026-06-15T06"}

      assert Tempo.to_interval(~o"2026YLL(easter)eN/-P7DN") ==
               {:ok, ~o"{2026Y3M29D/4M4D}"}
    end
  end
end
