defmodule Tempo.SubYearGroupingsTest do
  use ExUnit.Case, async: true

  # ISO 8601-2 section 4.8.1: the sub-year groupings 33 to 41 are the
  # quarters (three months each), the quadrimesters (four) and the
  # semestrals (six). Each is held to the months the standard names, the
  # instants made with `Date`.

  import Tempo.Sigils

  alias Tempo.Interval

  @groupings [
    {~o"2026-33", 1, 3},
    {~o"2026-34", 4, 3},
    {~o"2026-35", 7, 3},
    {~o"2026-36", 10, 3},
    {~o"2026-37", 1, 4},
    {~o"2026-38", 5, 4},
    {~o"2026-39", 9, 4},
    {~o"2026-40", 1, 6},
    {~o"2026-41", 7, 6}
  ]

  defp first_of(year, month) do
    NaiveDateTime.new!(Date.new!(year, month, 1), ~T[00:00:00])
  end

  defp after_months(year, month, months) do
    next = month + months

    if next > 12 do
      first_of(year + 1, next - 12)
    else
      first_of(year, next)
    end
  end

  test "each grouping is the months the standard names" do
    for {grouping, first_month, months} <- @groupings do
      {:ok, span} = Tempo.to_interval(grouping)

      assert {grouping, Interval.instants(span)} ==
               {grouping,
                {:ok, {first_of(2026, first_month), after_months(2026, first_month, months)}}}
    end
  end

  test "each grouping holds the days of its months" do
    for {grouping, first_month, months} <- @groupings do
      days =
        Date.diff(
          NaiveDateTime.to_date(after_months(2026, first_month, months)),
          Date.new!(2026, first_month, 1)
        )

      {:ok, walked} = Tempo.walk(grouping, :day)

      assert {grouping, Enum.count(walked)} == {grouping, days}
    end
  end

  test "a year walked at the quarter is its four quarters" do
    assert {:ok, quarters} = Tempo.walk(~o"2026", :quarter)
    assert Enum.to_list(quarters) == [~o"2026-33", ~o"2026-34", ~o"2026-35", ~o"2026-36"]
  end

  # Tempo's lowercase shorthand (decision 66): a quarter `q` and a half `h`,
  # read as the groupings above and written back as the standard writes them.
  test "a quarter written q and a half written h are the standard's groupings" do
    for {shorthand, standard} <- [
          {"2026Y1q", "2026Y33M"},
          {"2026Y2q", "2026Y34M"},
          {"2026Y3q", "2026Y35M"},
          {"2026Y4q", "2026Y36M"},
          {"2026Y1h", "2026Y40M"},
          {"2026Y2h", "2026Y41M"}
        ] do
      assert Tempo.from_iso8601(shorthand) == Tempo.from_iso8601(standard)
    end

    assert Tempo.to_iso8601(~o"2026Y2q") == {:ok, "2026Y34M"}
  end

  test "a quarter or a half the year has not is refused" do
    assert {:error, %Tempo.ParseError{}} = Tempo.from_iso8601("2026Y5q")
    assert {:error, %Tempo.ParseError{}} = Tempo.from_iso8601("2026Y3h")
    assert {:error, %Tempo.ParseError{}} = Tempo.from_iso8601("2026Y0q")
  end

  # ISO 8601-2 section 5.3 makes `2018-34` the group `2018-2G3MU`, and
  # section 5.4.2 counts what is written after a group within it.
  describe "a unit after a quarter is counted within it" do
    test "a month and a day are the quarter's, to its last and no further" do
      for calendar <- [Calendar.ISO, Calendrical.Hebrew, Calendrical.Coptic, Calendrical.NRF],
          year <- [2024, 2026],
          quarter <- 1..4,
          unit <- [:month, :day] do
        parts = [year: year, quarter: quarter, calendar: calendar]
        {:ok, walk} = Tempo.walk(Tempo.new!(parts), unit)
        walked = Enum.to_list(walk)

        for {value, number} <- Enum.with_index(walked, 1) do
          counted = Tempo.new!([{unit, number} | parts])
          assert {counted, true} == {counted, Tempo.equal?(counted, value)}
        end

        assert {:error, %Tempo.InvalidDateError{unit: ^unit}} =
                 Tempo.new([{unit, length(walked) + 1} | parts])
      end
    end

    test "a quarter and its group say the same" do
      for {quarter, group, date} <- [
            {~o"2026Y34M1M", ~o"2026Y2G3MU1M", ~o"2026-04"},
            {~o"2026Y34M-1M", ~o"2026Y2G3MU-1M", ~o"2026-06"},
            {~o"2026Y34M1M15D", ~o"2026Y2G3MU1M15D", ~o"2026-04-15"},
            {~o"2026Y34M50D", ~o"2026Y2G3MU50D", ~o"2026-05-20"},
            {~o"2026Y34M-1D", ~o"2026Y2G3MU-1D", ~o"2026-06-30"},
            {~o"2026Y34M1W", ~o"2026Y2G3MU1W", ~o"2026-W15"},
            {~o"2026Y34M1M2W", ~o"2026Y2G3MU1M2W", ~o"2026-W15"},
            {~o"2026Y34M50DT9H", ~o"2026Y2G3MU50DT9H", ~o"2026-05-20T09"}
          ] do
        assert {quarter, true} == {quarter, Tempo.equal?(quarter, date)}
        assert {group, true} == {group, Tempo.equal?(group, date)}
        assert Tempo.to_string(quarter) == Tempo.to_string(date)
      end
    end

    test "a reading of the clock is of each day of the quarter or the group" do
      for value <- [~o"2026Y34MT9H", ~o"2026Y2G3MUT9H"] do
        {:ok, members} = Tempo.members(value)
        members = Enum.to_list(members)

        assert Enum.count(members) == 91
        assert Tempo.equal?(hd(members), ~o"2026-04-01T09")
        assert Tempo.equal?(List.last(members), ~o"2026-06-30T09")
      end
    end

    test "the value a quarter is extended to is its days, counted" do
      assert Tempo.extend(~o"2026Y2q") == {:ok, ~o"2026Y34M{1..91}D"}
      assert Tempo.extend(~o"2026Y2G3MU2M") == {:ok, ~o"2026Y2G3MU2M{1..31}D"}
    end

    test "an end written short is counted where its start is" do
      assert Tempo.equal?(~o"2026Y34M1M/3M", ~o"2026-04/2026-06")
      assert Tempo.equal?(~o"2026Y34M/6M", ~o"2026-04/2026-06")
    end
  end

  test "the standard's own examples of a unit after a group" do
    assert Tempo.equal?(~o"2018Y2G3MU50D", ~o"2018-05-20")
    assert Tempo.equal?(~o"2018Y3G60DU6D", ~o"2018-05-06")
    # Hours are counted from zero, as the clock's are.
    assert Tempo.equal?(~o"2018Y20GT12HU3H", ~o"2018-01-10T15")
    assert Tempo.equal?(~o"2018Y9M2DT3GT8HU0H30M", ~o"2018-09-02T16:30")
  end

  test "a day or a reading in a group of months with no year needs one" do
    for value <- [~o"2G3MUT9H", ~o"2G3MU{1..3}D", ~o"2G3MU1M{1,2}D", ~o"2G3MU1MT9H"] do
      assert {:error, %Tempo.ConversionError{reason: :needs_a_year}} = Tempo.to_interval(value)
    end
  end

  test "a list of groupings is each of them" do
    assert ~o"2026Y{33,34}M" == Tempo.new!(year: 2026, quarter: [1, 2])
    assert Enum.to_list(~o"2026Y{33,34}M") == [~o"2026Y1q", ~o"2026Y2q"]
    assert Enum.to_list(~o"2026Y{40,41}M") == [~o"2026Y1h", ~o"2026Y2h"]
    assert Tempo.select(~o"2026", ~o"{33,35}M") == {:ok, ~o"{2026Y1q,2026Y3q}"}
  end

  # What no year has is no date, whether or not a year is written.
  describe "a unit past the end of what it is counted in, with no year" do
    test "is refused as it is with one" do
      for text <- [
            "34M4M",
            "34M10M",
            "34M10M5D",
            "34M120D",
            "34M20W",
            "34M1M31D",
            "1G3MU5M",
            "1h7M",
            "1h200D",
            "6M6W",
            "6M-6W",
            "54W",
            "34M5M[u-ca=hebrew]"
          ] do
        assert {:error, %Tempo.InvalidDateError{}} = Tempo.from_iso8601(text)
        assert {:error, %Tempo.InvalidDateError{}} = Tempo.from_iso8601("5784Y" <> text)
      end
    end

    test "is read where any year has it" do
      # Q1 has 91 days in a leap year, and Hebrew leap years a longer quarter.
      for text <- [
            "33M91D",
            "34M3M",
            "35M92D",
            "34M13W",
            "1h182D",
            "6M5W",
            "53W",
            "34M4M[u-ca=hebrew]",
            "385O[u-ca=hebrew]"
          ] do
        assert {:ok, value} = Tempo.from_iso8601(text)
        assert Tempo.to_iso8601(value) == {:ok, String.replace(text, "1h", "1G6MU")}
      end
    end

    test "is a week the month has, where the year is known" do
      assert {:ok, _} = Tempo.from_iso8601("2026Y10M5W")
      assert {:error, %Tempo.InvalidDateError{}} = Tempo.from_iso8601("2026Y6M5W")
      assert {:error, %Tempo.InvalidDateError{}} = Tempo.from_iso8601("2026Y10M25W")
      assert {:error, %Tempo.InvalidDateError{}} = Tempo.new(year: 2026, month: 6, week: 24)
    end
  end
end
