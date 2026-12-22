defmodule Tempo.CountTest do
  use ExUnit.Case, async: true

  # `Tempo.count/3`: how many values of a unit an expression holds, the
  # values `Tempo.walk/3` gives, counted.

  import Tempo.Sigils

  alias Tempo.IntervalSet
  alias Tempo.Matrix.CalendarCensus

  test "a value counts the units its extent holds" do
    assert Tempo.count(~o"2026-06", :day) == {:ok, 30}
    assert Tempo.count(~o"2026", :month) == {:ok, 12}
    assert Tempo.count(~o"2026-03-29[Europe/Paris]", :hour) == {:ok, 23}
  end

  test "a set counts its members' units in turn, whatever they are written to" do
    {:ok, weekends} = Tempo.weekends(:BR)
    {:ok, business_days} = Tempo.difference(~o"2026-01-02/2026-03-31", weekends)
    days = IntervalSet.new!([~o"2026-06-01", ~o"2026-06-05"])

    assert Tempo.count(business_days, :day) == {:ok, 63}
    assert Tempo.count(days, :day) == {:ok, 2}
    assert Tempo.count(IntervalSet.new!([]), :day) == {:ok, 0}
  end

  test "counts what walk/3 walks: each unit touched, calendar or clock" do
    assert Tempo.count(~o"2026-06-01T12/2026-06-03T12", :day) == {:ok, 3}
    assert Tempo.count(~o"2026-07", :week) == {:ok, 5}
    assert Tempo.count(~o"2026-06-15T10:30/2026-06-15T12:30", :hour) == {:ok, 3}
    assert Tempo.count(~o"2026-06-15T10:00/2026-06-15T12:00", :hour) == {:ok, 2}
    assert Tempo.count(~o"2026-06-06T10:15/2026-06-06T10:45", :hour) == {:ok, 1}

    for {expression, unit} <- [
          {~o"2026-06-01T12/2026-06-03T12", :day},
          {~o"2026-06-15T10:30/2026-06-15T12:30", :hour},
          {~o"2026-01-15/2026-03-10", :month}
        ] do
      {:ok, walked} = Tempo.walk(expression, unit)
      assert Tempo.count(expression, unit) == {:ok, Enum.count(walked)}
    end
  end

  # A whole year or month is counted by its calendar, and `walk/3` steps it.
  describe "a whole year or month is counted as it is walked" do
    for calendar <- [Calendar.ISO | CalendarCensus.calendars()] do
      test "in #{inspect(calendar)}" do
        calendar = unquote(calendar)
        year = Date.convert!(~D[2026-06-15], calendar).year

        for year <- (year - 3)..(year + 3) do
          value = Tempo.new!(year: year, calendar: calendar)
          assert_walked(value, :month)
          assert_walked(value, :day)

          {:ok, months} = Tempo.walk(value, :month)
          Enum.each(months, &assert_walked(&1, :day))
        end
      end
    end

    test "in a year a change of calendar cut short" do
      england = Calendrical.Reform.England
      counts = &Tempo.count(Tempo.new!([{:calendar, england} | &1]), &2)

      # 1751 began on 25 March, and September 1752 lost eleven days.
      assert counts.([year: 1751], :month) == {:ok, 10}
      assert counts.([year: 1751], :day) == {:ok, 282}
      assert counts.([year: 1751, month: 3], :day) == {:ok, 7}
      assert counts.([year: 1752], :month) == {:ok, 12}
      assert counts.([year: 1752], :day) == {:ok, 355}
      assert counts.([year: 1752, month: 9], :day) == {:ok, 19}
    end

    test "in a zone whose clock left a day out" do
      assert Tempo.count(~o"2011-12[Pacific/Apia]", :day) == {:ok, 30}
      assert Tempo.count(~o"2011[Pacific/Apia]", :day) == {:ok, 364}
      assert Tempo.count(~o"2011[Pacific/Apia]", :month) == {:ok, 12}
    end

    test "with a qualification, a shift, or a month counted from the end" do
      assert Tempo.count(~o"2024?", :day) == {:ok, 366}
      assert Tempo.count(~o"2024Y2MZ", :day) == {:ok, 29}
      assert Tempo.count(~o"2024Y-1M", :day) == {:ok, 31}
    end

    test "and a year its calendar does not have is an error" do
      for parts <- [[year: 0], [year: 0, month: 1]] do
        value = Tempo.new!([{:calendar, Calendrical.Julian} | parts])
        assert {:error, %Tempo.ConversionError{}} = Tempo.count(value, :day)
      end
    end

    defp assert_walked(value, unit) do
      {:ok, walked} = Tempo.walk(value, unit)
      assert {value, Tempo.count(value, unit)} == {value, {:ok, Enum.count(walked)}}
    end
  end

  test "a clock unit is counted as it is walked, through a change of the clock" do
    for expression <- [
          ~o"2026-03-28T22:15/2026-03-30T02:45[Europe/Paris]",
          ~o"2026-10-24T22:15/2026-10-26T02:45[Europe/Paris]",
          ~o"2026-04-04T23:10/2026-04-06T03:20[Australia/Lord_Howe]",
          ~o"2026-03-07T22:10/2026-03-09T04:20[America/St_Johns]",
          ~o"2026-06-15T10:30+05:45/2026-06-16T12:31+05:45"
        ],
        unit <- [:hour, :minute] do
      {:ok, walked} = Tempo.walk(expression, unit)
      assert Tempo.count(expression, unit) == {:ok, Enum.count(walked)}
    end
  end

  test "a long span of a clock unit is counted without walking it" do
    assert Tempo.count(~o"2026", :second) == {:ok, 31_536_000}
    assert Tempo.count(~o"2026[Europe/Paris]", :second) == {:ok, 31_536_000}
    assert Tempo.count(~o"2026-03-29[Europe/Paris]", :second) == {:ok, 82_800}
  end

  test "an expression with no end or no year is counted within a window" do
    assert Tempo.count(~o"R/2026-06-01/P1W", :day, within: ~o"2026-06") == {:ok, 35}
    assert Tempo.count(~o"{6,7}K", :day, within: ~o"2026-06") == {:ok, 8}
  end

  describe "a value with no year" do
    test "is counted at a unit any number of steps below its own" do
      for {value, counts} <- [
            {~o"10M", month: 1, day: 31, hour: 744, minute: 44_640, second: 2_678_400},
            {~o"10M15D", month: 1, day: 1, hour: 24, minute: 1_440, second: 86_400},
            {~o"10M15DT9H", day: 1, hour: 1, minute: 60, second: 3_600},
            {~o"1K", hour: 24, minute: 1_440},
            {~o"T9H", hour: 1, minute: 60, second: 3_600},
            {~o"3G2MU", month: 2, day: 61, hour: 1_464},
            {~o"{10,11}M", month: 2, day: 61, hour: 1_464}
          ],
          {unit, count} <- counts do
        assert {value, unit, Tempo.count(value, unit)} == {value, unit, {:ok, count}}
      end
    end

    test "has as many as its walk gives, each a value of the calendar" do
      for value <- [~o"10M", ~o"10M15D", ~o"10M15DT9H", ~o"1K", ~o"3G2MU", ~o"6M2G10DU"],
          unit <- [:hour, :minute] do
        {:ok, walked} = Tempo.walk(value, unit)
        assert {value, unit, Tempo.count(value, unit)} == {value, unit, {:ok, Enum.count(walked)}}
      end

      {:ok, hours} = Tempo.walk(~o"10M", :hour)
      assert Enum.at(hours, 0) == ~o"10M1DT0H"
      assert Enum.at(hours, -1) == ~o"10M31DT23H"
    end

    test "in any year at all is walked as one with none" do
      assert Enum.take(~o"X*Y12M31D", 2) == [~o"12M31DT0H", ~o"12M31DT1H"]
      assert Tempo.count(~o"X*Y12M31D", :minute) == {:ok, 1_440}
      assert Tempo.count(~o"X*Y10M", :hour) == {:ok, 744}
    end

    test "has no count where its year decides it" do
      for {value, unit} <- [{~o"2M", :day}, {~o"2M", :hour}, {~o"1W", :hour}, {~o"10M", :week}] do
        assert {:error, %Tempo.ConversionError{reason: :needs_a_year}} = Tempo.count(value, unit)
        assert {:error, %Tempo.ConversionError{reason: :needs_a_year}} = Tempo.walk(value, unit)
      end

      assert {:error, %Tempo.ConversionError{} = error} = Tempo.count(~o"33M", :day)
      assert Exception.message(error) =~ "is a quarter with no year"
    end
  end

  test "what has no count is an error, not a crash" do
    assert {:error, %Tempo.ConversionError{reason: :unbounded}} =
             Tempo.count(~o"R/2026-06-01/P1W", :day)

    {:ok, june_or_july} = Tempo.one_of([~o"2026-06", ~o"2026-07"])

    assert {:error, %Tempo.ConversionError{reason: :one_of}} =
             Tempo.count(june_or_july, :day)

    assert {:error, %Tempo.ConversionError{reason: :bare_duration}} =
             Tempo.count(~o"P1D", :day)

    assert {:error, %Tempo.ConversionError{}} = Tempo.count(~o"6K", :day)
    assert {:error, %ArgumentError{}} = Tempo.count(~o"2026", :fortnight)
    assert {:error, %Tempo.ConversionError{}} = Tempo.count(nil, :day)
    assert {:error, %ArgumentError{}} = Tempo.count(~o"2026", :day, bound: 1)
  end

  test "walk/3 of a duration is an error, not a crash" do
    assert {:error, %Tempo.ConversionError{reason: :bare_duration}} =
             Tempo.walk(~o"P1D", :day)
  end

  test "what is no unit is refused, naming it" do
    for unit <- [:bogus, "day", ~o"P2D"] do
      assert {:error, %ArgumentError{message: message}} = Tempo.count(~o"2026", unit)
      assert message =~ "is not a unit of a value"
    end
  end

  test "count!/2 answers the count alone, for a pipeline" do
    days =
      ~o"2026-02"
      |> Tempo.select!(Tempo.workdays!(:BR))
      |> Tempo.count!(:day)

    assert days == 20
    assert_raise ArgumentError, fn -> Tempo.count!(~o"2026", :bogus) end
  end
end
