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
    # An explicit shift ahead of UTC with a `+`, as Tempo 1.x wrote one.
    {"2018Y1M15DT12H0MZ+5H0M", "2018Y1M15DT12H0MZ5H0M"},
    {"2018Y1M15DT12H0MZ+5H30M[Asia/Kolkata]", "2018Y1M15DT12H0MZ5H30M[Asia/Kolkata]"},
    {"T12HZ+5H", "T12HZ5H"},
    {"2018Y1M15DZ+5H", "2018Y1M15DZ5H"},
    {"T12HZ+0H", "T12HZ0H0M"},
    {"2018Y1M15DT9HZ+5H/T10HZ+5H", "2018Y1M15DT9HZ5H/T10HZ5H"},
    {"{T9HZ+5H,T10HZ+5H}", "{T9HZ5H,T10HZ5H}"},
    {"R/2018Y1M15DT9HZ+5H/P1D", "R/2018Y1M15DT9HZ5H/P1D"},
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

  test "an explicit shift is a sign and clock units, and nothing else" do
    for text <- [
          "T12HZ+",
          "T12HZ-",
          "T12HZ++5H",
          "T12HZ+-5H",
          "T12HZ+05:00",
          "2018-01-15T12:00Z+05"
        ] do
      assert {:error, %ParseError{}} = Tempo.from_iso8601(text)
    end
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

  # ISO 8601-2 §13: `F` is how often a recurrence repeats, and the interval
  # before it how long each occurrence is.
  describe "a repeat rule's frequency" do
    test "gives the occurrences of the standard's examples" do
      for {text, occurrences} <- [
            # §13.6.2, Examples 1 to 3.
            {"R3/2018Y1M/P1M/F3M", ["2018-01", "2018-04", "2018-07"]},
            {"R3/2018Y1M1D/P1D/F3M", ["2018-01-01", "2018-04-01", "2018-07-01"]},
            {"R2/2018Y1M1DT0M/PT10M/F1M",
             ["2018-01-01T00:00/2018-01-01T00:10", "2018-02-01T00:00/2018-02-01T00:10"]},
            # §13.5, Examples 1 and 3.
            {"R2/20150929T140000/20150929T153000/F2W",
             ["2015-09-29T14:00/2015-09-29T15:30", "2015-10-13T14:00/2015-10-13T15:30"]},
            {"R2/PT2H30M0S/20150929T153000/F2W",
             ["2015-09-29T13:00/2015-09-29T15:30", "2015-10-13T13:00/2015-10-13T15:30"]},
            # §13.6.1, Examples 1 and 3.
            {"R3/2018-08-08/P1D/F1YL{3,8}M8DN", ["2018-08-08", "2019-03-08", "2019-08-08"]},
            {"R3/2018-09-05/P1D/F1YL9M3K1IN", ["2018-09-05", "2019-09-04", "2020-09-02"]},
            {"R2/2018-08-01T10:20:00/PT10M/F1ML{1,10}DT10H20M0SN",
             ["2018-08-01T10:20/2018-08-01T10:30", "2018-08-10T10:20/2018-08-10T10:30"]},
            # §13.6.3, Examples 2 and 3.
            {"R2/2018-08-01T01:02:03/PT5M/F1D",
             [
               "2018-08-01T01:02:03/2018-08-01T01:07:03",
               "2018-08-02T01:02:03/2018-08-02T01:07:03"
             ]},
            {"R3/2018Y8M1DT1H/P1D/F2ML{1,3}DN",
             [
               "2018-08-01T01/2018-08-02T01",
               "2018-08-03T01/2018-08-04T01",
               "2018-10-01T01/2018-10-02T01"
             ]}
          ] do
        assert_occurrences(text, occurrences)
      end
    end

    test "keeps the start's place in each repeat, however the start is written" do
      for {text, occurrences} <- [
            {"R2/2018-01-03/P1D/F2W", ["2018-01-03", "2018-01-17"]},
            {"R2/2018-05-12/P1D/F1Y", ["2018-05-12", "2019-05-12"]},
            {"R3/2018-01-31/P1D/F1M", ["2018-01-31", "2018-03-31", "2018-05-31"]},
            {"R2/2018Y40O/P1D/F1M", ["2018-02-09", "2018-03-09"]},
            {"R2/2018Y2W3K/P1D/F1M", ["2018-01-10", "2018-02-10"]},
            {"R2/2018Y2W/P1W/F2W", ["2018-W02", "2018-W04"]},
            {"R2/2018Y34M/P1D/F1Y", ["2018-04-01", "2019-04-01"]},
            {"R2/2018/P1D/F1M", ["2018-01-01", "2018-02-01"]},
            {"R2/2018-02-28/2018-03-02/F1M", ["2018-02-28/2018-03-02", "2018-03-28/2018-03-30"]},
            {"R2/2018-01-01T09/PT5M/FT15M",
             ["2018-01-01T09:00/2018-01-01T09:05", "2018-01-01T09:15/2018-01-01T09:20"]},
            {"{R2/2018-01-01/P1D/F1M}", ["2018-01-01", "2018-02-01"]}
          ] do
        assert_occurrences(text, occurrences)
      end
    end

    test "is written back as it was" do
      for {text, written} <- [
            {"R/2018Y1M1D/P1D/F3M", "R/2018Y1M1D/P1D/F3M"},
            {"R5/2018Y1M1DT0M/PT10M/F1M", "R5/2018Y1M1DT0H0M/PT10M/F1M"},
            {"R/2018Y1M1D/P1D/2019Y/F3M", "R/2018Y1M1D/P1D/2019Y/F3M"},
            {"R/2018Y1M1DT9H/PT5M/F1H", "R/2018Y1M1DT9H/PT5M/FT1H"},
            {"R/2018Y1M1DT9H/PT5M/FT15M", "R/2018Y1M1DT9H/PT5M/FT15M"},
            {"R/5779Y1M1D/P2D/F1Y[u-ca=hebrew]", "R/5779Y1M1D/P2D/F1Y[u-ca=hebrew]"},
            {"R/2018Y1M1D/P1D/F1YL7M4DN", "R/2018Y1M1D/P1Y/FLL7M4DN/P1DN"},
            {"R/2018Y1M1D/P3M/FLLN/P1DN", "R/2018Y1M1D/P1D/F3M"}
          ] do
        assert {:ok, recurrence} = Tempo.from_iso8601(text)
        assert {text, Tempo.to_iso8601(recurrence)} == {text, {:ok, written}}
        assert {text, Tempo.from_iso8601(written)} == {text, {:ok, recurrence}}
      end
    end

    test "is refused where it is none, or the interval has no length" do
      for text <- [
            "R/2018-01-01/P1D/F0M",
            "R/2018-01-01/P1D/F5C",
            "R/2018-01-01/P1D/FT1D",
            "R/2018-01-01/P1D/F",
            "R/2018-01-01/../F1M",
            "R/../2018-01-01/F1M",
            "R/2018-01-02/2018-01-01/F1M"
          ] do
        assert {^text, {:error, %_{__exception__: true}}} = {text, Tempo.from_iso8601(text)}
      end
    end
  end

  defp assert_occurrences(text, expected) do
    {:ok, recurrence} = Tempo.from_iso8601(text)
    {:ok, interval} = Tempo.to_interval(recurrence)
    {:ok, members} = Tempo.members(interval)
    members = Enum.to_list(members)

    assert {text, length(members)} == {text, length(expected)}

    for {member, written} <- Enum.zip(members, expected) do
      assert {text, member, Tempo.equal?(member, Tempo.from_iso8601!(written))} ==
               {text, member, true}
    end
  end
end
