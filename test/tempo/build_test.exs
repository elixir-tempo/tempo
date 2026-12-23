defmodule Tempo.BuildTest do
  use ExUnit.Case, async: true

  import Tempo.Sigils

  alias Tempo.{Interval, IntervalSet, RRule}

  # An expression built from parts is the expression its text reads to: the
  # builder and the reader make one form, checked by one pass. A program
  # that holds the parts never writes text to have it read back.

  @built [
    {"R/2026-01-01T00:30+02:00/P1D/2026-01-05",
     quote(do: Tempo.every(~o"P1D", from: ~o"2026-01-01T00:30+02:00", until: ~o"2026-01-05"))},
    {"2026Y34M1M5D", quote(do: Tempo.new(year: 2026, quarter: 2, month: 1, day: 5))},
    {"2026Y34M50D", quote(do: Tempo.new(year: 2026, quarter: 2, day: 50))},
    {"6M2W", quote(do: Tempo.new(month: 6, week: 2))},
    {"2026Y6M2W", quote(do: Tempo.new(year: 2026, month: 6, week: 2))},
    {"2026Y6M2W3K", quote(do: Tempo.new(year: 2026, month: 6, week: 2, day_of_week: 3))},
    {"2026Y{6,7}M1W", quote(do: Tempo.new(year: 2026, month: [6, 7], week: 1))},
    {"2026Y2G3MU1W", quote(do: Tempo.new(year: 2026, group: {2, [month: 3]}, week: 1))},
    {"{25,26}M", quote(do: Tempo.new(season: [25, 26]))},
    {"2026Y{21,25}M", quote(do: Tempo.new(year: 2026, season: [21, 25]))},
    {"2026Y{25..28}M", quote(do: Tempo.new(year: 2026, season: 25..28))},
    {"{33,34}M", quote(do: Tempo.new(quarter: [1, 2]))},
    {"2026Y{33..35}M1M", quote(do: Tempo.new(year: 2026, quarter: 1..3, month: 1))},
    {"2026Y{40,41}M", quote(do: Tempo.new(year: 2026, group: {[1, 2], [month: 6]}))},
    {"R4/2018-01-01/P1D/F3M",
     quote(
       do:
         Tempo.every(~o"P3M",
           from: ~o"2018-01-01",
           count: 4,
           select: [selection: [], window: ~o"P1D"]
         )
     )},
    {"2026Y1M5DT30M", quote(do: Tempo.new(year: 2026, month: 1, day: 5, minute: 30))},
    {"T10H30S", quote(do: Tempo.new(hour: 10, second: 30))},
    {"T30M", quote(do: Tempo.new(minute: 30))},
    {"2026Y1M5DT30M?",
     quote(
       do:
         Tempo.new(
           year: 2026,
           month: 1,
           day: 5,
           minute: 30,
           qualifications: %{
             year: :uncertain,
             month: :uncertain,
             day: :uncertain,
             minute: :uncertain
           }
         )
     )},
    {"2026Y2G3MU1M", quote(do: Tempo.new(year: 2026, group: {2, [month: 3]}, month: 1))},
    {"R/2025-01-01/P1M/FL1K2IN",
     quote(do: Tempo.every(~o"P1M", from: ~o"2025-01-01", select: [day_of_week: 1, instance: 2]))},
    {"R5/2025-01-01/P1M", quote(do: Tempo.every([month: 1], from: ~o"2025-01-01", count: 5))},
    {"R/2025-01-01/P1D/2026-01-01",
     quote(do: Tempo.every(~o"P1D", from: ~o"2025-01-01", until: ~o"2026-01-01"))},
    {"R/../P1Y/FL12M25DN", quote(do: Tempo.every(~o"P1Y", select: [month: 12, day: 25]))},
    {"R/../P1Y/FL12M25DN", quote(do: Tempo.every(~o"P1Y", select: [day: 25, month: 12]))},
    {"R/../P1Y/FL12M25DN",
     quote(do: Tempo.every(~o"P1Y", select: Tempo.selection!(month: 12, day: 25)))},
    {"R/{2026Y..2030Y}/P1Y/FL7M4DN",
     quote(do: Tempo.every(~o"P1Y", from: ~o"{2026Y..2030Y}", select: [month: 7, day: 4]))},
    {"R/../P1Y/FL(easter)eN", quote(do: Tempo.every(~o"P1Y", select: [event: "easter"]))},
    {"R/..e/P1Y/FL12M25DN",
     quote(do: Tempo.every(~o"P1Y", select: [month: 12, day: 25], years: :even))},
    {"R/../P1Y/FL7M1DN[u-ca=hebrew]",
     quote(do: Tempo.every(~o"P1Y", select: [month: 7, day: 1], calendar: Calendrical.Hebrew))},
    {"L-1KN[u-ca=hebrew]",
     quote(do: Tempo.selection([day_of_week: -1], calendar: Calendrical.Hebrew))},
    {"R/../P1Y/FL7M1D6KN[u-ca=hebrew]",
     quote(
       do:
         Tempo.every(~o"P1Y",
           select: [month: 7, day: 1, day_of_week: :friday],
           calendar: Calendrical.Hebrew
         )
     )},
    {"R/{2017Y..}l/P1Y/FL2M29DN",
     quote(
       do:
         Tempo.every(~o"P1Y",
           from:
             IntervalSet.new!([
               Interval.new!(from: Tempo.new!(year: 2017), to: :open)
             ]),
           select: [month: 2, day: 29],
           years: :leap
         )
     )},
    {"R5/P1M/2026-06-01", quote(do: Tempo.every(~o"P1M", to: ~o"2026-06-01", count: 5))},
    {"{2020Y..2024Y,^2022Y}",
     quote(do: IntervalSet.new([Tempo.new!(year: 2020..2024)], except: [Tempo.new!(year: 2022)]))},
    {"R/../P1Y/FLLL(easter)eN/-P7DN5K-1IN",
     quote(
       do:
         Tempo.every(~o"P1Y",
           select: [
             selection: [selection: [event: "easter"], window: ~o"-P7D"],
             day_of_week: 5,
             instance: -1
           ]
         )
     )},
    {"R/../P1Y/FLL7KN/PT1HN",
     quote(do: Tempo.every(~o"P1Y", select: [selection: [day_of_week: 7], window: ~o"PT1H"]))},
    {"R/2025-01-01/P1M/FL-1DT17HN",
     quote(do: Tempo.every(~o"P1M", from: ~o"2025-01-01", select: [day: -1, hour: 17]))},
    {"R/2025-01-01/P1M/FL{1..5}K-1IN",
     quote(
       do: Tempo.every(~o"P1M", from: ~o"2025-01-01", select: [day_of_week: 1..5, instance: -1])
     )},
    {"R/2025-01-01T00:00/P1M/FLL{1..5}K-1INT{9,10}HN",
     quote(
       do:
         Tempo.every(~o"P1M",
           from: ~o"2025-01-01T00:00",
           select: [selection: [day_of_week: 1..5, instance: -1], hour: [9, 10]]
         )
     )},
    {"R/../P1Y/FL11MLL1K1IN/P1DN2KN",
     quote(
       do:
         Tempo.every(~o"P1Y",
           select: [
             month: 11,
             selection: [selection: [day_of_week: 1, instance: 1], window: ~o"P1D"],
             day_of_week: 2
           ]
         )
     )},
    {"R/2026-06-15T10:00/P1W[Europe/Paris]",
     quote(do: Tempo.every(~o"P1W", from: ~o"2026-06-15T10:00[Europe/Paris]"))},
    {"L1K2IN", quote(do: Tempo.selection(day_of_week: 1, instance: 2))},
    {"L12M25DN", quote(do: Tempo.selection(month: 12, day: 25))},
    {"L{1K2I,3K2I}T9HN",
     quote(
       do:
         Tempo.selection(
           hour: 9,
           all: [[instance: 2, day_of_week: 1], [day_of_week: 3, instance: 2]]
         )
     )},
    {"L6M{1K1I,2K}-1IN",
     quote(
       do:
         Tempo.selection(
           month: 6,
           all: [[day_of_week: 1, instance: 1], [day_of_week: 2]],
           instance: -1
         )
     )},
    {"[2026-06-15,2026-06-17]", quote(do: Tempo.one_of([~o"2026-06-15", ~o"2026-06-17"]))}
  ]

  for {{text, built}, index} <- Enum.with_index(@built) do
    test "#{index}: #{text} is built as it is read" do
      assert unquote(built) == Tempo.from_iso8601(unquote(text))
    end
  end

  describe "what cannot be built" do
    test "is refused as the text would be" do
      assert {:error, %ArgumentError{message: message}} = Tempo.selection(fortnight: 1)
      assert message =~ ":fortnight is not a part of a selection"

      assert {:error, %Tempo.InvalidDateError{reason: {:unknown_event, "nonsense"}}} =
               Tempo.selection(event: "nonsense")

      assert {:error, %ArgumentError{}} = Tempo.selection(window: ~o"P1D")
      assert {:error, %ArgumentError{}} = Tempo.selection([])
      assert {:error, %ArgumentError{}} = Tempo.selection(day: "15")

      assert {:error, %ArgumentError{message: "a recurrence ends by :count or by :until" <> _}} =
               Tempo.every(~o"P1M", count: 1, until: ~o"2026")

      assert {:error, %ArgumentError{}} = Tempo.every(~o"P1M", count: 0)
      assert {:error, %ArgumentError{}} = Tempo.every(~o"P1M", strat: ~o"2026")
      assert {:error, %ArgumentError{}} = Tempo.every(~o"P1Y", from: ~o"2026", years: :even)
      assert {:error, %ArgumentError{}} = Tempo.every(~o"P1Y", years: :fortnightly)

      assert {:error, %ArgumentError{}} =
               Tempo.every(~o"P1M", from: ~o"2026-01-01", to: ~o"2026-06-01")

      assert {:error, %ArgumentError{}} = Tempo.every(~o"P1M", to: ~o"2026/2027")

      assert {:error, %ArgumentError{}} =
               Tempo.every(~o"P1Y", from: ~o"2026", calendar: Calendrical.Hebrew)

      assert {:error, %Tempo.InvalidCalendarError{}} = Tempo.every(~o"P1Y", calendar: Date)
      assert {:error, %ArgumentError{}} = IntervalSet.new([~o"2026"], except: ["2027"])
      assert {:error, %ArgumentError{}} = Tempo.every("P1M")
      assert {:error, %ArgumentError{}} = Tempo.every(~o"P1M", from: ~o"2026/2027")

      assert {:error, %ArgumentError{}} = Tempo.one_of([])
      assert {:error, %ArgumentError{}} = Tempo.one_of([~o"2026", ~o"5786[u-ca=hebrew]"])
    end
  end

  describe "what is built" do
    test "is used as what is read is" do
      {:ok, thanksgiving} =
        Tempo.every(~o"P1Y", select: [month: 11, day_of_week: 4, instance: 4])

      assert thanksgiving
             |> Tempo.to_interval!(within: ~o"2026/2027")
             |> IntervalSet.map(&Interval.from/1) == [~o"2026-11-26", ~o"2027-11-25"]

      assert RRule.to_string(Tempo.every!(~o"P1M", select: [day_of_week: 1, instance: 2])) ==
               {:ok, "FREQ=MONTHLY;BYDAY=2MO"}
    end
  end

  # A day of the week is numbered from the day the calendar's weeks begin on
  # (decision 80), so a program that knows a day by its name gives the name
  # and the builders number it: Friday is 5 in the Gregorian calendar and 6
  # in the Hebrew, whose weeks begin on Sunday.
  describe "a day of the week by its name" do
    test "is numbered in the calendar of what is built" do
      assert Tempo.new(day_of_week: :friday) == {:ok, ~o"5K"}

      assert Tempo.new(day_of_week: :friday, calendar: Calendrical.Hebrew) ==
               {:ok, ~o"6K[u-ca=hebrew]"}

      assert Tempo.selection(day_of_week: [:monday, :friday]) == {:ok, ~o"L{1,5}KN"}

      assert Tempo.every(~o"P1Y",
               select: [month: 7, day: 1, day_of_week: :friday],
               calendar: Calendrical.Hebrew
             ) == {:ok, ~o"R/../P1Y/FL7M1D6KN[u-ca=hebrew]"}

      assert Tempo.every(~o"P1Y",
               select: [
                 all: [
                   [day_of_week: :monday, instance: 2],
                   [day_of_week: :wednesday, instance: 2]
                 ]
               ],
               calendar: Calendrical.Hebrew
             ) == {:ok, ~o"R/../P1Y/FL{2K2I,4K2I}N[u-ca=hebrew]"}
    end

    test "is the same day in a selection given to a recurrence of another calendar" do
      {:ok, friday} = Tempo.selection(day_of_week: :friday)

      assert Tempo.every(~o"P1Y", select: friday, calendar: Calendrical.Hebrew) ==
               {:ok, ~o"R/../P1Y/FL6KN[u-ca=hebrew]"}
    end

    test "that is no day's is refused" do
      assert {:error, %ArgumentError{}} = Tempo.selection(day_of_week: :funday)
      assert {:error, %ArgumentError{}} = Tempo.every(~o"P1W", select: [day_of_week: :funday])
    end
  end

  describe "Tempo.every/2 with an end that is no value" do
    test "is an error that names what was given" do
      for given <- [~o"PT1H", [], "2026-06-01", ~D[2026-06-01], 3] do
        for options <- [[from: ~o"2026", to: given], [to: given]] do
          assert {:error, %ArgumentError{message: message}} = Tempo.every(~o"P1D", options)
          assert message =~ ":to is the value a recurrence ends with"
          assert message =~ inspect(given)
        end
      end
    end
  end
end
