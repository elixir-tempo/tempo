defmodule Tempo.DateRuleTest do
  use ExUnit.Case, async: true

  import Tempo.Sigils

  alias Tempo.{DateRule, Interval, IntervalSet, ParseError, RecurrenceSet}

  doctest DateRule

  @fixture Path.expand("../fixtures/date_holidays_parser_tokens.json", __DIR__)
  @external_resource @fixture
  @fixture_rules @fixture
                 |> File.read!()
                 |> :json.decode()
                 |> Map.fetch!("rules")
                 |> Map.keys()

  @dates_fixture Path.expand("../fixtures/date_holidays_parser_dates.json", __DIR__)
  @external_resource @dates_fixture
  @parser_dates @dates_fixture
                |> File.read!()
                |> :json.decode()
                |> Map.fetch!("cases")

  # The rules of date-holidays-parser's fixture not read yet, each a part of
  # the grammar still to be built (plans/date-rule.md): a rule that is not a
  # date, an `if is holiday` move by more than one, and `if equal`. None is a
  # rule of the date-holidays dataset.
  @not_read_yet [
    "#1111",
    "03-01 and if Saturday, Sunday then next Monday if is holiday then 2nd next Tuesday since 2022",
    "2nd sunday after 05-01 if equal easter 49 then 3rd sunday after 05-01"
  ]

  defp written(rule) do
    {:ok, expression} = DateRule.parse(rule)
    Tempo.to_iso8601!(expression)
  end

  test "every rule of the parser's fixture is read, but those not read yet" do
    not_read =
      for rule <- @fixture_rules, match?({:error, _}, DateRule.parse(rule)) do
        rule
      end

    assert Enum.sort(not_read) == Enum.sort(@not_read_yet)
  end

  test "every rule of the parser's own tests falls on the dates they expect" do
    differ =
      for %{"rule" => rule, "year" => year, "dates" => expected} <- @parser_dates,
          found = dates_in(rule, year),
          found != {:ok, Enum.sort(expected)} do
        {rule, year, expected, found}
      end

    assert [] = differ
  end

  describe "a date of the Bangla calendar" do
    test "is a date of the 1987 rules, in which date-holidays writes Bangladesh's days" do
      assert written("bengali-revised 9-2") == "R/../P1Y/FL9M2DN[u-ca=bangla-1987]"
      assert written("bengali-revised 1425-1-1") == "R/{1425Y}/P1Y/FL1M1DN[u-ca=bangla-1987]"
    end

    test "falls on the Gregorian day the holiday is kept on, every year" do
      for {rule, month, day} <- [
            {"bengali-revised 11-9", 2, 21},
            {"bengali-revised 12-12", 3, 26},
            {"bengali-revised 1-1", 4, 14},
            {"bengali-revised 9-2", 12, 16}
          ],
          year <- [2018, 2019, 2020, 2024, 2025] do
        assert dates_in(rule, year) == {:ok, [Date.to_iso8601(Date.new!(year, month, day))]}
      end
    end
  end

  describe "a date" do
    test "fixed, in a month, or a month alone" do
      assert written("12-25") == "R/../P1Y/FL12M25DN"
      assert written("February") == "R/../P1Y/FL2M1DN"
      assert written("2015-10-09") == "R/{2015Y}/P1Y/FL10M9DN"
    end

    test "the nth weekday of a month, the fifth running on into the next" do
      assert written("2nd Monday in June") == "R/../P1Y/FL6M1K2IN"
      assert written("2nd sunday after 05-01") == "R/../P1Y/FL5M7K2IN"
      assert written("5th monday in October") == "R/../P1Y/FLL10M1DN/P35D1K-1IN"
    end

    test "a weekday before or after a date, or after the nth weekday after one" do
      assert written("monday before 06-01") == "R/../P1Y/FLL6M1DN/P-7D1K1IN"
      assert written("Friday after 4th Thursday in November") == "R/../P1Y/FLL11M4K4IN/P7D5K-1IN"

      assert written("Thursday before 2nd Friday after 01-01") ==
               "R/../P1Y/FLL1M5K2IN/P-7D4K1IN"

      assert written("monday after 3rd sunday after 09-01") == "R/../P1Y/FLL9M7K3IN/P7D1K-1IN"
    end

    test "Easter, its feasts, an equinox in a zone and a solar term are events" do
      assert written("easter") == "R/../P1Y/FL(easter)eN"
      assert written("easter -2") == "R/../P1Y/FLL(easter)eN/P-3D5K1IN"
      # Pentecost, seven weeks on, is a Sunday.
      assert written("orthodox 49") == "R/../P1Y/FLL(orthodox-easter)eN/P50D7K-1IN"
      assert written("march equinox in Asia/Tokyo") == "R/../P1Y/FL(march-equinox@Asia/Tokyo)eN"
      assert written("chinese 5-01 solarterm") == "R/../P1Y/FL(qingming)eN"
    end

    test "a date in another calendar is in that calendar" do
      assert written("10 Dhu al-Hijjah") == "R/../P1Y/FL12M10DN[u-ca=islamic-umalqura]"
      assert written("15 Nisan") == "R/../P1Y/FL7m15DN[u-ca=hebrew]"
      assert written("1 Farvardin") == "R/../P1Y/FL1M1DN[u-ca=persian]"
      assert written("julian 12-25") == "R/../P1Y/FL12M25DN[u-ca=julian]"
      assert written("chinese 01-0-01") == "R/../P1Y/FL1m1DN[u-ca=chinese]"
      assert written("korean 01-0-01") == "R/../P1Y/FL1m1DN[u-ca=dangi]"
    end

    test "a count of days or a weekday from any date, step by step" do
      assert written("4 days after 11-27") == "R/../P1Y/FLL11M27DN/P5D{1..7}K-1IN"

      assert written("4 days before march equinox in Europe/Vienna") ==
               "R/../P1Y/FLL(march-equinox@Europe/Vienna)eN/P-4D{1..7}K1IN"

      assert written("3rd monday before December solstice") ==
               "R/../P1Y/FLL(december-solstice)eN/P-21D1K1IN"

      # Fat Thursday, the Thursday before Ash Wednesday.
      assert written("Thursday before easter -46") ==
               "R/../P1Y/FLLL(easter)eN/P-47D3K1IN/P-7D4K1IN"

      assert written("friday before 1st monday before 06-01") ==
               "R/../P1Y/FLLL6M1DN/P-7D1K1IN/P-7D5K1IN"
    end

    test "a later day of a solar term is days from it" do
      assert written("chinese 8-15 solarterm") == "R/../P1Y/FLL(xiaoman)eN/P15D{1..7}K-1IN"
    end

    test "a Korean or Vietnamese solar term is reckoned at its calendar's meridian" do
      assert written("vietnamese 5-01 solarterm") == "R/../P1Y/FL(qingming)eN[u-ca=vietnamese]"
      assert written("korean 5-01 solarterm") == "R/../P1Y/FL(qingming)eN[u-ca=dangi]"

      # Qingming 1972 fell on the 4th at Hanoi's meridian, UTC+7, and the
      # 5th at Beijing's and Seoul's.
      assert dates_in("vietnamese 5-01 solarterm", 1972) == {:ok, ["1972-04-04"]}
      assert dates_in("chinese 5-01 solarterm", 1972) == {:ok, ["1972-04-05"]}
      assert dates_in("korean 5-01 solarterm", 1972) == {:ok, ["1972-04-05"]}
      assert dates_in("1 day before vietnamese 5-01 solarterm", 2026) == {:ok, ["2026-04-04"]}
      assert dates_in("korean 78-32-5-01 solarterm", 2015) == {:ok, ["2015-04-05"]}
    end

    test "a date of another calendar with its year is in that year of it" do
      assert written("31 Shahrivar 1401") == "R/{1401Y}/P1Y/FL6M31DN[u-ca=persian]"
      assert written("julian 2015-01-09") == "R/{2015Y}/P1Y/FL1M9DN[u-ca=julian]"
    end

    test "a cycle and its year name one year: a date in it, a solar term in the Gregorian year it begins in" do
      # The 32nd year of the 78th cycle began on the 19th of February 2015.
      assert written("chinese 78-32-08-0-15") == "R/{4652Y}/P1Y/FL8m15DN[u-ca=chinese]"

      assert written("chinese 78-32-8-15 solarterm") ==
               "R/{2015Y}/P1Y/FLL(xiaoman)eN/P15D{1..7}K-1IN"

      assert dates_in("chinese 78-32-08-0-15", 2015) == {:ok, ["2015-09-27"]}
      assert dates_in("chinese 78-32-8-15 solarterm", 2015) == {:ok, ["2015-06-04"]}
      assert dates_in("chinese 78-32-8-15 solarterm", 2016) == {:ok, []}
      assert dates_in("friday before chinese 78-32-8-15 solarterm", 2015) == {:ok, ["2015-05-29"]}
    end

    test "a year the cycle does not have is an error, as are other years beside it" do
      assert {:error, %ParseError{reason: "[cycle: 78, cyclic_year: 61]" <> _}} =
               DateRule.parse("chinese 78-61-8-15 solarterm")

      assert {:error, %ParseError{reason: "a date in a year of its own calendar" <> _}} =
               DateRule.parse("chinese 78-32-08-0-15 since 2010")
    end

    test "Adar is the sixth month in order, Adar I in a leap year; AdarII is Purim's" do
      assert written("6 Adar") == "R/../P1Y/FL6M6DN[u-ca=hebrew]"
      assert written("14 AdarII") == "R/../P1Y/FL6m14DN[u-ca=hebrew]"
    end

    test "the eve of a lunisolar month is the day before its first" do
      assert written("chinese 01-0-00") == "R/../P1Y/FLL1m1DN/P-1D{1..7}K1IN[u-ca=chinese]"
    end

    test "the 30th of a short Islamic month runs on into the next" do
      assert written("30 Ramadan") ==
               "R/../P1Y/FLL9M1DN/P30D{1..7}K-1IN[u-ca=islamic-umalqura]"
    end
  end

  describe "a span" do
    test "in days, or in hours from the start of the day, the days it reaches into" do
      assert written("10 Dhu al-Hijjah P4D") ==
               "R/../P1Y/FLL12M10DN/P4DN[u-ca=islamic-umalqura]"

      assert written("1 Shawwal PT90H") == "R/../P1Y/FLL10M1DN/P4DN[u-ca=islamic-umalqura]"
      assert written("easter -50 PT48H") == "R/../P1Y/FLLL(easter)eN/P-51D6K1IN/P2DN"
    end

    test "from the time of day it starts at, which alone lasts to midnight" do
      assert written("12-31 14:00") == "R/../P1Y/FL12M31DN"
      assert written("12-31 14:00 PT12H") == "R/../P1Y/FLL12M31DN/P2DN"
      assert written("easter -3 14:00 P3D") == "R/../P1Y/FLLL(easter)eN/P-4D4K1IN/P4DN"
    end

    test "of a weekday step" do
      assert written("1st saturday in October P2D") == "R/../P1Y/FLL10M6K1IN/P2DN"
      assert written("1st Friday after 07-10 P4D") == "R/../P1Y/FLLL7M10DN/P7D5K-1IN/P4DN"
    end

    test "of an observed day, its date's or its clause's" do
      {:ok, before_clause} = DateRule.parse("01-01 P2D and if sunday then next monday")
      {:ok, in_clause} = DateRule.parse("01-01 and if sunday then next monday P2D")

      assert members(before_clause) == [
               "R/../P1Y/FLL1M1DN/P2DN",
               "R/../P1Y/FLLL1M1D7KN/P8D1K-1IN/P2DN"
             ]

      assert members(in_clause) == ["R/../P1Y/FL1M1DN", "R/../P1Y/FLLL1M1D7KN/P8D1K-1IN/P2DN"]
    end
  end

  describe "the years and days a rule is kept in" do
    test "since and prior to" do
      assert written("12-25 since 2020 prior to 2025") == "R/{2020Y..2024Y}/P1Y/FL12M25DN"
      # 21 September 2020 is before 1 November 2020, so 2020 is kept.
      assert written("09-21 prior to 2020-11") == "R/{../2020Y}/P1Y/FL9M21DN"
    end

    test "in a Gregorian year, a date of another calendar in its own years" do
      assert written("12 Cheshvan since 1997") == "R/{5758Y/..}/P1Y/FL2m12DN[u-ca=hebrew]"
    end

    test "every N years since a year, and even years" do
      assert written("12-01 every 6 years since 1980") == "R/{1980Y/..}/P6Y/FL12M1DN"
      assert written("03-02 in even years") == "R/..e/P1Y/FL3M2DN"
    end

    test "Gregorian years on a date of another calendar that keeps to one, in its own years" do
      # The Julian 6th of January falls in the Gregorian year of its number.
      assert written("julian 01-06 in odd years") == "R/..o/P1Y/FL1M6DN[u-ca=julian]"

      assert written("julian 01-06 every 4 years since 1902") ==
               "R/{1902Y/..}/P4Y/FL1M6DN[u-ca=julian]"

      assert dates_in("julian 01-06 in odd years", 2027) == {:ok, ["2027-01-19"]}
      assert dates_in("julian 01-06 in odd years", 2026) == {:ok, []}
      assert dates_in("julian 08-30 every 4 years since 1903", 2027) == {:ok, ["2027-09-12"]}
      assert dates_in("julian 08-30 every 4 years since 1903", 2026) == {:ok, []}

      # 1 Boishakh 1433 is in 2026, so an even Gregorian year is an odd Bangla one.
      assert written("bengali-revised 1-1 in even years") ==
               "R/..o/P1Y/FL1M1DN[u-ca=bangla-1987]"

      assert written("bengali-revised 1-1 every 4 years since 2020") ==
               "R/{1427Y/..}/P4Y/FL1M1DN[u-ca=bangla-1987]"
    end

    test "Gregorian years on a date whose Gregorian year moves are refused by name" do
      # The Julian 25th of December falls in January now and in December before 1100.
      for rule <- ["julian 12-25 in even years", "1 Ramadan every 2 years since 2000"] do
        assert {:error,
                %ParseError{reason: "a year filter on a date of another calendar that" <> _}} =
                 DateRule.parse(rule)
      end

      assert {:error,
              %ParseError{reason: "a year filter on a date of another calendar is not read yet"}} =
               DateRule.parse("julian 01-06 in leap years")
    end

    test "on some weekdays" do
      assert written("02-01 on Monday, Tuesday") == "R/../P1Y/FL2M1D{1..2}KN"
      assert written("12-26 not on Friday, Monday") == "R/../P1Y/FL12M26D{2..4,6..7}KN"
    end
  end

  describe "an observed day" do
    test "moves the date, or is added to it, or stands alone" do
      {:ok, moved} = DateRule.parse("01-01 if sunday then next monday")
      {:ok, added} = DateRule.parse("01-01 and if sunday then next monday")
      {:ok, alone} = DateRule.parse("substitutes 01-01 if sunday then next monday")

      assert members(moved) == ["R/../P1Y/FL1M1D{1..6}KN", "R/../P1Y/FLL1M1D7KN/P8D1K-1IN"]
      assert members(added) == ["R/../P1Y/FL1M1DN", "R/../P1Y/FLL1M1D7KN/P8D1K-1IN"]
      assert Tempo.to_iso8601!(alone) == "R/../P1Y/FLL1M1D7KN/P8D1K-1IN"
    end

    test "is marked as a substitute day" do
      {:ok, added} = DateRule.parse("01-01 and if sunday then next monday")

      metadata =
        added
        |> RecurrenceSet.members()
        |> Enum.map(&Tempo.metadata/1)

      assert metadata == [%{}, %{substitute: true}]
    end

    test "a time it changes the start to is no change of the day" do
      assert written("12-31 14:00 if Sunday then 00:00") == "R/../P1Y/FL12M31DN"
    end

    test "on a date stepped from another is on the day stepped to" do
      # 4 April is a Saturday in 2026 and a Sunday in 2027.
      assert dates_in("1 day before 04-05 if Saturday then previous Friday", 2026) ==
               {:ok, ["2026-04-03"]}

      assert dates_in("1 day before 04-05 and if Saturday then previous Friday", 2026) ==
               {:ok, ["2026-04-03", "2026-04-04"]}

      assert dates_in("1 day before 04-05 not on Sunday", 2027) == {:ok, []}
      assert dates_in("1 day before 04-05 not on Sunday", 2026) == {:ok, ["2026-04-04"]}

      {:ok, added} = DateRule.parse("1 day before 04-05 and if Saturday then previous Friday")

      assert members(added) == [
               "R/../P1Y/FLL4M5DN/P-1D{1..7}K1IN",
               "R/../P1Y/FLLLL4M5DN/P-1D{1..7}K1IN6KN/P-7D5K1IN"
             ]
    end

    test "on a day before a solar term is Taiwan's Children's Day" do
      # Qingming 2015 was Sunday the 5th, 2016 Monday the 4th; the day before
      # a Saturday adds the Friday, a Sunday the Tuesday.
      rule =
        "1 day before chinese 5-01 solarterm and if Saturday then previous Friday if Sunday then next Tuesday"

      assert dates_in(rule, 2015) == {:ok, ["2015-04-03", "2015-04-04"]}
      assert dates_in(rule, 2016) == {:ok, ["2016-04-03", "2016-04-05"]}
      assert dates_in(rule, 2017) == {:ok, ["2017-04-03"]}
    end
  end

  describe "the :observed option" do
    test ":moved makes each clause move the date, an and adding nothing" do
      {:ok, moved} = DateRule.parse("01-01 and if sunday then next monday", observed: :moved)

      assert members(moved) == ["R/../P1Y/FL1M1D{1..6}KN", "R/../P1Y/FLL1M1D7KN/P8D1K-1IN"]
    end

    test ":none reads the date alone" do
      assert {:ok, alone} =
               DateRule.parse("01-01 and if sunday then next monday", observed: :none)

      assert Tempo.to_iso8601!(alone) == "R/../P1Y/FL1M1DN"
    end

    test ":none on a substitutes rule, only observed days, is no date" do
      {:ok, substitute} =
        DateRule.parse("substitutes 01-01 if saturday, sunday then next monday", observed: :none)

      assert Tempo.to_iso8601!(substitute) == "{}"
      assert [] = RecurrenceSet.members(substitute)
    end

    test "is one of three, and parse/2 takes no other option" do
      assert {:error, %ArgumentError{}} = DateRule.parse("12-25", observed: :maybe)
      assert {:error, %ArgumentError{}} = DateRule.parse("12-25", obseved: :none)
      assert {:error, %ArgumentError{}} = DateRule.parse("12-25", :none)
    end
  end

  describe "the :observed_metadata option" do
    # Madrid's Community Day: 2 May 2021 is a Sunday, moved to Monday the 3rd.
    test "is the metadata an observed day carries, in place of %{substitute: true}" do
      assert observed_metadata("05-02 if Sunday then next Monday", []) == [
               {3, %{substitute: true}}
             ]

      assert observed_metadata("05-02 if Sunday then next Monday", observed_metadata: %{}) ==
               [{3, %{}}]

      assert observed_metadata("05-02 and if Sunday then next Monday",
               observed_metadata: %{note: "observed"}
             ) == [{2, %{}}, {3, %{note: "observed"}}]
    end

    test "applies to a rule of observed days alone, and to a moved reading" do
      assert observed_metadata("substitutes 05-02 if Sunday then next Monday",
               observed_metadata: %{}
             ) == [{3, %{}}]

      assert observed_metadata("05-02 and if Sunday then next Monday",
               observed: :moved,
               observed_metadata: %{}
             ) == [{3, %{}}]
    end

    test "applies to the observed days of a rule decided by other dates" do
      {:ok, rule} =
        DateRule.parse("05-02 if Sunday then next Monday if is holiday then next Tuesday",
          observed_metadata: %{}
        )

      %Tempo{form: {:when, base, _conditions}} = rule
      assert base |> RecurrenceSet.members() |> Enum.map(&Tempo.metadata/1) == [%{}, %{}]
    end

    test "is a map" do
      assert {:error, %ArgumentError{message: message}} =
               DateRule.parse("05-02", observed_metadata: :substitute)

      assert message =~ ":observed_metadata"
    end
  end

  describe "the :active, :disable and :enable options" do
    test ":active keeps the years whose date is in any of its windows, within since and prior to" do
      {:ok, windows} =
        DateRule.parse("12-25", active: [{~D[2010-01-01], ~D[2012-01-01]}, {~D[2020-12-26], nil}])

      {:ok, bounded} =
        DateRule.parse("12-25 since 2015", active: [{~D[2010-01-01], ~D[2020-01-01]}])

      assert Tempo.to_iso8601!(windows) == "R/{2010Y..2011Y,2021Y/..}/P1Y/FL12M25DN"
      assert Tempo.to_iso8601!(bounded) == "R/{2015Y..2019Y}/P1Y/FL12M25DN"
    end

    test ":active on every N years counts from since, within the window" do
      # Mexico's change of federal government, as date-holidays 4.0.1 writes it.
      {:ok, before} =
        DateRule.parse("12-01 every 6 years since 1934", active: [{nil, ~D[2024-10-01]}])

      {:ok, since} =
        DateRule.parse("10-01 every 6 years since 2024", active: [{~D[2024-10-01], nil}])

      {:ok, later} =
        DateRule.parse("01-01 every 2 years since 2000", active: [{~D[2001-01-01], nil}])

      assert Tempo.to_iso8601!(before) == "R/{1934Y..2023Y}/P6Y/FL12M1DN"
      assert Tempo.to_iso8601!(since) == "R/{2024Y/..}/P6Y/FL10M1DN"
      assert Tempo.to_iso8601!(later) == "R/{2002Y/..}/P2Y/FL1M1DN"

      {:ok, days} = Tempo.to_interval(before, within: ~o"2012/2030")
      assert IntervalSet.map(days, &Tempo.year/1) == [2012, 2018]

      assert {:error, %ParseError{reason: "every N years in more than one active window" <> _}} =
               DateRule.parse("01-01 every 2 years since 2000",
                 active: [{~D[2001-01-01], ~D[2003-01-01]}, {~D[2010-01-01], nil}]
               )
    end

    test ":disable moves the date of its year to the :enable dates of that year" do
      {:ok, moved} = DateRule.parse("05-08", disable: [~D[2020-05-08]], enable: [~D[2020-05-11]])
      {:ok, days} = Tempo.to_interval(moved, within: ~o"2019/2021")

      assert members(moved) == ["R/{../2019Y,2021Y/..}/P1Y/FL5M8DN", "R/{2020Y}/P1Y/FL5M11DN"]
      assert IntervalSet.map(days, &{Tempo.month(&1), Tempo.day(&1)}) == [{5, 8}, {5, 11}, {5, 8}]
    end

    test "a disabled date takes out its year of the rule's calendar, not the Gregorian year" do
      # Mawlid fell twice in 2015, on the 3rd of January (1436) and the 23rd
      # of December (1437); only the second is moved.
      {:ok, mawlid} =
        DateRule.parse("12 Rabi al-awwal", disable: [~D[2015-12-23]], enable: [~D[2015-12-24]])

      {:ok, days} = Tempo.to_interval(mawlid, within: ~o"2015")
      gregorian = IntervalSet.map(days, &Tempo.to_calendar!(&1, Calendar.ISO))

      assert Enum.map(gregorian, &{Tempo.month(&1), Tempo.day(&1)}) == [{1, 3}, {12, 24}]
    end

    test "a disabled date the rule does not fall on moves nothing" do
      {:ok, unmoved} =
        DateRule.parse("05-08", disable: [~D[2020-05-09]], enable: [~D[2020-05-11]])

      assert Tempo.to_iso8601!(unmoved) == "R/../P1Y/FL5M8DN"
    end

    test "are windows of dates and lists of dates" do
      assert {:error, %ArgumentError{}} = DateRule.parse("12-25", active: [{2020, 2025}])
      assert {:error, %ArgumentError{}} = DateRule.parse("12-25", disable: ["2020-12-25"])
      assert {:error, %ArgumentError{}} = DateRule.parse("12-25", enable: :never)
    end
  end

  describe "the :replaced_by option" do
    test "a substitutes entry takes its weekdays from the date it stands in for" do
      entry = "substitutes 12-25 if saturday then next monday if sunday then next tuesday"
      {:ok, christmas} = DateRule.parse("12-25", replaced_by: [entry])

      assert Tempo.to_iso8601!(christmas) == "R/../P1Y/FL12M25D{1..5}KN"
    end

    test "in the years it is in force, its own or its windows'" do
      {:ok, since} =
        DateRule.parse("12-25",
          replaced_by: ["substitutes 12-25 if sunday then next tuesday since 2010"]
        )

      windowed =
        {"substitutes 12-25 if sunday then next tuesday",
         active: [{~D[2010-01-01], ~D[2020-01-01]}]}

      {:ok, active} = DateRule.parse("12-25", replaced_by: [windowed])

      assert members(since) == ["R/{../2009Y}/P1Y/FL12M25DN", "R/{2010Y/..}/P1Y/FL12M25D{1..6}KN"]

      assert members(active) == [
               "R/{../2009Y}/P1Y/FL12M25DN",
               "R/{2010Y..2019Y}/P1Y/FL12M25D{1..6}KN",
               "R/{2020Y/..}/P1Y/FL12M25DN"
             ]
    end

    test "beside its entry in a set, the date falls on the entry's day in its place" do
      entry = "substitutes 12-25 if saturday, sunday then next monday"
      {:ok, christmas} = DateRule.parse("12-25", replaced_by: [entry])
      {:ok, holidays} = RecurrenceSet.new([christmas, DateRule.parse!(entry)])
      {:ok, days} = Tempo.to_interval(holidays, within: ~o"2021/2023")

      assert IntervalSet.map(days, &{Tempo.year(&1), Tempo.day(&1)}) == [
               {2021, 27},
               {2022, 26},
               {2023, 25}
             ]
    end

    test "an entry for another date, or a rule with observed days of its own, is passed over" do
      {:ok, other_date} =
        DateRule.parse("12-25",
          replaced_by: ["substitutes 12-26 if sunday then next monday", "12-26"]
        )

      {:ok, own_clauses} =
        DateRule.parse("12-25 and if sunday then next monday",
          replaced_by: ["substitutes 12-25 if sunday then next tuesday"]
        )

      assert Tempo.to_iso8601!(other_date) == "R/../P1Y/FL12M25DN"
      assert members(own_clauses) == ["R/../P1Y/FL12M25DN", "R/../P1Y/FLL12M25D7KN/P8D1K-1IN"]
    end

    test "is a list of rules or of a rule with its windows" do
      assert {:error, %ArgumentError{}} = DateRule.parse("12-25", replaced_by: "12-26")
      assert {:error, %ArgumentError{}} = DateRule.parse("12-25", replaced_by: [:boxing_day])

      assert {:error, %ArgumentError{}} =
               DateRule.parse("12-25", replaced_by: [{"12-26", since: 2010}])

      assert {:error, %ParseError{}} = DateRule.parse("12-25", replaced_by: ["12-26 tomorrow"])
    end
  end

  describe "a rule decided by other dates" do
    test "a bridge keeps its day when the dates beside it are holidays of its type" do
      {:ok, bridge} = DateRule.parse("09-22 if 09-21 and 09-23 is public holiday")

      {:ok, holidays} =
        RecurrenceSet.new([public(~o"2026-09-21"), public(~o"2026-09-23"), bridge])

      {:ok, days} = Tempo.to_interval(holidays, within: ~o"2026")

      assert IntervalSet.map(days, &Tempo.day/1) == [21, 22, 23]
    end

    test "an if is holiday move takes the next weekday off a holiday of its type" do
      {:ok, move} =
        DateRule.parse("Thursday after 04-02 if is observance holiday then next Thursday")

      assert %Tempo{form: {:when, _member, [move: [falls_on: %{type: :observance}, to_next: _]]}} =
               move
    end

    test "an if is holiday move to the next day skips the weekdays it omits" do
      {:ok, may_day} = DateRule.parse("05-01 if is holiday then next day omit Sunday, Saturday")
      {:ok, holidays} = RecurrenceSet.new([public(~o"2026-05-01"), may_day])
      {:ok, days} = Tempo.to_interval(holidays, within: ~o"2026")

      # 1 May 2026 is a Friday, so the day after it that is no weekend day is
      # Monday 4 May.
      assert IntervalSet.map(days, &Tempo.day/1) == [1, 4]
    end
  end

  describe "an error" do
    test "names the text not read, or the part not read yet" do
      assert {:error, %ParseError{rest: "tomorrow", as: "a date rule"}} =
               DateRule.parse("12-25 tomorrow")

      assert {:error, %ParseError{reason: "if equal is not read yet"}} =
               DateRule.parse(
                 "2nd sunday after 05-01 if equal easter 49 then 3rd sunday after 05-01"
               )

      assert {:error, %ParseError{reason: "a clause that changes the time of a date" <> _}} =
               DateRule.parse("12-31 14:00 PT12H if Sunday then 00:00")
    end

    test "is the date's own for a date its calendar does not have" do
      assert {:error, %Tempo.InvalidDateError{unit: :month}} = DateRule.parse("13-01")
    end

    test "is returned for what is no text" do
      assert {:error, %ParseError{}} = DateRule.parse(:christmas)
      assert_raise ParseError, fn -> DateRule.parse!("12-25 tomorrow") end
    end
  end

  # The Gregorian dates a rule falls on in a Gregorian year, as the parser's
  # tests write them.
  defp dates_in(rule, year) do
    with {:ok, expression} <- DateRule.parse(rule),
         {:ok, within} <- Tempo.new(year: year),
         {:ok, occurrences} <- Tempo.to_interval(expression, within: within) do
      dates =
        occurrences
        |> IntervalSet.members()
        |> Enum.map(&gregorian_date/1)

      {:ok, Enum.sort(dates)}
    end
  end

  defp gregorian_date(occurrence) do
    {:ok, date} = Tempo.to_date(Interval.from(occurrence))
    {:ok, gregorian} = Date.convert(date, Calendar.ISO)
    Date.to_iso8601(gregorian)
  end

  defp members(set) do
    set
    |> RecurrenceSet.members()
    |> Enum.map(&Tempo.to_iso8601!/1)
  end

  defp public(value) do
    Tempo.put_metadata(value, %{type: :public})
  end

  defp observed_metadata(rule, options) do
    {:ok, expression} = DateRule.parse(rule, options)
    {:ok, days} = Tempo.to_interval(expression, within: ~o"2021")
    IntervalSet.map(days, &{Tempo.day(&1), Tempo.metadata(&1)})
  end
end
