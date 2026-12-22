defmodule Tempo.Reader.WrittenFormsTest do
  use ExUnit.Case, async: true

  alias Tempo.ParseError

  # The less common written forms: each is read, written in the explicit
  # form of ISO 8601-2, and read back from what was written as the same
  # expression.

  @forms [
    # Sets: a range, a step, a count from the end, an exclusion.
    {"2026Y{1..12//3}M", "2026Y{1..12//3}M"},
    {"2026Y{1..-1}M", "2026Y{1..-1}M"},
    {"{2020Y..2024Y,^2022Y}", "{2020Y..2024Y,^2022Y}"},
    # A recurrence over a domain of years, filtered to the even, the odd,
    # the leap and the common.
    {"R/{2020Y..2030Y}e/P1Y/FL7M4DN", "R/{2020Y..2030Y}e/P1Y/FL7M4DN"},
    {"R/{2020Y..2030Y}o/P1Y/FL7M4DN", "R/{2020Y..2030Y}o/P1Y/FL7M4DN"},
    {"R/{2020Y..2030Y}l/P1Y/FL7M4DN", "R/{2020Y..2030Y}l/P1Y/FL7M4DN"},
    {"R/{2020Y..2030Y}c/P1Y/FL7M4DN", "R/{2020Y..2030Y}c/P1Y/FL7M4DN"},
    # A member of a set with an open end: "and later" is written back as the
    # interval it is, which is read as it was written.
    {"{2026-06-03..}", "{2026Y6M3D/..}"},
    {"{2026-06-03/..}", "{2026Y6M3D/..}"},
    {"{..2026-06-03}", "{../2026Y6M3D}"},
    {"{../2026-06-03}", "{../2026Y6M3D}"},
    {"{2026-06-01,2026-06-03/..}", "{2026Y6M1D,2026Y6M3D/..}"},
    {"{../..}", "{../..}"},
    # Rules: an event in a zone, a week start.
    {"R/../P1Y/FL(march-equinox@+09:00)eN", "R/../P1Y/FL(march-equinox@+09:00)eN"},
    {"R/2026-01-01/P1W/FL1KN[u-fw=sun]", "R/2026Y1M1D/P1W/FL1KN[u-fw=sun]"},
    # IXDTF suffixes: an offset, a critical zone, tags, a zone before a calendar.
    {"2026-06-15T10:00[+02:00]", "2026Y6M15DT10H0M[+02:00]"},
    {"2026-06-15T10:00[-05:30]", "2026Y6M15DT10H0M[-05:30]"},
    {"2026-06-15T10:00[!Europe/Paris]", "2026Y6M15DT10H0M[!Europe/Paris]"},
    {"2026-06-15[x-a=b][x-c=d]", "2026Y6M15D[x-a=b][x-c=d]"},
    # A fraction of an hour or a minute is the minutes and seconds it names.
    {"2026-06-15T10.5", "2026Y6M15DT10H30M"},
    {"2026-06-15T10:30.5", "2026Y6M15DT10H30M30S"},
    {"T10.25H", "T10H15M"},
    {"2026-06-15T10:30:15.25", "2026Y6M15DT10H30M15.25S"},
    # Divisions of a year: a quarter is its own unit, a third and a half are groups.
    {"2026-33", "2026Y33M"},
    {"2026-37", "2026Y1G4MU"},
    {"2026-40", "2026Y1G6MU"},
    {"2026Y2G3MU", "2026Y2G3MU"},
    # A recurrence starts at a value whose year is a set, where a set alone is a domain.
    {"R3/{2026,2028}Y6M15D/P1D", "R3/{2026,2028}Y6M15D/P1D"},
    {"R3/{2026..2028}Y6M15D/P1D", "R3/{2026..2028}Y6M15D/P1D"},
    # Durations: nothing, a negative, a fraction.
    {"PT0S", "PT0S"},
    {"-P1D", "P-1D"},
    {"P1.5D", "P1.5D"},
    {"PT1.5H", "PT1.5H"},
    # Qualifiers, significant digits, unspecified digits, years beyond four digits.
    {"?2026-06-15", "2026?Y6M15D"},
    {"2026-06-~15", "2026Y6M15~D"},
    {"1950S2", "1950S2Y"},
    {"XXXX-12-25", "XXXXY12M25D"},
    {"2026-1X", "2026Y1XM"},
    {"-0044-03-15", "-44Y3M15D"},
    {"Y12026", "12026Y"},
    # An expanded year of five or more digits, delimited by a `-` (ISO 8601-1
    # §5.2.2.3, Amendment 1 §4.3.2), and the agreed six alone.
    {"+12345-06-15", "12345Y6M15D"},
    {"-12345-06-15", "-12345Y6M15D"},
    {"+1234567-06", "1234567Y6M"},
    {"+12345-W15", "12345Y15W"},
    {"+002023", "2023Y"}
  ]

  for {text, written} <- @forms do
    test "#{text} is written #{written}, and reads back" do
      assert {:ok, read} = Tempo.from_iso8601(unquote(text))
      assert Tempo.to_iso8601(read) == {:ok, unquote(written)}
      assert Tempo.from_iso8601(unquote(written)) == {:ok, read}
    end
  end

  test "a signed run of five digits alone is no year: the standard's six-digit agreement makes it a decade" do
    assert {:error, %ParseError{}} = Tempo.from_iso8601("+12345")
  end

  describe "a suffix that cannot be read" do
    test "a zone after a tag is said to be out of order" do
      assert {:error, %ParseError{reason: {:zone_after_tags, "Europe/Paris"}}} =
               Tempo.from_iso8601("2026-06-15[u-ca=hebrew][Europe/Paris]")
    end

    test "a bracket that is not closed, is empty, or holds an offset with no colon" do
      for text <- ["2026-06-15[nonsense", "2026-06-15[]", "2026-06-15T10:00[+0200]"] do
        assert {^text, {:error, %ParseError{reason: "text after the value"}}} =
                 {text, Tempo.from_iso8601(text)}
      end
    end

    test "a critical tag Tempo cannot act on is an error, and an elective one is kept" do
      assert {:error, %ParseError{reason: {:critical, "x-foo=bar"}}} =
               Tempo.from_iso8601("2026-06-15[!x-foo=bar]")

      assert {:ok, tagged} = Tempo.from_iso8601("2026-06-15[x-foo=bar]")
      assert Tempo.metadata(tagged) == %{ixdtf_tags: %{"x-foo" => ["bar"]}}
    end

    test "a calendar no name reads to is an error" do
      assert {:error, %ParseError{reason: {:calendar, _name}}} =
               Tempo.from_iso8601("2026-06-15[u-ca=klingon]")
    end
  end

  describe "an hour or a minute left out above a finer unit" do
    # ISO 8601-2 §7.10: a component of a higher order than the lowest
    # written, left out, is zero where it can be.
    test "is zero in a value with a coarser unit written" do
      for {text, written} <- [
            {"2018Y8M8DT30M0SZ", "2018Y8M8DT0H30M0SZ"},
            {"1985Y4M15DT15H10S", "1985Y4M15DT15H0M10S"},
            {"2018Y8M8DT30M", "2018Y8M8DT0H30M"},
            {"2018Y8M8DT0S", "2018Y8M8DT0H0M0S"},
            {"2018Y8M8DT{0,30}M", "2018Y8M8DT0H{0,30}M"},
            {"2018Y8M8DTX5M", "2018Y8M8DT0HX5M"},
            {"2018Y40OT30M", "2018Y40OT0H30M"},
            {"2018Y2W1KT30M", "2018Y2W1KT0H30M"},
            {"8M8DT30M", "8M8DT0H30M"},
            {"T10H30S", "T10H0M30S"},
            {"2018Y8M8DT30M?", "2018Y8M8DT0H30M?"},
            {"2018Y8M8DT30?M", "2018Y8M8DT0H30?M"},
            {"{2018Y8M8DT30M,2018Y8M9DT45M}", "{2018Y8M8DT0H30M,2018Y8M9DT0H45M}"},
            {"R3/2018Y8M8DT30M/P1D", "R3/2018Y8M8DT0H30M/P1D"}
          ] do
        assert {:ok, value} = Tempo.from_iso8601(text)
        assert {text, Tempo.to_iso8601(value)} == {text, {:ok, written}}
        assert {text, Tempo.from_iso8601(written)} == {text, {:ok, value}}
      end
    end

    test "is one value, not one in each hour" do
      {:ok, value} = Tempo.from_iso8601("2018Y8M8DT30M")
      {:ok, exact} = Tempo.from_iso8601("2018-08-08T00:30")

      assert value == exact
      assert {:ok, [_one]} = Tempo.members(value)
    end

    test "is the start's at the end of an interval, and zero where the start has none" do
      for {text, written} <- [
            {"2026Y1M5DT9H15M/T30M", "2026Y1M5DT9H15M/T9H30M"},
            {"2026Y1M5DT9H15M/2026Y1M6DT30M", "2026Y1M5DT9H15M/6DT0H30M"},
            {"2026Y1M5DT30M/T45M", "2026Y1M5DT0H30M/T0H45M"}
          ] do
        assert {:ok, interval} = Tempo.from_iso8601(text)
        assert {text, Tempo.to_iso8601(interval)} == {text, {:ok, written}}
      end
    end

    # A minute alone is one of whatever hour it is asked of, a selection's is
    # of each hour, and a group of minutes is counted in the day.
    test "is left out as written where nothing coarser is, in a selection and of a group" do
      for text <- ["T30M", "T30M0S", "LT30MN", "T20GT30MU", "2018Y8M8DT20GT30MU"] do
        assert {:ok, value} = Tempo.from_iso8601(text)
        assert {text, Tempo.to_iso8601(value)} == {text, {:ok, text}}
      end
    end
  end
end
