defmodule Tempo.RRuleTest do
  use ExUnit.Case, async: true

  import Tempo.Sigils

  alias Tempo.{Cron, Interval, IntervalSet, RRule}

  # RFC 5545 rules lowered to Tempo recurrences
  # (`plans/architecture-redesign.md`, section 18): the examples of RFC 5545
  # §3.8.5.3 with the occurrences the RFC lists, and cron expressions.

  defp dates(text, from, options \\ []) do
    {:ok, rule} = RRule.parse(text, from: from)
    {:ok, set} = Tempo.to_interval(rule, options)

    IntervalSet.map(set, fn occurrence ->
      {Tempo.year(occurrence), Tempo.month(occurrence), Tempo.day(occurrence)}
    end)
  end

  describe "RFC 5545 §3.8.5.3" do
    test "daily for ten occurrences" do
      assert dates("FREQ=DAILY;COUNT=10", ~o"1997-09-02T09:00:00") ==
               for(d <- 2..11, do: {1997, 9, d})
    end

    test "weekly for ten occurrences takes the weekday of the start" do
      assert dates("FREQ=WEEKLY;COUNT=10", ~o"1997-09-02T09:00:00") ==
               [
                 {1997, 9, 2},
                 {1997, 9, 9},
                 {1997, 9, 16},
                 {1997, 9, 23},
                 {1997, 9, 30},
                 {1997, 10, 7},
                 {1997, 10, 14},
                 {1997, 10, 21},
                 {1997, 10, 28},
                 {1997, 11, 4}
               ]
    end

    test "every other week on Tuesday and Thursday" do
      assert dates("FREQ=WEEKLY;INTERVAL=2;COUNT=8;BYDAY=TU,TH", ~o"1997-09-02T09:00:00") ==
               [
                 {1997, 9, 2},
                 {1997, 9, 4},
                 {1997, 9, 16},
                 {1997, 9, 18},
                 {1997, 9, 30},
                 {1997, 10, 2},
                 {1997, 10, 14},
                 {1997, 10, 16}
               ]
    end

    test "monthly on the first Friday" do
      assert dates("FREQ=MONTHLY;COUNT=10;BYDAY=1FR", ~o"1997-09-05T09:00:00") ==
               [
                 {1997, 9, 5},
                 {1997, 10, 3},
                 {1997, 11, 7},
                 {1997, 12, 5},
                 {1998, 1, 2},
                 {1998, 2, 6},
                 {1998, 3, 6},
                 {1998, 4, 3},
                 {1998, 5, 1},
                 {1998, 6, 5}
               ]
    end

    test "monthly on the second-to-last Monday" do
      assert dates("FREQ=MONTHLY;COUNT=6;BYDAY=-2MO", ~o"1997-09-22T09:00:00") ==
               [
                 {1997, 9, 22},
                 {1997, 10, 20},
                 {1997, 11, 17},
                 {1997, 12, 22},
                 {1998, 1, 19},
                 {1998, 2, 16}
               ]
    end

    test "monthly on the third-to-last day" do
      assert dates("FREQ=MONTHLY;BYMONTHDAY=-3;COUNT=4", ~o"1997-09-28T09:00:00") ==
               [{1997, 9, 28}, {1997, 10, 29}, {1997, 11, 28}, {1997, 12, 29}]
    end

    test "monthly on the second and fifteenth" do
      assert dates("FREQ=MONTHLY;COUNT=6;BYMONTHDAY=2,15", ~o"1997-09-02T09:00:00") ==
               [
                 {1997, 9, 2},
                 {1997, 9, 15},
                 {1997, 10, 2},
                 {1997, 10, 15},
                 {1997, 11, 2},
                 {1997, 11, 15}
               ]
    end

    test "yearly in June and July" do
      assert dates("FREQ=YEARLY;COUNT=6;BYMONTH=6,7", ~o"1997-06-10T09:00:00") ==
               [
                 {1997, 6, 10},
                 {1997, 7, 10},
                 {1998, 6, 10},
                 {1998, 7, 10},
                 {1999, 6, 10},
                 {1999, 7, 10}
               ]
    end

    test "every third year on the first, hundredth and two hundredth day" do
      assert dates("FREQ=YEARLY;INTERVAL=3;COUNT=6;BYYEARDAY=1,100,200", ~o"1997-01-01T09:00:00") ==
               [
                 {1997, 1, 1},
                 {1997, 4, 10},
                 {1997, 7, 19},
                 {2000, 1, 1},
                 {2000, 4, 9},
                 {2000, 7, 18}
               ]
    end

    test "Monday of week twenty" do
      assert dates("FREQ=YEARLY;BYWEEKNO=20;BYDAY=MO;COUNT=3", ~o"1997-05-12T09:00:00") ==
               [{1997, 5, 12}, {1998, 5, 11}, {1999, 5, 17}]
    end

    test "the last weekday of the month" do
      assert dates(
               "FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=3",
               ~o"1997-09-29T09:00:00"
             ) ==
               [{1997, 9, 30}, {1997, 10, 31}, {1997, 11, 28}]
    end

    test "a monthly rule from the thirty-first passes over the shorter months" do
      assert dates("FREQ=MONTHLY;COUNT=4", ~o"2026-01-31") == [
               {2026, 1, 31},
               {2026, 3, 31},
               {2026, 5, 31},
               {2026, 7, 31}
             ]
    end

    test "until bounds the occurrences, and a window an endless rule" do
      assert dates("FREQ=DAILY;UNTIL=19970905", ~o"1997-09-02") == [
               {1997, 9, 2},
               {1997, 9, 3},
               {1997, 9, 4},
               {1997, 9, 5}
             ]

      assert dates("FREQ=YEARLY", ~o"2026-03-10", within: ~o"2026/2028") == [
               {2026, 3, 10},
               {2027, 3, 10},
               {2028, 3, 10}
             ]
    end

    test "a weekday beside a day of the month keeps the days that are that weekday" do
      friday_13th =
        RRule.parse!("FREQ=MONTHLY;BYDAY=FR;BYMONTHDAY=13;COUNT=5", from: ~o"1998-02-13")

      assert Enum.map(friday_13th, &Tempo.to_iso8601!(Interval.from(&1))) == [
               "1998Y2M13D",
               "1998Y3M13D",
               "1998Y11M13D",
               "1999Y8M13D",
               "2000Y10M13D"
             ]

      election_day =
        RRule.parse!(
          "FREQ=YEARLY;INTERVAL=4;BYMONTH=11;BYDAY=TU;BYMONTHDAY=2,3,4,5,6,7,8;COUNT=3",
          from: ~o"1996-11-05"
        )

      assert Enum.map(election_day, &Tempo.to_iso8601!(Interval.from(&1))) == [
               "1996Y11M5D",
               "2000Y11M7D",
               "2004Y11M2D"
             ]

      assert Tempo.select(~o"2026", ~o"13D5K") ==
               {:ok, ~o"{2026Y2M13D,2026Y3M13D,2026Y11M13D}"}

      assert [] = Enum.to_list(~o"2026Y3M14D5K")
    end

    test "an occurrence keeps the start's time of day and the event's length" do
      {:ok, rule} =
        RRule.parse("FREQ=MONTHLY;BYDAY=1WE;COUNT=2",
          from: ~o"2026-06-01T18:00",
          duration: ~o"PT2H"
        )

      {:ok, set} = Tempo.to_interval(rule)

      assert IntervalSet.map(set, &Tempo.to_iso8601!/1) == [
               "2026Y6M3DT18H0M/T20H0M",
               "2026Y7M1DT18H0M/T20H0M"
             ]
    end
  end

  describe "text that is no rule" do
    test "is refused by the part that is not" do
      assert {:error, %ArgumentError{message: message}} = RRule.parse("FREQ=DAILY;COUNT")
      assert message =~ "is not a KEY=VALUE rule part"

      assert {:error, %ArgumentError{}} = RRule.parse("FREQ=DAILY;UNTIL=tomorrow")
      assert {:error, %ArgumentError{}} = RRule.parse("FREQ=WEEKLY;WKST=XX")
      assert {:error, %ArgumentError{}} = RRule.parse("FREQ=DAILY;INTERVAL=0")
      assert {:error, %ArgumentError{}} = RRule.parse("FREQ=DAILY;COUNT=-2")

      assert {:error, %Tempo.InvalidDateError{unit: :month}} =
               RRule.parse("FREQ=YEARLY;BYMONTH=13")
    end

    test "is read after an RRULE: name, and raised by parse!/2" do
      assert RRule.parse("RRULE:FREQ=DAILY;COUNT=2", from: ~o"2026-06-01") ==
               {:ok, ~o"R2/2026-06-01/P1D"}

      assert_raise ArgumentError, fn -> RRule.parse!("FREQ=DAILY;COUNT") end
    end
  end

  describe "text" do
    test "a rule reads to the recurrence its ISO 8601-2 text reads to, and writes back" do
      {:ok, rule} = RRule.parse("FREQ=MONTHLY;BYDAY=2MO", from: ~o"2025-01-01")
      assert Tempo.from_iso8601("R/2025Y1M1D/P1M/FL1K2IN") == {:ok, rule}
      assert RRule.to_string(rule) == {:ok, "FREQ=MONTHLY;BYDAY=2MO"}

      assert RRule.to_string(~o"R/2026-06-01/P1M/FL{1,3,5}KT17H0MN") ==
               {:ok, "FREQ=MONTHLY;BYHOUR=17;BYMINUTE=0;BYDAY=MO,WE,FR"}

      assert RRule.to_string(RRule.parse!("FREQ=MONTHLY;BYDAY=1MO,3MO", from: ~o"2026-01-01")) ==
               {:ok, "FREQ=MONTHLY;BYDAY=1MO,3MO"}
    end

    test "a rule with an occurrence length writes text that reads back, and the rule without it" do
      start = ~o"2025-06-01T14:00[Europe/London]"

      for text <- ["FREQ=WEEKLY", "FREQ=DAILY;COUNT=3", "FREQ=MONTHLY;BYDAY=2MO;COUNT=3"] do
        {:ok, rule} = RRule.parse(text, from: start, duration: ~o"PT1H")
        {:ok, bare} = RRule.parse(text, from: start)

        assert Tempo.from_iso8601(Tempo.to_iso8601!(rule)) == {:ok, rule}, text
        assert RRule.to_string(rule) == RRule.to_string(bare), text
      end

      {:ok, weekly} = RRule.parse("FREQ=WEEKLY", from: start, duration: ~o"PT1H")
      assert Tempo.to_iso8601!(weekly) == "R/2025Y6M1DT14H0M/P1W/FLL7KN/PT1HN[Europe/London]"

      assert Enum.take(weekly, 2) == [
               ~o"2025-06-01T14:00/2025-06-01T15:00[Europe/London]",
               ~o"2025-06-08T14:00/2025-06-08T15:00[Europe/London]"
             ]
    end

    test "a part coarser than the cadence keeps the periods it names" do
      january = RRule.parse!("FREQ=DAILY;BYMONTH=1;COUNT=3", from: ~o"2026-12-30")

      assert Enum.map(january, &Interval.from/1) == [
               ~o"2027-01-01",
               ~o"2027-01-02",
               ~o"2027-01-03"
             ]

      nine = RRule.parse!("FREQ=SECONDLY;BYHOUR=9;COUNT=2", from: ~o"2026-01-01T00:00:00")

      assert Enum.map(nine, &Interval.from/1) == [
               ~o"2026-01-01T09:00:00",
               ~o"2026-01-01T09:00:01"
             ]
    end

    test "a rule far between its occurrences is stepped to each" do
      leap_mondays =
        RRule.parse!("FREQ=DAILY;BYMONTH=2;BYMONTHDAY=29;BYDAY=MO", from: ~o"2026-01-01")

      assert Enum.map(Enum.take(leap_mondays, 2), &Interval.from/1) == [
               ~o"2044-02-29",
               ~o"2072-02-29"
             ]
    end

    # Every seventh month, or seventh year, selects in other months each
    # 400 years than the last, 4,800 months and 400 years being no multiple
    # of seven: the first Friday the 29th of February it selects is more than
    # a cycle of years away, and the rule is walked until its periods come
    # round (decision 83). The dates are `Tempo.RRuleMeasure`'s.
    test "a rule quiet for more than a cycle of years is walked until its periods come round" do
      for {text, from, expected} <- [
            {"FREQ=MONTHLY;INTERVAL=7;BYMONTH=2;BYMONTHDAY=29;BYDAY=FR", ~o"2025-03-01",
             [~o"2504-02-29", ~o"2532-02-29"]},
            {"FREQ=MONTHLY;INTERVAL=7;BYMONTH=2;BYMONTHDAY=29;BYDAY=FR", ~o"2025-04-01",
             [~o"2724-02-29", ~o"2752-02-29"]},
            {"FREQ=YEARLY;INTERVAL=7;BYMONTH=2;BYMONTHDAY=29;BYDAY=FR", ~o"2028-01-01",
             [~o"2504-02-29", ~o"2532-02-29"]},
            {"FREQ=YEARLY;INTERVAL=7;BYMONTH=2;BYMONTHDAY=29;BYDAY=FR", ~o"2031-01-01",
             [~o"2724-02-29", ~o"2752-02-29"]}
          ] do
        occurrences = Enum.take(RRule.parse!(text, from: from), 2)
        assert {text, from, Enum.map(occurrences, &Interval.from/1)} == {text, from, expected}
      end
    end

    test "a rule that selects nothing comes to an end" do
      for {text, from} <- [
            {"FREQ=YEARLY;BYMONTH=4;BYMONTHDAY=31;COUNT=2", ~o"2026-01-01"},
            {"FREQ=YEARLY;BYMONTH=3;BYYEARDAY=100", ~o"2026-01-01"},
            {"FREQ=DAILY;BYSETPOS=2", ~o"2026-01-01"},
            {"FREQ=HOURLY;INTERVAL=12;BYHOUR=9", ~o"2026-01-01T10"},
            {"FREQ=MONTHLY;INTERVAL=3;BYMONTH=3,9", ~o"2025-01-31"}
          ] do
        assert Enum.empty?(Enum.take(RRule.parse!(text, from: from), 1)), text
      end

      april_31st = RRule.parse!("FREQ=YEARLY;BYMONTH=4;BYMONTHDAY=31", from: ~o"2026-01-01")
      assert Tempo.to_interval(april_31st, within: ~o"2026/2036") == {:ok, ~o"{}"}
    end

    test "parts that name a day hold at once" do
      both = RRule.parse!("FREQ=YEARLY;BYMONTH=3,4;BYYEARDAY=80,100", from: ~o"2026-01-01")
      assert Enum.map(Enum.take(both, 2), &Interval.from/1) == [~o"2026-03-21", ~o"2026-04-10"]

      ides = RRule.parse!("FREQ=YEARLY;BYMONTHDAY=15;BYYEARDAY=74", from: ~o"2026-01-01")
      assert Enum.map(Enum.take(ides, 2), &Interval.from/1) == [~o"2026-03-15", ~o"2027-03-15"]
    end

    test "a count counts from the start and a window keeps what overlaps it" do
      assert Tempo.to_interval(~o"R3/2026-06-01/P1D", within: ~o"2026-06-02/2026-06-02") ==
               {:ok, ~o"{2026-06-02/2026-06-02}"}

      long_ago = RRule.parse!("FREQ=DAILY;COUNT=3", from: ~o"2000-01-01")
      assert Tempo.to_interval(long_ago, within: ~o"2026") == {:ok, ~o"{}"}

      until = RRule.parse!("FREQ=DAILY;UNTIL=20260610", from: ~o"2026-06-01")
      {:ok, late} = Tempo.to_interval(until, within: ~o"2026-06-08/2026-06-20")
      assert IntervalSet.count(late) == 3
    end

    test "an UNTIL is written in UTC where the rule is in a zone or at UTC" do
      # RFC 5545 section 3.3.10: with a DTSTART at UTC or in a zone, UNTIL
      # MUST be a date with UTC time.
      paris_end = DateTime.new!(~D[2026-06-30], ~T[09:00:00], "Europe/Paris")
      {:ok, utc_end} = DateTime.shift_zone(paris_end, "Etc/UTC")
      written = "UNTIL=" <> Calendar.strftime(utc_end, "%Y%m%dT%H%M%SZ")

      local_end = ~o"R/2026-06-01T09:00:00/P1D/2026-06-30T09:00:00[Europe/Paris]"
      assert RRule.to_string(local_end) == {:ok, "FREQ=DAILY;" <> written}

      for {text, from} <- [
            {"FREQ=DAILY;UNTIL=20260630T090000Z", ~o"2026-06-01T09:00:00Z"},
            {"FREQ=DAILY;UNTIL=20260630T070000Z", ~o"2026-06-01T09:00:00[Europe/Paris]"},
            {"FREQ=DAILY;UNTIL=20260630T090000", ~o"2026-06-01T09:00:00"},
            {"FREQ=DAILY;UNTIL=20260630", ~o"2026-06-01"}
          ] do
        rule = RRule.parse!(text, from: from)
        [until] = Regex.run(~r/UNTIL=[0-9TZ]+/, text)

        assert RRule.to_string!(rule) =~ until
        assert RRule.parse!(RRule.to_string!(rule), from: from) == rule
      end
    end

    test "an UNTIL is the end's Gregorian date, however the end is written" do
      for {until, date} <- [
            {~o"2026-01-05", "20260105"},
            {~o"2026-01", "20260131"},
            {~o"2026", "20261231"},
            {~o"2026Y6M-1D", "20260630"},
            {~o"2026Y5O", "20260105"},
            {~o"2026Y16W", "20260419"},
            {~o"2026Y16W3K", "20260415"},
            {~o"2026Y1q", "20260331"},
            {~o"2026Y34M1M15D", "20260415"},
            {~o"2026Y2G3MU50D", "20260520"}
          ] do
        rule = Tempo.every!(~o"P1D", from: ~o"2026-01-01", until: until)
        assert {until, RRule.to_string(rule)} == {until, {:ok, "FREQ=DAILY;UNTIL=" <> date}}
      end

      hebrew = &Tempo.new!([{:calendar, Calendrical.Hebrew} | &1])

      rule =
        Tempo.every!(~o"P1M",
          from: hebrew.(year: 5786, month: 1, day: 1),
          until: hebrew.(year: 5786, month: 6, day: 5)
        )

      assert RRule.to_string(rule) == {:ok, "RSCALE=HEBREW;FREQ=MONTHLY;UNTIL=20260222"}
    end

    test "an UNTIL is of its start's type, and keeps the same occurrences" do
      for {from, until, written} <- [
            {~o"2026-06-01", ~o"2026-06-05T12", "20260605"},
            {~o"2026-06-01T09", ~o"2026-06-05T09", "20260605T090000"},
            {~o"2026-06-01T09:30", ~o"2026-06-05T09", "20260605T090000"},
            {~o"2026-06-01T09", ~o"2026-06-05", "20260605T235959"},
            {~o"2026-06-01T09Z", ~o"2026-06", "20260630T235959Z"},
            {~o"2026-06-01T23:30[America/New_York]", ~o"2026-06", "20260701T035959Z"},
            {~o"2026-06-01[Europe/Paris]", ~o"2026-06", "20260630"}
          ] do
        rule = Tempo.every!(~o"P1D", from: from, until: until)
        text = RRule.to_string!(rule)
        {:ok, own} = Tempo.members(rule)
        {:ok, read} = Tempo.members(RRule.parse!(text, from: from))

        assert {from, text} == {from, "FREQ=DAILY;UNTIL=" <> written}

        # An RRULE carries no length, so it is where they start that is the same.
        assert Enum.map(read, &starts_on/1) == Enum.map(own, &starts_on/1)
      end

      # A time of day in the rule is one of its start.
      at_nine =
        Tempo.every!(~o"P1D", from: ~o"2026-06-01", until: ~o"2026-06-05", select: [hour: 9])

      assert RRule.to_string(at_nine) == {:ok, "FREQ=DAILY;UNTIL=20260605T235959;BYHOUR=9"}
    end

    defp starts_on(%Tempo{form: {:span, from, _to}} = span) do
      %{from | zone: span.zone}
    end

    defp starts_on(value) do
      value
    end

    test "a first repeat of two ends is written as what it steps by" do
      for {recurrence, rule} <- [
            {~o"R/2026-01-01T09/2026-01-01T10/2026-01-05", "FREQ=HOURLY;UNTIL=20260105T235959"},
            {~o"R3/2026-01-01T09/2026-01-01T10", "FREQ=HOURLY;COUNT=3"},
            {~o"R3/2026-01-01T09:15/2026-01-01T10:45", "FREQ=MINUTELY;INTERVAL=90;COUNT=3"},
            {~o"R3/2026-01-01/2026-01-07", "FREQ=DAILY;INTERVAL=7;COUNT=3"},
            {~o"R3/2026-W02/2026-W03", "FREQ=DAILY;INTERVAL=14;COUNT=3"},
            {~o"R3/2026-01-01/2026-01-01/FL{1..5}KN", "FREQ=DAILY;COUNT=3;BYDAY=MO,TU,WE,TH,FR"},
            # Nine to nine is 23 hours where the clock goes forward.
            {~o"R3/2026-03-28T09/2026-03-29T09[Europe/Paris]", "FREQ=HOURLY;INTERVAL=23;COUNT=3"}
          ] do
        assert {recurrence, RRule.to_string(recurrence)} == {recurrence, {:ok, rule}}

        from = %{Interval.from(first_repeat(recurrence)) | zone: recurrence.zone}
        read = RRule.parse!(rule, from: from)

        assert first_instants(read) == first_instants(recurrence)
      end
    end

    defp first_repeat(%Tempo{form: {:every, first, _bound, _rule}}) do
      first
    end

    defp first_instants(recurrence) do
      {:ok, members} = Tempo.members(recurrence)

      members
      |> Enum.take(12)
      |> Enum.map(fn member ->
        {:ok, {first, _last}} = Interval.instants(member)
        first
      end)
    end

    test "a first repeat no FREQ can step is an error, not a crash" do
      for {recurrence, reason} <- [
            # The starts are written to the month and the hour, which a rule
            # of days or minutes does not come back to.
            {~o"R3/2026-01/2026-01", {:no_rrule, :two_ends}},
            {~o"R3/2026-01-01T09/2026-01-01T10:30", {:no_rrule, :two_ends}},
            # Every Monday of each week-long interval, which INTERVAL=7 is not.
            {~o"R3/2026-01-01/2026-01-07/FL1KN", {:no_rrule, :two_ends}},
            {~o"R3/P1D/2026-01-05", {:no_rrule, :counted_back}},
            {~o"R3/2026-01-01/..", :open},
            {~o"R/../2026-01-05", :open},
            {~o"R3/../..", :open}
          ] do
        assert {:error, %Tempo.ConversionError{} = error} = RRule.to_string(recurrence)
        assert {recurrence, error.reason} == {recurrence, reason}
        assert is_binary(Exception.message(error))
      end
    end

    test "a step that is no whole number of its start's unit is an error" do
      for {recurrence, unit} <- [
            {~o"R3/2026-01-01T09/PT90M", :hour},
            {~o"R3/2026-01-01T09:15/PT90S", :minute},
            {~o"R3/2026-01-01/PT12H", :day},
            # A day in a named zone may be 23 or 25 hours.
            {~o"R3/2026-03-28/PT24H[Europe/Paris]", :day},
            {~o"R3/2026-W02/P1D", :week},
            {~o"R3/2026-W02/P1M", :week},
            {~o"R3/2026-01/P1D", :month},
            {~o"R3/2026/P1M", :year}
          ] do
        assert {:error, %Tempo.ConversionError{} = error} = RRule.to_string(recurrence)
        assert {recurrence, error.reason} == {recurrence, {:no_rrule, {:start, unit}}}
        assert Exception.message(error) =~ "a start written to the #{unit}"
      end
    end

    test "a whole number of its start's unit is a rule, in whatever unit it is written" do
      # Each start beside the exact one an RRULE counts from.
      for {recurrence, rule, from} <- [
            {~o"R3/2026-01-01T09/PT60M", "FREQ=MINUTELY;INTERVAL=60;COUNT=3",
             ~o"2026-01-01T09:00"},
            {~o"R3/2026-01-01T09:00/PT90M", "FREQ=MINUTELY;INTERVAL=90;COUNT=3",
             ~o"2026-01-01T09:00:00"},
            {~o"R3/2026-01-01/PT24H", "FREQ=HOURLY;INTERVAL=24;COUNT=3", ~o"2026-01-01T00:00"},
            {~o"R3/2026-W02/P7D", "FREQ=DAILY;INTERVAL=7;COUNT=3", ~o"2026-01-05"},
            {~o"R3/2026-01/P1M", "FREQ=MONTHLY;COUNT=3", ~o"2026-01-01"},
            {~o"R3/2026Y34M/P3M", "FREQ=MONTHLY;INTERVAL=3;COUNT=3", ~o"2026-04-01"},
            {~o"R3/2026/P12M", "FREQ=MONTHLY;INTERVAL=12;COUNT=3", ~o"2026-01-01"}
          ] do
        assert {recurrence, RRule.to_string(recurrence)} == {recurrence, {:ok, rule}}

        assert first_instants(recurrence) == first_instants(RRule.parse!(rule, from: from))
      end
    end

    test "what a selection leaves unnamed is named, not left to the start" do
      every_day = "BYDAY=MO,TU,WE,TH,FR,SA,SU"

      for {recurrence, rule, from} <- [
            {~o"R3/2026-01-05/P1Y/FLT10HN", "FREQ=YEARLY;COUNT=3;BYHOUR=10;#{every_day}",
             ~o"2026-01-05"},
            {~o"R3/2026-01-05/P2M/FLT10HN",
             "FREQ=MONTHLY;INTERVAL=2;COUNT=3;BYHOUR=10;#{every_day}", ~o"2026-01-05"},
            {~o"R3/2026-01-05/P1W/FLT10HN", "FREQ=WEEKLY;COUNT=3;BYHOUR=10;#{every_day}",
             ~o"2026-01-05"},
            {~o"R3/2026-01-05/P1Y/FL6MT10HN",
             "FREQ=YEARLY;COUNT=3;BYMONTH=6;BYHOUR=10;#{every_day}", ~o"2026-01-05"},
            # A start of no day gives a month none, and each is selected.
            {~o"R3/2026/P1Y/FL6MN", "FREQ=YEARLY;COUNT=3;BYMONTH=6;#{every_day}", ~o"2026-01-01"}
          ] do
        assert {recurrence, RRule.to_string(recurrence)} == {recurrence, {:ok, rule}}
        assert first_instants(recurrence) == first_instants(RRule.parse!(rule, from: from))
      end
    end

    test "an hour or a minute a selection leaves unnamed is each of them" do
      hours = "BYHOUR=" <> Enum.join(0..23, ",")
      minutes = "BYMINUTE=" <> Enum.join(0..59, ",")

      for {recurrence, rule, from} <- [
            {~o"R3/2026-01-05T09/P1D/FLT30MN", "FREQ=DAILY;COUNT=3;#{hours};BYMINUTE=30",
             ~o"2026-01-05T09:00"},
            {~o"R3/2026-01-05/PT1H/FLT0SN", "FREQ=HOURLY;COUNT=3;#{minutes};BYSECOND=0",
             ~o"2026-01-05T00:00:00"},
            {~o"R3/2026-01-05/P1D/FLT10H0SN",
             "FREQ=DAILY;COUNT=3;BYHOUR=10;#{minutes};BYSECOND=0", ~o"2026-01-05T00:00:00"}
          ] do
        assert {recurrence, RRule.to_string(recurrence)} == {recurrence, {:ok, rule}}
        assert first_instants(recurrence) == first_instants(RRule.parse!(rule, from: from))
      end
    end

    test "a time a rule leaves unnamed is its start's, whatever the frequency" do
      for {rule, from, first} <- [
            {"FREQ=MONTHLY;BYMONTHDAY=20;BYMINUTE=30", ~o"2026-01-05T09:00",
             ~N[2026-01-20 09:30:00]},
            {"FREQ=YEARLY;BYMINUTE=30", ~o"2026-01-05T09:00", ~N[2026-01-05 09:30:00]},
            {"FREQ=WEEKLY;BYDAY=MO;BYMINUTE=30", ~o"2026-01-05T09", ~N[2026-01-05 09:30:00]},
            {"FREQ=DAILY;BYHOUR=10;BYSECOND=15", ~o"2026-01-05T09:20:00",
             ~N[2026-01-05 10:20:15]},
            # A date has no time to give, and begins at midnight.
            {"FREQ=DAILY;BYMINUTE=30", ~o"2026-01-05", ~N[2026-01-05 00:30:00]}
          ] do
        occurrences = RRule.parse!(rule <> ";COUNT=2", from: from)
        assert {rule, hd(first_instants(occurrences))} == {rule, first}

        [first_day, second_day] = Enum.map(first_instants(occurrences), &NaiveDateTime.to_date/1)
        assert first_day != second_day
      end
    end

    test "what a selection leaves unnamed and no rule can name is an error" do
      for {recurrence, unit} <- [
            {~o"R3/2026-01-05/P1W/FL6MN", :day},
            {~o"R3/2026-W02/P1Y/FL6MN", :day}
          ] do
        assert {:error, %Tempo.ConversionError{} = error} = RRule.to_string(recurrence)
        assert {recurrence, error.reason} == {recurrence, {:no_rrule, {:unnamed, unit}}}
        assert Exception.message(error) =~ "without naming a #{unit}"
      end
    end

    test "a rule read with no start is written as it was read" do
      for rule <- ["FREQ=YEARLY;BYHOUR=10", "FREQ=DAILY;BYMINUTE=30"] do
        assert rule
               |> RRule.parse!()
               |> RRule.to_string() == {:ok, rule}
      end
    end

    test "a start in a wider period than its step is no error where the rule selects" do
      assert RRule.to_string(~o"R/2026-06/P1W/FL1KN") == {:ok, "FREQ=WEEKLY;BYDAY=MO"}
    end

    test "a range of weekdays is each of its days" do
      assert RRule.to_string(~o"R/2026-01-01/P1W/FL{1..5}KN") ==
               {:ok, "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"}

      assert RRule.to_string(~o"R/2026-01-01/P1W/FL{1,3..5}KN") ==
               {:ok, "FREQ=WEEKLY;BYDAY=MO,WE,TH,FR"}
    end

    test "an end no UNTIL can say is an error" do
      ends_at = &Tempo.every!(~o"P1Y", from: ~o"2026-01-01", until: &1)

      assert {:error, %Tempo.ConversionError{reason: {:no_rrule, {:until, _}}} = error} =
               RRule.to_string(ends_at.(~o"Y12000"))

      assert Exception.message(error) =~ "a year of four digits"

      assert {:error, %Tempo.ConversionError{reason: :needs_a_year}} =
               RRule.to_string(ends_at.(~o"6M"))

      assert {:error, %Tempo.ConversionError{}} = RRule.to_string(ends_at.(~o"2026Y1M{5,6}D"))
    end

    test "a part RFC 5545 forbids a frequency is not written" do
      for text <- [
            "R/2026-01-01/P1W/FL15DN",
            "R/2026-01-01/P1D/FL45ON",
            "R/2026-01-01/P1M/FL20WN",
            "R/2026-01-01/P1W/FL3K2IN",
            "R/2026-01-01/P1D/FL2IN"
          ] do
        assert {:error, %Tempo.ConversionError{reason: {:no_rrule, {:part_at, _, _}}}} =
                 RRule.to_string(Tempo.from_iso8601!(text)),
               text
      end

      assert RRule.to_string(~o"R/2026-01-01/P1M/FL3K2IN") == {:ok, "FREQ=MONTHLY;BYDAY=2WE"}

      assert RRule.to_string(~o"R/2026-01-01/P1Y/FL20W1KN") ==
               {:ok, "FREQ=YEARLY;BYWEEKNO=20;BYDAY=MO"}
    end

    test "a rule that names a week takes its start's day of the week" do
      rule = RRule.parse!("FREQ=YEARLY;BYWEEKNO=20", from: ~o"2026-05-11T09:00")

      assert Enum.take(rule, 2) == [
               ~o"2026-W20-1T09:00/2026-W20-1T09:01",
               ~o"2027-W20-1T09:00/2027-W20-1T09:01"
             ]

      assert RRule.to_string(rule) == {:ok, "FREQ=YEARLY;BYWEEKNO=20"}
    end

    test "a recurrence RFC 5545 would read as another has no RRULE" do
      assert {:error, %Tempo.ConversionError{reason: {:no_rrule, :month_end}} = month_end} =
               RRule.to_string(~o"R/2026-01-31/P1M")

      assert Exception.message(month_end) =~ "pass the month over"

      assert {:error, %Tempo.ConversionError{reason: {:no_rrule, :month_end}}} =
               RRule.to_string(~o"R/2024-02-29/P1Y")

      assert RRule.to_string(~o"R/2026-01-15/P1M") == {:ok, "FREQ=MONTHLY"}

      # A recurrence of another calendar names it (RFC 7529's RSCALE).
      assert RRule.to_string(~o"R/5786-01-01/P1Y[u-ca=hebrew]") ==
               {:ok, "RSCALE=HEBREW;FREQ=YEARLY"}

      assert RRule.to_string(~o"R/5786-01-01/P1W[u-ca=hebrew]") == {:ok, "FREQ=WEEKLY"}
    end

    test "what is no rule, or not supported, is an error" do
      for text <- [
            "BYMONTH=6",
            "FREQ=NONSENSE",
            "FREQ=DAILY;BOGUS=1",
            "FREQ=WEEKLY;BYDAY=ZZ",
            "FREQ=DAILY;COUNT=2;UNTIL=20260101",
            "FREQ=YEARLY;RSCALE=KLINGON",
            "FREQ=MONTHLY;BYMONTHDAY=31;SKIP=BACKWARD"
          ] do
        assert {:error, %ArgumentError{}} = RRule.parse(text), text
      end

      assert {:error, %Tempo.ConversionError{reason: {:no_rrule, _}}} =
               RRule.to_string(~o"2026-06-15")

      assert {:error, %Tempo.ConversionError{reason: {:no_rrule, _}}} =
               RRule.to_string(~o"R/2026-01-01/P1Y/FL(easter)eN")

      assert {:error, %Tempo.ConversionError{reason: {:no_rrule, _}}} =
               RRule.to_string(~o"R/2026-01-01/P1Y/FLL2K2IN/P10D4K2IN")
    end
  end

  describe "cron" do
    defp firings(expression, from, window) do
      {:ok, rule} = Cron.parse(expression, from: from)
      {:ok, set} = Tempo.to_interval(rule, within: window)
      IntervalSet.map(set, &Tempo.to_iso8601!/1)
    end

    test "fires at the minutes its fields name" do
      assert firings("*/15 * * * *", ~o"2026-01-05T09:05", ~o"2026-01-05T09") == [
               "2026Y1M5DT9H15M/T9H16M",
               "2026Y1M5DT9H30M/T9H31M",
               "2026Y1M5DT9H45M/T9H46M"
             ]

      assert firings("30 9 * * *", ~o"2026-01-05", ~o"2026-01-05/2026-01-06") == [
               "2026Y1M5DT9H30M/T9H31M",
               "2026Y1M6DT9H30M/T9H31M"
             ]

      assert Enum.count(firings("0 */2 * * *", ~o"2026-01-05", ~o"2026-01-05")) == 12
      assert Enum.count(firings("0 * * * 1", ~o"2026-01-05", ~o"2026-01-05/2026-01-11")) == 24
      assert Enum.count(firings("0 * 5 * *", ~o"2026-01-01", ~o"2026-01")) == 24
      assert Enum.count(firings("* * * * *", ~o"2026-01-05T09:00", ~o"2026-01-05T09")) == 60
    end

    test "names months and weekdays, and reads the aliases" do
      assert firings("0 0 * JAN MON", ~o"2026-01-01", ~o"2026-01")
             |> Enum.count() == 4

      assert firings("@daily", ~o"2026-01-05", ~o"2026-01-05/2026-01-06") == [
               "2026Y1M5DT0H0M/T0H1M",
               "2026Y1M6DT0H0M/T0H1M"
             ]

      assert firings("*/30 * * * * *", ~o"2026-01-05T09:00:00", ~o"2026-01-05T09:00") == [
               "2026Y1M5DT9H0M0S/T9H0M1S",
               "2026Y1M5DT9H0M30S/T9H0M31S"
             ]
    end

    test "a day of the month and a day of the week both restricted fire on either" do
      days =
        firings("0 9 13 * 5", ~o"2026-02-01", ~o"2026-02")
        |> Enum.map(&String.slice(&1, 0, 9))
        |> Enum.sort()

      assert "2026Y2M13" in days
      assert Enum.count(days) == 5
    end

    test "what is no cron expression is an error" do
      for text <- ["@reboot", "* * *", "61 * * * *", "* * * FOO *", "5L * * * *"] do
        assert {:error, %ArgumentError{}} = Cron.parse(text), text
      end
    end
  end

  describe "a numbered weekday beside times of day (RFC 5545 section 3.3.10)" do
    test "is the nth of its weekday, at each of the times" do
      rule = RRule.parse!("FREQ=MONTHLY;BYDAY=2MO;BYHOUR=9,10", from: ~o"2026-01-01T00:00")
      {:ok, set} = Tempo.to_interval(rule, within: ~o"2026-06/2026-07")

      assert IntervalSet.map(set, &Interval.from/1) == [
               ~o"2026-06-08T09:00",
               ~o"2026-06-08T10:00",
               ~o"2026-07-13T09:00",
               ~o"2026-07-13T10:00"
             ]

      assert RRule.to_string(rule) == {:ok, "FREQ=MONTHLY;BYHOUR=9,10;BYDAY=2MO"}
    end

    test "a month with no such weekday is passed over" do
      rule = RRule.parse!("FREQ=MONTHLY;BYDAY=5SU;BYHOUR=9", from: ~o"2026-01-01T00:00")
      {:ok, set} = Tempo.to_interval(rule, within: ~o"2026")

      assert IntervalSet.map(set, &Tempo.month(Interval.from(&1))) == [3, 5, 8, 11]
    end

    test "a position (BYSETPOS) counts among the times too" do
      rule =
        RRule.parse!("FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;BYHOUR=9,10",
          from: ~o"2026-01-01T00:00"
        )

      {:ok, set} = Tempo.to_interval(rule, within: ~o"2026-06")
      assert IntervalSet.map(set, &Interval.from/1) == [~o"2026-06-30T10:00"]
    end
  end

  describe "a rule that steps by less than the unit of its start" do
    # An occurrence is written to the unit its start is, so an hourly rule
    # from a date was once a day.
    test "begins in the first of its periods" do
      for {rule, from, starts} <- [
            {"FREQ=HOURLY;COUNT=3", ~o"2026-01-05",
             [~o"2026-01-05T00", ~o"2026-01-05T01", ~o"2026-01-05T02"]},
            {"FREQ=HOURLY;INTERVAL=2;COUNT=3", ~o"2026-01-05",
             [~o"2026-01-05T00", ~o"2026-01-05T02", ~o"2026-01-05T04"]},
            {"FREQ=MINUTELY;COUNT=2", ~o"2026-01-05",
             [~o"2026-01-05T00:00", ~o"2026-01-05T00:01"]},
            {"FREQ=MINUTELY;INTERVAL=15;COUNT=2", ~o"2026-01-05T09",
             [~o"2026-01-05T09:00", ~o"2026-01-05T09:15"]},
            {"FREQ=HOURLY;COUNT=2", ~o"2026-01-05[Europe/Paris]",
             [~o"2026-01-05T00[Europe/Paris]", ~o"2026-01-05T01[Europe/Paris]"]},
            {"FREQ=DAILY;COUNT=2", ~o"2026-01", [~o"2026-01-01", ~o"2026-01-02"]},
            {"FREQ=DAILY;COUNT=2", ~o"2026-W02", [~o"2026-01-05", ~o"2026-01-06"]},
            {"FREQ=MONTHLY;COUNT=2", ~o"2026", [~o"2026-01", ~o"2026-02"]},
            {"FREQ=WEEKLY;COUNT=2", ~o"2026-01", [~o"2026-01-01", ~o"2026-01-08"]}
          ] do
        occurrences = first_instants(RRule.parse!(rule, from: from))
        assert {rule, from, occurrences} == {rule, from, Enum.map(starts, &first_instant/1)}
      end
    end

    test "that is a whole number of its start's unit keeps its start as written" do
      assert [first, second] =
               members(RRule.parse!("FREQ=DAILY;COUNT=2", from: ~o"2026-01-05"))

      assert Tempo.equal?(first, ~o"2026-01-05")
      assert Tempo.equal?(second, ~o"2026-01-06")
    end
  end

  describe "a rule given a duration" do
    # An hourly rule was once a day, and one of Mondays once a Monday.
    test "starts when it does with none" do
      for frequency <- ["DAILY", "HOURLY", "MINUTELY"],
          part <- ["", ";INTERVAL=2", ";BYDAY=MO", ";BYMONTH=1,3", ";BYMONTHDAY=5,6", ";BYHOUR=9"],
          from <- [~o"2026-01-05", ~o"2026-01-05T09", ~o"2026-01-05T09:15"] do
        rule = "FREQ=#{frequency}#{part};COUNT=4"
        alone = RRule.parse!(rule, from: from)
        lasting = RRule.parse!(rule, from: from, duration: ~o"PT5M")

        assert {rule, from, first_instants(lasting)} == {rule, from, first_instants(alone)}
      end
    end

    test "is that long at each step of an hourly rule" do
      rule = RRule.parse!("FREQ=HOURLY;COUNT=2", from: ~o"2026-01-05T09", duration: ~o"PT30M")

      assert members(rule) == [
               ~o"2026Y1M5DT9H/T9H30M",
               ~o"2026Y1M5DT10H/T10H30M"
             ]
    end
  end

  defp members(recurrence) do
    {:ok, members} = Tempo.members(recurrence)
    Enum.to_list(members)
  end

  defp first_instant(value) do
    {:ok, interval} = Tempo.to_interval(value)
    {:ok, {first, _last}} = Interval.instants(interval)
    first
  end

  describe "a rule whose interval seldom or never comes to what it names" do
    # Each took seconds to minutes; the timeout is far past what they take.
    @describetag timeout: 20_000

    test "an interval that never comes to the reading it names has no occurrences" do
      for rule <- [
            "FREQ=MINUTELY;INTERVAL=2;BYDAY=MO;BYMINUTE=15",
            "FREQ=SECONDLY;INTERVAL=2;BYSECOND=15",
            "FREQ=SECONDLY;INTERVAL=3600;BYDAY=TU;BYMINUTE=15",
            "FREQ=DAILY;INTERVAL=14;BYDAY=TU;BYMINUTE=15",
            "FREQ=MONTHLY;INTERVAL=2;BYMONTH=6;BYSECOND=0"
          ],
          from <- [~o"2026-01-05T00:00:00", ~o"2026-01-05T00:00:00[Europe/Paris]"] do
        assert {^rule, []} = {rule, rule |> RRule.parse!(from: from) |> Enum.take(1)}
      end
    end

    test "a date no year has ends a search, whatever the interval" do
      for rule <- [
            "FREQ=MONTHLY;INTERVAL=13;BYMONTH=2;BYMONTHDAY=30",
            "FREQ=WEEKLY;INTERVAL=5;BYMONTH=6;BYMONTHDAY=31",
            "FREQ=MINUTELY;INTERVAL=1441;BYMONTH=6;BYMONTHDAY=31"
          ] do
        assert {^rule, []} =
                 {rule, rule |> RRule.parse!(from: ~o"2026-01-05T00:00") |> Enum.take(1)}
      end
    end

    test "an interval that comes to a rare date is followed to it" do
      rule = "FREQ=MONTHLY;INTERVAL=13;BYMONTH=2;BYMONTHDAY=29;BYDAY=MO"
      assert [first] = rule |> RRule.parse!(from: ~o"2026-01-05") |> Enum.take(1)
      assert Tempo.equal?(first, ~o"2196-02-29")
    end
  end
end
