defmodule Tempo.SelectTest do
  use ExUnit.Case, async: true

  import Tempo.Sigils

  alias Tempo.ConversionError
  alias Tempo.Interval
  alias Tempo.IntervalSet
  alias Tempo.RRule

  # Selection (`plans/architecture-redesign.md`, section 7.4 and section 18):
  # one engine for selectors, selections written in a value, repeat rules,
  # domains, exclusions and workdays.

  # A base with no end is selected in as it is walked, and raises there
  # what one with an end returns.
  defp first_of(base, selector) do
    with {:ok, found} <- Tempo.select(base, selector), do: {:ok, Enum.at(found, 0)}
  rescue
    exception in ConversionError -> {:error, exception}
  end

  defp days(result) do
    result
    |> ok()
    |> IntervalSet.map(&Tempo.day/1)
  end

  defp texts(result) do
    result
    |> ok()
    |> IntervalSet.map(&Tempo.to_iso8601!/1)
  end

  defp ok({:ok, value}) do
    value
  end

  describe "select/3" do
    test "selects by the parts a value with no year names" do
      assert days(Tempo.select(~o"2026-02", [1, 15])) == [1, 15]
      assert days(Tempo.select(~o"2026-06", ~o"5K")) == [5, 12, 19, 26]
      assert texts(Tempo.select(~o"2026", ~o"12M25D")) == ["2026Y12M25D"]
      assert texts(Tempo.select(~o"2026", ~o"10O")) == ["2026Y10O"]

      assert texts(Tempo.select(~o"2026/2028", ~o"12M25D")) == [
               "2026Y12M25D",
               "2027Y12M25D",
               "2028Y12M25D"
             ]
    end

    test "selects a time of day through the zone, and nothing where the clock skips" do
      assert texts(Tempo.select(~o"2026-06-15T09:00Z/2026-06-15T17:00Z", ~o"T10:30")) == [
               "2026Y6M15DT10H30MZ"
             ]

      assert [] = texts(Tempo.select(~o"2024-03-10[America/New_York]", ~o"T02"))

      assert [] = texts(Tempo.select(~o"2024-03-10[America/New_York]", ~o"T02:30"))
    end

    # Decision 153: an interval is what the clock shows of it. One selected
    # and one a window places are the same, and read back.
    test "begins an interval at a skipped reading as the clock comes back" do
      for {base, interval, expected} <- [
            {~o"2024-03-10[America/New_York]", ~o"T02/T04",
             ~o"2024-03-10T03/T04[America/New_York]"},
            {~o"2024-03-10[America/New_York]", ~o"T02:30/T04",
             ~o"2024-03-10T03/T04[America/New_York]"},
            {~o"2024-03-10[America/New_York]", ~o"T02:30/T03:15",
             ~o"2024-03-10T03:00/T03:15[America/New_York]"},
            {~o"2024-03-10[America/New_York]", ~o"T02:30/PT2H",
             ~o"2024-03-10T03/T05[America/New_York]"},
            {~o"2024-03-10[America/New_York]", ~o"T02:30/T02:15",
             ~o"2024-03-10T03:00/2024-03-11T02:15[America/New_York]"},
            {~o"2024Y3M[America/New_York]", ~o"10DT2H30M/10DT4H",
             ~o"2024-03-10T03/T04[America/New_York]"},
            {~o"2024Y10W[America/New_York]", ~o"7KT2H30M/7KT4H",
             ~o"2024-03-10T03/T04[America/New_York]"},
            {~o"2026-10-04[Australia/Lord_Howe]", ~o"T02/T04",
             ~o"2026-10-04T02:30/T04:00[Australia/Lord_Howe]"},
            {~o"2011-12[Pacific/Apia]", ~o"30D/31D", ~o"2011-12-31[Pacific/Apia]"},
            {~o"2011-12[Pacific/Apia]", ~o"30DT22H/31DT2H", ~o"2011-12-31T00/T02[Pacific/Apia]"}
          ] do
        assert {:ok, selected} = Tempo.select(base, interval)
        assert Tempo.equal?(selected, expected), "#{inspect(interval)} in #{inspect(base)}"
        assert Tempo.equal?(selected, Tempo.to_interval!(interval, within: base))
        assert {:ok, ^selected} = Tempo.from_iso8601(Tempo.to_iso8601!(selected))
      end
    end

    test "gives nothing for an interval the clock skips all of" do
      for {day, interval} <- [
            {~o"2024-03-10[America/New_York]", ~o"T02/T03"},
            {~o"2024-03-10[America/New_York]", ~o"T02:15/T02:45"},
            {~o"2011-12[Pacific/Apia]", ~o"30DT9H/T10H"},
            {~o"2011-12[Pacific/Apia]", ~o"30D/30D"}
          ] do
        assert [] = texts(Tempo.select(day, interval))
        assert {:ok, []} = Tempo.members(Tempo.to_interval!(interval, within: day))
      end
    end

    test "ends an interval at the next midnight where the day's own is skipped" do
      day = ~o"2026-09-06[America/Santiago]"
      expected = ~o"{2026-09-06T01/2026-09-07T00}[America/Santiago]"

      assert {:ok, selected} = Tempo.select(day, ~o"T01/T00")
      assert Tempo.equal?(selected, expected)
      assert Tempo.equal?(Tempo.to_interval!(~o"T01/T00", within: day), expected)
    end

    # One that ends at a skipped reading ends where a shift lands it, and
    # reads back.
    test "ends an interval at a skipped reading as a window does" do
      day = ~o"2024-03-10[America/New_York]"

      for {interval, expected} <- [
            {~o"T01/T02:30", ~o"{2024-03-10T01/T03:30}[America/New_York]"},
            {~o"T01/T02", ~o"{2024-03-10T01/T03}[America/New_York]"}
          ] do
        assert {:ok, selected} = Tempo.select(day, interval)
        assert Tempo.equal?(selected, expected)
        assert Tempo.equal?(selected, Tempo.to_interval!(interval, within: day))
        assert {:ok, ^selected} = Tempo.from_iso8601(Tempo.to_iso8601!(selected))
      end
    end

    # Decision 152: what is selected is in the calendar and the zone of what
    # it is selected from.
    test "answers in the base's calendar and zone" do
      nine = ~o"R/../P1D/FLT9HN"

      assert Tempo.select(~o"2026-06-15[Europe/Paris]", nine) ==
               {:ok, ~o"{2026-06-15T09/T10}[Europe/Paris]"}

      assert Tempo.select(~o"5786Y7M1D[u-ca=hebrew]", nine) ==
               {:ok, ~o"{5786Y7M1DT9H/T10H}[u-ca=hebrew]"}

      assert {:ok, ours} =
               Tempo.select(~o"2026-06-15[Europe/Paris]", ~o"R/2026-06-15T09Z/P1D/FLT9HN")

      assert Tempo.equal?(ours, ~o"{2026-06-15T11/T12}[Europe/Paris]")
      assert {:ok, ^ours} = Tempo.from_iso8601(Tempo.to_iso8601!(ours))

      for base <- [~o"2026-06-15[Europe/Paris]", ~o"2026-06-15T00Z/2026-06-16T00Z"] do
        assert {:error, %Tempo.FrameError{reason: :floating_and_zoned}} =
                 Tempo.select(base, ~o"R/2026-06-15T09/P1D/FLT9HN")
      end
    end

    test "selects by a selection, a recurrence, a list of selectors and a function" do
      assert texts(Tempo.select(~o"2026", ~o"L1K1IN")) == ["2026Y1M5D"]
      assert texts(Tempo.select(~o"P1M/2026-07-01", ~o"L5K-1IN")) == ["2026Y6M26D"]
      assert days(Tempo.select(~o"2026-06", ~o"R/2026-01-01/P1D/FL1KN")) == [1, 8, 15, 22, 29]
      assert days(Tempo.select(~o"2026-06", [~o"1D", ~o"5K"])) == [1, 5, 12, 19, 26]
      assert days(Tempo.select(~o"2026-06", fn _period -> 1..3 end)) == [1, 2, 3]
      assert {:error, %ArgumentError{}} = Tempo.select(~o"2026-06", fn _period -> :every_day end)
      assert {:error, %ArgumentError{}} = Tempo.select(~o"2026-06", ~o"2026-06-15")
    end

    test "a list answers in the order of time, each span once" do
      assert days(Tempo.select(~o"2026-06", [~o"20D", ~o"5D", ~o"5D"])) == [5, 20]
      assert days(Tempo.select(~o"2026-06", [20, 5, 5, 4..6])) == [4, 5, 6, 20]

      assert texts(Tempo.select(~o"2026-06/2026-07", [~o"20D", ~o"5D"])) ==
               ["2026Y6M5D", "2026Y6M20D", "2026Y7M5D", "2026Y7M20D"]
    end

    test "keeps the period's metadata on each value" do
      term = Tempo.put_metadata(~o"2027-07-19/2027-07-21", %{term: 3})
      {:ok, days} = Tempo.select(term, Tempo.workdays(:AU))
      assert IntervalSet.map(days, &Tempo.metadata/1) == [%{term: 3}, %{term: 3}, %{term: 3}]
    end
  end

  describe "a base with no end" do
    test "is selected as it is walked" do
      {:ok, workdays} = Tempo.select(~o"2026-06-15/..", Tempo.workdays(:US))
      assert Enum.at(workdays, 5) == ~o"2026-06-22"
      assert IntervalSet.first(workdays) == ~o"2026-06-15"

      assert workdays
             |> IntervalSet.walk()
             |> Enum.take(2)
             |> Enum.map(&Tempo.to_iso8601!/1) == [
               "2026Y6M15D/2026Y6M15D",
               "2026Y6M16D/2026Y6M16D"
             ]

      assert {:error, %Tempo.Iso8601EncodeError{reason: :lazy_set}} = Tempo.to_iso8601(workdays)
    end

    test "is busy time a shift skips, read only as far as the shift reaches" do
      {:ok, weekends} = Tempo.select(~o"2026-06-18/..", Tempo.weekends(:US))

      assert Tempo.shift(~o"2026-06-18T16:00", ~o"P3D", skipping: weekends) ==
               {:ok, ~o"2026-06-23T16:00"}

      assert Tempo.shift(~o"2026-06-18", ~o"P3D", skipping: weekends) == {:ok, ~o"2026-06-23"}

      assert {:error, %Tempo.ConversionError{reason: :unbounded}} =
               Tempo.shift(~o"2026-06-18", ~o"-P3D", skipping: weekends)
    end
  end

  describe "a selection's bounds" do
    # What no period of the calendar has is refused (law 7); what some
    # periods have is kept, as RFC 5545 keeps a BYMONTHDAY a month lacks.
    test "a unit no period has is refused, where it is read or built" do
      assert {:error,
              %Tempo.InvalidDateError{unit: :day, reason: {:out_of_range, 32, 1..31}} = error} =
               Tempo.from_iso8601("L32DN")

      assert Exception.message(error) =~ "its day is 32"
      assert {:error, %Tempo.InvalidDateError{unit: :month}} = Tempo.from_iso8601("2026YL13MN")
      assert {:error, %Tempo.InvalidDateError{unit: :hour}} = Tempo.from_iso8601("LT25HN")

      assert {:error, %Tempo.InvalidDateError{unit: :day_of_week}} =
               Tempo.from_iso8601("L{1K1I,9K-1I}N")

      assert {:error, %Tempo.InvalidDateError{unit: :month}} =
               Tempo.from_iso8601("LL13M25DN/P8D1K-1IN")

      assert {:error, %Tempo.InvalidDateError{unit: :month}} =
               Tempo.from_iso8601("R/../P1Y/FL13MN")

      assert {:error, %Tempo.InvalidDateError{unit: :month}} = Tempo.selection(month: 13)
    end

    test "a unit some periods have is kept" do
      assert {:ok, _} = Tempo.from_iso8601("L31DN")
      assert {:ok, _} = Tempo.from_iso8601("L2M29DN")
      assert {:ok, _} = Tempo.from_iso8601("L-1DN")
      assert {:ok, _} = Tempo.from_iso8601("LT23H59M60SN")
      assert {:ok, _} = Tempo.from_iso8601("R/../P1Y/FL13M1DN[u-ca=hebrew]")
    end
  end

  describe "a selection written in a value" do
    test "names the values it picks, with the units after it on each" do
      assert texts(Tempo.to_interval(~o"2026Y6ML1K1IN")) == ["2026Y6M1D/2026Y6M1D"]

      assert Enum.map(ok(Tempo.members(~o"2026Y6ML1KNT10H")), &Tempo.to_iso8601!/1) ==
               [
                 "2026Y6M1DT10H",
                 "2026Y6M8DT10H",
                 "2026Y6M15DT10H",
                 "2026Y6M22DT10H",
                 "2026Y6M29DT10H"
               ]

      assert Enum.count(~o"2026Y6ML1KN") == 5
      assert texts(Tempo.to_interval(~o"2026YL-1M-1DN")) == ["2026Y12M31D/2026Y12M31D"]
      assert texts(Tempo.to_interval(~o"2026Y6M15DLT-1HN")) == ["2026Y6M15DT23H/16DT0H"]
      assert texts(Tempo.to_interval(~o"2026Y6ML-1K1IN")) == ["2026Y6M7D/2026Y6M7D"]
    end

    # June 2026 has five Mondays: the 1st, 8th, 15th, 22nd and 29th. Each end
    # of a range of positions is counted first, from the end where it is
    # negative, as each end of a range of a unit's values is.
    test "counts each end of a range of positions, from the end where it is negative" do
      assert days(Tempo.to_interval(~o"2026Y6ML1K{2..-1}IN")) == [8, 15, 22, 29]
      assert days(Tempo.to_interval(~o"2026Y6ML1K{-3..-1}IN")) == [15, 22, 29]
      assert days(Tempo.to_interval(~o"2026Y6ML1K{-2..5}IN")) == [22, 29]
      assert days(Tempo.to_interval(~o"2026Y6ML1K{2..9}IN")) == [8, 15, 22, 29]
      assert days(Tempo.to_interval(~o"2026Y6ML1K{1..-1//2}IN")) == [1, 15, 29]
      assert [] = days(Tempo.to_interval(~o"2026Y6ML1K{4..-3}IN"))

      {:ok, from_the_second} = Tempo.selection(day_of_week: 1, instance: [2..-1//1])
      assert days(Tempo.select(~o"2026-06", from_the_second)) == [8, 15, 22, 29]

      assert texts(Tempo.to_interval(~o"R/2026-01-01/P1M/FL1K{2..-1}IN", within: ~o"2026-01")) ==
               ["2026Y1M12D/2026Y1M12D", "2026Y1M19D/2026Y1M19D", "2026Y1M26D/2026Y1M26D"]
    end

    test "with no year is placed by the window" do
      assert texts(Tempo.to_interval(~o"L12M25DN", within: ~o"2026/2027")) == [
               "2026Y12M25D/2026Y12M25D",
               "2027Y12M25D/2027Y12M25D"
             ]

      assert {:error, %Tempo.ConversionError{reason: :needs_a_year}} =
               Tempo.to_interval(~o"L12M25DN")
    end

    test "nests, with a window" do
      assert texts(Tempo.to_interval(~o"2026Y6MLL3K4IN/P5DN")) == ["2026Y6M24D/28D"]
      assert texts(Tempo.to_interval(~o"2026YL(easter)eN")) == ["2026Y4M5D/2026Y4M5D"]
    end
  end

  describe "a repeat rule" do
    test "selects within each repeating interval, counting the occurrences selected" do
      assert texts(Tempo.to_interval(~o"R3/2026-01-01/P1Y/FL12M25DN")) ==
               ["2026Y12M25D/2026Y12M25D", "2027Y12M25D/2027Y12M25D", "2028Y12M25D/2028Y12M25D"]

      assert texts(Tempo.to_interval(~o"R3/2026-01-01/P1M/FL5K-1IN")) ==
               ["2026Y1M30D/2026Y1M30D", "2026Y2M27D/2026Y2M27D", "2026Y3M27D/2026Y3M27D"]

      assert texts(Tempo.to_interval(~o"R/2026-01-01/P1Y/FL12M25DN", within: ~o"2026/2027")) ==
               ["2026Y12M25D/2026Y12M25D", "2027Y12M25D/2027Y12M25D"]
    end

    test "inherits the start's finer units" do
      assert texts(Tempo.to_interval(~o"R2/2026-01-01T10:00/P1Y/FL12M25DN")) ==
               ["2026Y12M25DT10H0M/T10H1M", "2027Y12M25DT10H0M/T10H1M"]
    end

    test "over a domain selects in each member, filtered" do
      assert texts(Tempo.to_interval(~o"R/{2020Y..2024Y}/P1Y/FL12M25DN"))
             |> length() == 5

      assert texts(Tempo.to_interval(~o"R/{2020Y..2024Y}e/P1Y/FL12M25DN")) == [
               "2020Y12M25D/2020Y12M25D",
               "2022Y12M25D/2022Y12M25D",
               "2024Y12M25D/2024Y12M25D"
             ]

      assert texts(Tempo.to_interval(~o"R/{2020Y..2024Y}l/P1Y/FL12M25DN")) == [
               "2020Y12M25D/2020Y12M25D",
               "2024Y12M25D/2024Y12M25D"
             ]
    end
  end

  describe "an exclusion" do
    test "removes a member from a set" do
      assert texts(Tempo.to_interval(~o"{2020Y..2024Y,^2022Y}")) == [
               "2020Y/2020Y",
               "2021Y/2021Y",
               "2023Y/2023Y",
               "2024Y/2024Y"
             ]
    end
  end

  describe "workdays" do
    test "step over the weekend and the days off" do
      holidays = [except: ~o"{2026-07-03}"]
      assert Tempo.next_workday(~o"2026-07-02", :US, holidays) == {:ok, ~o"2026-07-06"}
      assert Tempo.add_workdays(~o"2026-07-01", 2, :US, holidays) == {:ok, ~o"2026-07-06"}
      assert Tempo.workday?(~o"2026-07-03", :US, holidays) == false
      assert Tempo.count_workdays(~o"2026-07", :US, holidays) == {:ok, 22}
    end

    test "take a territory's weekend from CLDR" do
      assert Tempo.weekend?(~o"2026-06-12", :SA)
      refute Tempo.weekend?(~o"2026-06-14", :SA)

      assert days(Tempo.select(~o"2026-06-15/2026-06-21", Tempo.workdays(:SA))) == [
               15,
               16,
               17,
               18,
               21
             ]
    end
  end

  describe "numbered weeks" do
    test "a week of a year is selected from the year that numbers it" do
      assert Tempo.select(~o"2026", ~o"1W") == {:ok, ~o"{2026Y1W}"}
      assert Tempo.select(~o"2026", ~o"53W") == {:ok, ~o"{2026Y53W}"}
      assert Tempo.select(~o"2026", ~o"-1W") == {:ok, ~o"{2026Y53W}"}
      assert Tempo.select(~o"2026/2027", ~o"1W") == {:ok, ~o"{2026Y1W,2027Y1W}"}
    end

    test "a year's weeks are its own, not those of the years beside it" do
      assert Tempo.select(~o"2027", ~o"53W") == {:ok, ~o"{}"}
      assert Tempo.select(~o"2027", ~o"{50..-1}W") == {:ok, ~o"{2027Y50W,2027Y51W,2027Y52W}"}
      assert Tempo.select(~o"2025", ~o"-1W") == {:ok, ~o"{2025Y52W}"}
      assert Tempo.select(~o"2025", ~o"1W") == {:ok, ~o"{2025Y1W}"}

      {:ok, weeks} = Tempo.select(~o"2027", ~o"{1..-1}W")
      assert IntervalSet.count(weeks) == 52
      assert IntervalSet.first(weeks) == ~o"2027Y1W"
    end

    test "a rule of a week some years lack falls in the years that have it" do
      {:ok, fifty_third} = Tempo.every(~o"P1Y", from: ~o"2026", select: [week: 53])
      {:ok, members} = Tempo.members(fifty_third, within: ~o"2026/2032")
      assert Enum.map(members, &inspect/1) == [~s(~o"2026Y53W"), ~s(~o"2032Y53W")]
    end

    test "a week that runs out of a period which is not its whole year is not selected" do
      assert Tempo.select(~o"2026-06/2026-12", ~o"53W") == {:ok, ~o"{}"}
      assert Tempo.select(~o"2026-06/2026-12", ~o"30W") == {:ok, ~o"{2026Y30W}"}
    end

    test "the weeks asked of a month are the weeks the calendar numbers in it" do
      assert Tempo.select(~o"2026-06", ~o"1W") == {:ok, ~o"{2026Y6M1W}"}
      assert Tempo.select(~o"2026-06", ~o"-1W") == {:ok, ~o"{2026Y6M4W}"}
      assert Tempo.select(~o"2026-06", ~o"5W") == {:ok, ~o"{}"}

      {:ok, first_of_july} = Tempo.select(~o"2026-07", ~o"1W")

      assert Enum.map(IntervalSet.first(first_of_july), &Tempo.day/1) == [
               29,
               30,
               1,
               2,
               3,
               4,
               5
             ]
    end
  end

  describe "windows and domains of a rule" do
    defp starts(text, options) do
      {:ok, set} = Tempo.to_interval(Tempo.from_iso8601!(text), options)
      IntervalSet.map(set, &Tempo.to_iso8601!(Interval.from(&1)))
    end

    test "a nested selection is made where the parts before it say" do
      assert starts("R/../P1Y/FL11MLL1K1IN/P9DN2K1IN", within: ~o"2026") == ["2026Y11M3D"]
      assert Tempo.select(~o"2026", ~o"L11MLL1K1IN/P9DN2K1IN") == {:ok, ~o"{2026Y11M3D}"}
    end

    test "a window of a negative length runs back from its date" do
      assert starts("R/../P1Y/FLLL(easter)eN/-P7DN5K-1IN", within: ~o"2026") == ["2026Y4M3D"]
      assert Tempo.to_interval(~o"2026YLL(easter)eN/-P7DN") == {:ok, ~o"{2026Y3M29D/4M4D}"}
    end

    test "a window carries what it selects out of its period, into the window asked for" do
      observed = "R/../P1Y/FLLL1M1D6KN/-P7DN5K1IN"
      assert starts(observed, within: ~o"2021") == ["2021Y12M31D"]
      assert [] = starts(observed, within: ~o"2022")
    end

    test "a traditional month is selected as its year numbers it" do
      assert Tempo.select(~o"4662[u-ca=chinese]", ~o"8m15D") ==
               {:ok, ~o"{4662Y8m15D}[u-ca=chinese]"}

      assert Enum.count(Enum.take(~o"R/4662Y1M1D/P1Y/FL8m15DN[u-ca=chinese]", 2)) == 2
    end

    test "a domain of exclusions alone takes its periods from the window" do
      assert starts("R/^2022Y/P1Y/FL12M25DN", within: ~o"2020/2023") ==
               ["2020Y12M25D", "2021Y12M25D", "2023Y12M25D"]
    end

    test "a cadence of several units steps through a domain from its start" do
      assert starts("R/{1848Y..}/P4Y/FL11MLL1K1IN/P9DN2K1IN", within: ~o"2019/2028") ==
               ["2020Y11M3D", "2024Y11M5D", "2028Y11M7D"]

      assert starts("R/{2020Y..2026Y}/P2Y/FL1M1DN", []) ==
               ["2020Y1M1D", "2022Y1M1D", "2024Y1M1D", "2026Y1M1D"]

      assert starts("R/{2000Y..}e/P1Y/FL11MLL1K1IN/P7DN2K-1IN", within: ~o"2025/2030") ==
               ["2026Y11M3D", "2028Y11M7D", "2030Y11M5D"]
    end

    test "a solar term is found in a Gregorian rule, and a rule of another calendar in a Gregorian window" do
      assert starts("R/../P1Y/FL(qingming)eN", within: ~o"2026") == ["2026Y4M5D"]

      {:ok, new_year} =
        Tempo.to_interval(~o"R/../P1Y/FL1M1DN[u-ca=islamic-umalqura]", within: ~o"2026")

      assert IntervalSet.map(new_year, &Tempo.to_calendar!(&1, Calendrical.Gregorian)) == [
               ~o"2026-06-16/2026-06-16[u-ca=gregorian]"
             ]
    end

    test "a recurrence over a domain has no RRULE" do
      assert {:error, %Tempo.ConversionError{reason: {:no_rrule, :domain}}} =
               RRule.to_string(~o"R/{2025Y..2027Y}/P1Y/FL12M25DN")
    end

    # The day a week begins on is of the whole expression, written
    # `[u-fw=sun]` (`week_start_test.exs`); a rule has no part for it.
    test "a selection has no week start of its own" do
      assert {:error, %Tempo.ParseError{}} = Tempo.from_iso8601("R/2026-01-01/P1W/FL2K7qN")
    end

    test "an event no resolver knows is no value" do
      assert {:error, %Tempo.InvalidDateError{unit: :event, reason: {:unknown_event, "nonsense"}}} =
               Tempo.from_iso8601("R/../P1Y/FL(nonsense)eN")

      assert {:ok, _} = Tempo.from_iso8601("R/../P1Y/FL(easter)eN")
    end
  end

  describe "a quarter, a half and a season as the selector" do
    test "is found in its year, once" do
      assert Tempo.select(~o"2026", ~o"2q") == {:ok, ~o"{2026Y2q}"}
      assert Tempo.select(~o"2026", ~o"2h") == {:ok, ~o"{2026Y2h}"}
      assert Tempo.select(~o"2026", ~o"25M") == {:ok, ~o"{2026-25}"}
      assert Tempo.select(~o"2026", ~o"2q/3q") == {:ok, ~o"{2026Y2q/2026Y3q}"}
      assert Tempo.select(~o"2026", ~o"{1..2}G3MU") == {:ok, ~o"{2026Y1G3MU,2026Y2G3MU}"}
    end

    test "with a finer part is that part of it" do
      assert Tempo.select(~o"2026", ~o"2q15D") == {:ok, ~o"{2026Y2q15D}"}
      assert Tempo.select(~o"2026", ~o"2q1M") == {:ok, ~o"{2026Y2q1M}"}
      assert Tempo.select(~o"2026", ~o"2h15D") == {:ok, ~o"{2026Y2h15D}"}
    end

    test "is found year after year in a base with no end" do
      for {asked, first} <- [
            {~o"2q", ~o"2027Y2q"},
            {~o"1h", ~o"2027Y1h"},
            {~o"25M", ~o"2027-25"},
            {~o"2q15D", ~o"2027Y2q15D"}
          ] do
        {:ok, found} = Tempo.select(~o"2026-06-15/..", asked)
        assert Enum.at(found, 0) == first
      end
    end

    test "is an error where a season has no dates" do
      for base <- [~o"5786[u-ca=hebrew]", ~o"5786-06/..[u-ca=hebrew]"] do
        assert {:error, %ConversionError{reason: :season}} = first_of(base, ~o"25M")
      end
    end

    test "is an error for a group that does not say what it is counted in" do
      for asked <- [~o"1G10DU", ~o"T3GT8HU", ~o"2G2WU", ~o"1G10DUT10H"],
          base <- [~o"2026", ~o"2026-06-15/.."] do
        assert {:error, %ConversionError{reason: :group_of_what} = error} = first_of(base, asked)
        assert Exception.message(error) =~ "does not say what it is counted in"
      end
    end
  end

  describe "a base with no end and no year" do
    test "needs a year, as a base with an end does" do
      for base <- [~o"6M/..", ~o"T10H/..", ~o"1K/.."] do
        assert {:error, %ConversionError{reason: :needs_a_year}} = Tempo.select(base, ~o"15D")

        assert {:error, %ConversionError{reason: :needs_a_year}} =
                 Tempo.select(base, Tempo.workdays!(:US))
      end
    end
  end

  describe "an ISO 8601-2 selection as the selector" do
    defp selected(base, selector) do
      base
      |> Tempo.select(selector)
      |> ok()
      |> IntervalSet.members()
    end

    test "a computed event selects its day in each year" do
      assert selected(~o"2027", ~o"L(easter)eN") == [~o"2027-03-28"]

      assert selected(~o"2026/2028", ~o"L(easter)eN") ==
               [~o"2026-04-05", ~o"2027-03-28", ~o"2028-04-16"]
    end

    test "a §12.10 window selects within it, or nothing" do
      # The Friday that falls 7 to 13 April, and the Thursday that falls
      # 17 to 21 December, of which 2027 has none.
      assert selected(~o"2027", ~o"LLL4M7DN/P7DN5K1IN") == [~o"2027-04-09"]
      assert [] = selected(~o"2027", ~o"LLL12M17DN/P5DN4K1IN")

      # The five days from the fourth Wednesday.
      assert selected(~o"2026", ~o"LL3K4IN/P5DN") == [~o"2026-01-28/P5D"]
    end

    test "a selection counts in the period it is given" do
      assert selected(~o"2027-04", ~o"L1K1IN") == [~o"2027-04-05"]
      assert selected(~o"2027-04/2027-06", ~o"L1K1IN") == [~o"2027-04-05"]
      assert selected(~o"2027-04-09", ~o"LT22HN") == [~o"2027-04-09T22"]
    end

    test "units before a selection name each value it selects in" do
      assert selected(~o"2027", ~o"4ML1K1IN") == [~o"2027-04-05"]
      assert selected(~o"2026/2027", ~o"4ML1K1IN") == [~o"2026-04-06", ~o"2027-04-05"]

      # A position inside the selection counts among all it selects.
      assert selected(~o"2026/2027", ~o"L4M1K1IN") == [~o"2026-04-06"]
    end

    test "a selector with a year is not a selector" do
      assert {:error, %ArgumentError{}} = Tempo.select(~o"2027", ~o"2027YL12M25DN")
    end

    test "a list mixes selections with values" do
      assert selected(~o"2027", [~o"L(easter)eN", ~o"L12M25DN"]) ==
               [~o"2027-03-28", ~o"2027-12-25"]
    end

    test "a base with no end selects lazily" do
      {:ok, easters} = Tempo.select(~o"2026/..", ~o"L(easter)eN")
      assert Enum.take(easters, 2) == [~o"2026-04-05", ~o"2027-03-28"]
    end
  end

  describe "a value with no year in a window of several periods" do
    test "is placed on each of them" do
      assert texts(Tempo.to_interval(~o"4M", within: ~o"2026/2027")) ==
               ["2026Y4M/2026Y4M", "2027Y4M/2027Y4M"]

      assert texts(Tempo.to_interval(~o"12M25D", within: ~o"{2026,2028}")) ==
               ["2026Y12M25D/2026Y12M25D", "2028Y12M25D/2028Y12M25D"]

      assert texts(Tempo.to_interval(~o"4ML1K1IN", within: ~o"2026/2027")) ==
               ["2026Y4M6D/2026Y4M6D", "2027Y4M5D/2027Y4M5D"]

      assert texts(Tempo.to_interval(~o"T09", within: ~o"2026-06-15/2026-06-16")) ==
               ["2026Y6M15DT9H/T10H", "2026Y6M16DT9H/T10H"]
    end

    test "and on a cycle where the window has no year" do
      assert Tempo.to_interval(~o"15D", within: ~o"6M") == {:ok, ~o"6M15D/6M15D"}
    end
  end

  describe "a span of part of a day" do
    test "is itself where its day is the one asked for, and never the whole day" do
      nine_to_five = ~o"2026-06-15T09/2026-06-15T17"

      for asked <- [~o"15D", ~o"1K", ~o"6M", ~o"6M15D", [15]] do
        assert Tempo.select(nine_to_five, asked) ==
                 {:ok, ~o"{2026-06-15T09/2026-06-15T17}"}
      end

      assert Tempo.select(nine_to_five, ~o"2K") == {:ok, ~o"{}"}
    end
  end

  describe "a span of one day" do
    test "selects its day as a value, as a longer span selects each of its days" do
      workdays = Tempo.workdays!(:AU)

      assert Tempo.select(~o"2023-04-24/2023-04-24", workdays) == {:ok, ~o"{2023-04-24}"}
      assert Tempo.select(~o"2023-04-22/2023-04-22", workdays) == {:ok, ~o"{}"}

      assert Tempo.select(~o"2023-04-24/2023-04-25", workdays) ==
               {:ok, ~o"{2023-04-24,2023-04-25}"}
    end
  end

  # A span of days of the week runs within a week, or from the end of one
  # into the next, so it is placed in each week of the period; a month holds
  # each day of the week several times. Its ends are written as week dates.
  describe "a span of days of the week" do
    test "selects the span in each week it begins in" do
      assert texts(Tempo.select(~o"2026-02", ~o"2K/4K")) ==
               ["2026Y6W2K/6W4K", "2026Y7W2K/7W4K", "2026Y8W2K/8W4K", "2026Y9W2K/9W4K"]

      assert Tempo.select(~o"2026-W06", ~o"2K/4K") == {:ok, ~o"{2026Y6W2K/6W4K}"}
    end

    test "runs on into the next week when it runs through the week's end" do
      assert texts(Tempo.select(~o"2026-02", ~o"7K/1K")) ==
               ["2026Y5W7K/6W1K", "2026Y6W7K/7W1K", "2026Y7W7K/8W1K", "2026Y8W7K/9W1K"]
    end

    test "selects the days a list of the same days selects" do
      {:ok, spans} = Tempo.select(~o"2026-02", ~o"7K/1K")
      {:ok, days} = Tempo.select(~o"2026-02-01/2026-02-23", ~o"{1,7}K")

      assert Tempo.equal?(spans, days)
    end

    test "is placed in the weeks of the period's calendar" do
      assert Tempo.select(~o"2026-02-15/2026-02-22[u-fw=sun]", ~o"7K/1K") ==
               {:ok, ~o"{2026Y7W1K/7W2K,2026Y8W1K/8W2K}[u-fw=sun]"}
    end
  end
end
