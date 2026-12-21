defmodule Tempo.RecurrenceSetTest do
  use ExUnit.Case, async: true

  # A recurrence set: rules whose occurrences form one set, a territory's
  # holidays. The cases the `tempo_holidays` work added: occurrences in time
  # order with each member's metadata, domains and plain values as members,
  # bridge days kept only between holidays, holidays moved off others, and a
  # diary held against a set to find the clashes.

  import Tempo.Sigils

  alias Tempo.{DateRule, Interval, IntervalSet, RecurrenceSet}

  defp named(text, name) do
    Tempo.put_metadata(Tempo.from_iso8601!(text), %{name: name})
  end

  defp typed(text, type) do
    Tempo.put_metadata(Tempo.from_iso8601!(text), %{type: type})
  end

  defp gregorian(rule, metadata) do
    {:ok, expression} = DateRule.parse(rule)
    {:ok, gregorian} = Tempo.to_calendar(expression, Calendar.ISO)
    Tempo.put_metadata(gregorian, metadata)
  end

  defp days({:ok, set}) do
    days(set)
  end

  defp days(set) do
    IntervalSet.map(set, &day/1)
  end

  # A member an operation leaves whole is the value as written (decision 126).
  defp day(%Tempo{form: {:value, _}} = value) do
    Tempo.to_iso8601!(value)
  end

  defp day(span) do
    Tempo.to_iso8601!(Interval.from(span))
  end

  defp years({:ok, set}) do
    set
    |> IntervalSet.map(&Tempo.year(Interval.from(&1)))
    |> Enum.sort()
  end

  describe "a set's occurrences" do
    test "are its members' occurrences, in time order" do
      holidays =
        RecurrenceSet.new!([
          named("R/../P1Y/FL12M25DN", "Christmas"),
          named("R/../P1Y/FL1M1DN", "New Year")
        ])

      assert days(Tempo.to_interval(holidays, within: ~o"2026")) == ["2026Y1M1D", "2026Y12M25D"]
    end

    test "carry each member's metadata beneath the set's, and the set its own" do
      holidays =
        RecurrenceSet.new!([named("R/../P1Y/FL12M25DN", "Christmas")],
          metadata: %{territory: :AU}
        )

      {:ok, set} = Tempo.to_interval(holidays, within: ~o"2026")

      assert IntervalSet.map(set, &Tempo.metadata/1) == [%{name: "Christmas", territory: :AU}]
      assert Tempo.metadata(set) == %{territory: :AU}
    end

    test "of a member with a domain are those in the window, less what it takes out" do
      holidays =
        RecurrenceSet.new!([
          named("R/{2020Y..2049Y}/P1Y/FL11M1DN", "One-off"),
          named("R/../P1Y/FL12M25DN", "Christmas")
        ])

      assert years(Tempo.to_interval(holidays, within: ~o"2026")) == [2026, 2026]

      excluding = RecurrenceSet.new!([named("R/{2024Y..2027Y,^2026Y}/P1Y/FL12M25DN", "Xmas")])
      assert years(Tempo.to_interval(excluding)) == [2024, 2025, 2027]
    end

    test "of a set converted on its own carry its metadata beneath their own" do
      christmas =
        RecurrenceSet.new!(
          [
            Tempo.from_iso8601!("R/../P1Y/FL12M25DN"),
            Tempo.put_metadata(Tempo.from_iso8601!("R/../P1Y/FL12M28DN"), %{substitute: true})
          ],
          metadata: %{name: "Christmas Day", type: :public}
        )

      {:ok, set} = Tempo.to_interval(christmas, within: ~o"2026")

      assert IntervalSet.map(set, &{Tempo.to_iso8601!(Interval.from(&1)), Tempo.metadata(&1)}) ==
               [
                 {"2026Y12M25D", %{name: "Christmas Day", type: :public}},
                 {"2026Y12M28D", %{name: "Christmas Day", type: :public, substitute: true}}
               ]

      assert Tempo.metadata(set) == %{name: "Christmas Day", type: :public}
    end

    test "of a value or an interval are its own span" do
      independence = Tempo.new!(year: 2026, month: 7, day: 4)
      {:ok, interval} = Tempo.to_interval(independence)

      for member <- [independence, interval] do
        holidays = RecurrenceSet.new!([member, named("R/../P1Y/FL12M25DN", "Christmas")])
        assert days(Tempo.to_interval(holidays, within: ~o"2026")) == ["2026Y7M4D", "2026Y12M25D"]
      end
    end

    test "of a nested set carry its metadata beneath their own" do
      # A holiday and the day it is observed when it falls on a weekend, as
      # one member carrying the holiday's name once.
      christmas =
        RecurrenceSet.new!(
          [
            Tempo.from_iso8601!("R/../P1Y/FL12M25DN"),
            Tempo.put_metadata(Tempo.from_iso8601!("R/../P1Y/FL12M28DN"), %{substitute: true})
          ],
          metadata: %{name: "Christmas Day", type: :public}
        )

      {:ok, set} =
        Tempo.to_interval(RecurrenceSet.new!([christmas], metadata: %{territory: :AU}),
          within: ~o"2026"
        )

      assert IntervalSet.map(set, &{Tempo.to_iso8601!(Interval.from(&1)), Tempo.metadata(&1)}) ==
               [
                 {"2026Y12M25D", %{name: "Christmas Day", type: :public, territory: :AU}},
                 {"2026Y12M28D",
                  %{name: "Christmas Day", type: :public, substitute: true, territory: :AU}}
               ]

      nested =
        RecurrenceSet.new!([named("R/../P1Y/FL12M28DN", "Boxing Day (observed)")],
          metadata: %{name: "Boxing Day", type: :public}
        )

      {:ok, set} = Tempo.to_interval(RecurrenceSet.new!([nested]), within: ~o"2026")

      assert IntervalSet.map(set, &Tempo.metadata/1) == [
               %{name: "Boxing Day (observed)", type: :public}
             ]
    end
  end

  describe "a member kept between holidays" do
    # Japan's Citizens' Holiday: 22 September where the days either side are
    # public holidays, Respect for the Aged Day (the third Monday) and the
    # September equinox in Tokyo. They meet around it only in 2026 of 2020
    # to 2030.
    test "is kept only in the years both neighbours are holidays" do
      citizens_holiday =
        RecurrenceSet.keep_when(~o"R/../P1Y/FL9M22DN",
          at: [~o"-P1D", ~o"P1D"],
          falls_on: %{type: :public},
          metadata: %{name: "Citizens' Holiday"}
        )

      holidays =
        RecurrenceSet.new!([
          typed("R/../P1Y/FL9M1K3IN", :public),
          typed("R/../P1Y/FL(september-equinox@+09:00)eN", :public),
          citizens_holiday
        ])

      {:ok, set} = Tempo.to_interval(holidays, within: ~o"2020/2030")

      citizens =
        set
        |> IntervalSet.filter(&(Tempo.metadata(&1)[:name] == "Citizens' Holiday"))
        |> days()

      assert citizens == ["2026Y9M22D"]
    end

    test "is not kept beside a neighbour of another type, or its own span" do
      bridge =
        RecurrenceSet.keep_when(~o"2026-09-22",
          at: [~o"-P1D", ~o"P1D"],
          falls_on: %{type: :public}
        )

      holidays =
        RecurrenceSet.new!([
          typed("2026-09-21", :public),
          typed("2026-09-23", :observance),
          bridge
        ])

      assert days(Tempo.to_interval(holidays)) == ["2026Y9M21D", "2026Y9M23D"]

      # The member runs from the 22nd to the 24th, so the day after its start is its own.
      own = RecurrenceSet.keep_when(~o"2026-09-22/P3D", at: [~o"-P1D", ~o"P1D"], falls_on: %{})

      assert days(Tempo.to_interval(RecurrenceSet.new!([typed("2026-09-21", :public), own]))) == [
               "2026Y9M21D"
             ]
    end

    test "is kept alike wherever the window ends about it" do
      bridge =
        RecurrenceSet.keep_when(~o"R/../P1Y/FL9M22DN",
          at: [~o"-P1D", ~o"P1D"],
          falls_on: %{type: :public}
        )

      holidays =
        RecurrenceSet.new!([
          typed("R/../P1Y/FL9M21DN", :public),
          typed("R/../P1Y/FL9M23DN", :public),
          bridge
        ])

      for {window, expected} <- [
            {~o"2026", ["2026Y9M21D", "2026Y9M22D", "2026Y9M23D"]},
            {~o"2026-09-22/2026-12-31", ["2026Y9M22D", "2026Y9M23D"]},
            {~o"2026-01-01/2026-09-22", ["2026Y9M21D", "2026Y9M22D"]},
            {~o"2026-09-22/2026-09-22", ["2026Y9M22D"]},
            {~o"2026-09-23/2026-12-31", ["2026Y9M23D"]}
          ] do
        assert {window, days(Tempo.to_interval(holidays, within: window))} == {window, expected}
      end

      one_neighbour = RecurrenceSet.new!([typed("R/../P1Y/FL9M21DN", :public), bridge])

      for window <- [~o"2026", ~o"2026-09-22/2026-12-31", ~o"2026-09-22/2026-09-22"] do
        refute "2026Y9M22D" in days(Tempo.to_interval(one_neighbour, within: window))
      end
    end

    test "reads a set of its own, which is not given" do
      neighbours =
        RecurrenceSet.new!([
          typed("R/../P1Y/FL9M21DN", :public),
          typed("R/../P1Y/FL9M23DN", :public)
        ])

      bridge =
        RecurrenceSet.keep_when(~o"R/../P1Y/FL9M22DN",
          at: [~o"-P1D", ~o"P1D"],
          falls_on: neighbours
        )

      assert days(
               Tempo.to_interval(RecurrenceSet.new!([bridge]), within: ~o"2026-09-22/2026-09-22")
             ) ==
               ["2026Y9M22D"]
    end
  end

  describe "a member moved off another" do
    # 9 April 2026 is a Thursday, so the next Thursday is a week on.
    test "moves to the next selected day, strictly after" do
      moved =
        RecurrenceSet.move_when(~o"2026-04-09", falls_on: %{type: :observance}, to_next: ~o"4K")

      holidays = RecurrenceSet.new!([typed("2026-04-09", :observance), moved])
      assert days(Tempo.to_interval(holidays)) == ["2026Y4M9D", "2026Y4M16D"]
    end

    test "stays where it falls on nothing it names" do
      stays =
        RecurrenceSet.move_when(~o"2026-04-09", falls_on: %{type: :observance}, to_next: ~o"4K")

      holidays = RecurrenceSet.new!([typed("2026-04-09", :public), stays])
      assert days(Tempo.to_interval(holidays)) == ["2026Y4M9D", "2026Y4M9D"]
    end

    test "is read by the others where it was, never where it moved" do
      moved =
        RecurrenceSet.move_when(Tempo.put_metadata(~o"2026-04-09", %{type: :public}),
          falls_on: %{type: :observance},
          to_next: ~o"4K"
        )

      after_the_move =
        RecurrenceSet.keep_when(~o"2026-04-17", at: [~o"-P1D"], falls_on: %{type: :public})

      after_the_original =
        RecurrenceSet.keep_when(~o"2026-04-10", at: [~o"-P1D"], falls_on: %{type: :public})

      holidays =
        RecurrenceSet.new!([
          typed("2026-04-09", :observance),
          moved,
          after_the_move,
          after_the_original
        ])

      assert days(Tempo.to_interval(holidays)) == ["2026Y4M9D", "2026Y4M10D", "2026Y4M16D"]
    end

    test "is kept where it moves into the window, and not where it moves out" do
      moved =
        RecurrenceSet.move_when(~o"R/../P1Y/FL4M9DN",
          falls_on: %{type: :observance},
          to_next: ~o"4K"
        )

      holidays = RecurrenceSet.new!([typed("R/../P1Y/FL4M9DN", :observance), moved])

      assert days(Tempo.to_interval(holidays, within: ~o"2026-04-16/2026-04-30")) == [
               "2026Y4M16D"
             ]

      assert days(Tempo.to_interval(holidays, within: ~o"2026-04-01/2026-04-12")) == ["2026Y4M9D"]
    end

    test "carries its metadata and its member's" do
      moved =
        RecurrenceSet.move_when(Tempo.put_metadata(~o"2026-04-09", %{type: :public}),
          falls_on: %{type: :observance},
          to_next: ~o"4K",
          metadata: %{name: "Näfelser Fahrt"}
        )

      {:ok, set} =
        Tempo.to_interval(RecurrenceSet.new!([typed("2026-04-09", :observance), moved]))

      assert [_observance, moved_occurrence] = IntervalSet.members(set)
      assert Tempo.metadata(moved_occurrence) == %{name: "Näfelser Fahrt", type: :public}
    end

    test "in a nested set reads that set's other members, or a set it is given" do
      moved =
        RecurrenceSet.move_when(~o"2026-04-09", falls_on: %{type: :observance}, to_next: ~o"4K")

      holidays =
        RecurrenceSet.new!([typed("2026-04-09", :observance), RecurrenceSet.new!([moved])])

      assert days(Tempo.to_interval(holidays)) == ["2026Y4M9D", "2026Y4M9D"]

      observances = RecurrenceSet.new!([typed("2026-04-09", :observance)])
      given = RecurrenceSet.move_when(~o"2026-04-09", falls_on: observances, to_next: ~o"4K")
      assert days(Tempo.to_interval(RecurrenceSet.new!([given]))) == ["2026Y4M16D"]
    end
  end

  describe "a member dropped where another starts" do
    # A holiday two rules give, as New South Wales gives Anzac Day: the 25th
    # of April each year, and the same rule with Monday as its observed day.
    # 25 April 2028 is a Tuesday and 25 April 2020 a Saturday.
    test "is dropped where an occurrence it falls on starts, and kept elsewhere" do
      {:ok, observed} = DateRule.parse("04-25 and if saturday then next monday")
      anzac_day = Tempo.put_metadata(~o"R/../P1Y/FL4M25DN", %{name: "Anzac Day"})

      once =
        RecurrenceSet.drop_when(Tempo.put_metadata(observed, %{name: "Anzac Day"}),
          falls_on: RecurrenceSet.new!([anzac_day])
        )

      holidays = RecurrenceSet.new!([anzac_day, once])

      assert days(Tempo.to_interval(holidays, within: ~o"2028")) == ["2028Y4M25D"]

      {:ok, in_2020} = Tempo.to_interval(holidays, within: ~o"2020")

      assert IntervalSet.map(in_2020, &{Tempo.to_iso8601!(Interval.from(&1)), Tempo.metadata(&1)}) ==
               [
                 {"2020Y4M25D", %{name: "Anzac Day"}},
                 {"2020Y4M27D", %{name: "Anzac Day", substitute: true}}
               ]
    end

    test "drops only the occurrence that coincides, and keeps the member's others" do
      winner = Tempo.put_metadata(~o"2026-04-27", %{name: "Winner"})
      loser = RecurrenceSet.drop_when(named("{2026-04-25,2026-04-27}", "Loser"), falls_on: winner)
      {:ok, set} = Tempo.to_interval(RecurrenceSet.new!([winner, loser]))

      assert IntervalSet.map(set, &{Tempo.to_iso8601!(Interval.from(&1)), Tempo.metadata(&1)}) ==
               [{"2026Y4M25D", %{name: "Loser"}}, {"2026Y4M27D", %{name: "Winner"}}]
    end

    test "is dropped where one starts when it does, and kept where one only overlaps it" do
      starts_with = RecurrenceSet.drop_when(~o"2026-04-25/2026-04-26", falls_on: ~o"2026-04-25")
      assert days(Tempo.to_interval(RecurrenceSet.new!([starts_with]))) == []

      overlaps = RecurrenceSet.drop_when(~o"2026-04-24/2026-04-26", falls_on: ~o"2026-04-25")
      assert days(Tempo.to_interval(RecurrenceSet.new!([overlaps]))) == ["2026Y4M24D"]
    end

    test "reads the other members by their metadata" do
      dropped = RecurrenceSet.drop_when(~o"2026-04-25", falls_on: %{type: :public})
      kept = RecurrenceSet.drop_when(~o"2026-04-25", falls_on: %{type: :observance})

      assert days(Tempo.to_interval(RecurrenceSet.new!([typed("2026-04-25", :public), dropped]))) ==
               ["2026Y4M25D"]

      assert days(Tempo.to_interval(RecurrenceSet.new!([typed("2026-04-25", :public), kept]))) ==
               ["2026Y4M25D", "2026Y4M25D"]
    end

    test "reads a set whose members are conditional where they are judged" do
      moved =
        RecurrenceSet.move_when(~o"2026-04-09", falls_on: %{type: :observance}, to_next: ~o"4K")

      winners = RecurrenceSet.new!([typed("2026-04-09", :observance), moved])
      loser = RecurrenceSet.drop_when(~o"{2026-04-16,2026-04-23}", falls_on: winners)

      assert days(Tempo.to_interval(RecurrenceSet.new!([loser]))) == ["2026Y4M23D"]
    end

    # Malaysia's second day of Chinese New Year, and the first day's
    # substitute when it is a Sunday, each a Chinese rule read in the
    # Gregorian calendar: 22 January 2023 was a Sunday, so both give the 23rd.
    test "read in another calendar is dropped where one read there starts" do
      second_day = gregorian("chinese 01-0-02", %{name: "Chinese New Year"})

      substitute =
        gregorian("substitutes chinese 01-0-01 if Sunday then next Monday", %{substitute: true})

      once = RecurrenceSet.drop_when(substitute, falls_on: RecurrenceSet.new!([second_day]))
      holidays = RecurrenceSet.new!([second_day, once])

      assert match?(%Tempo{form: {:when, _, read_in: Calendar.ISO}}, second_day)

      assert days(
               Tempo.to_interval(RecurrenceSet.new!([second_day, substitute]), within: ~o"2023")
             ) ==
               ["2023Y1M23D", "2023Y1M23D"]

      {:ok, in_2023} = Tempo.to_interval(holidays, within: ~o"2023")

      assert IntervalSet.map(in_2023, &{Tempo.to_iso8601!(Interval.from(&1)), Tempo.metadata(&1)}) ==
               [{"2023Y1M23D", %{name: "Chinese New Year"}}]

      assert days(Tempo.to_interval(holidays, within: ~o"2026")) == ["2026Y2M18D"]
    end

    test "is read where it is judged by another member's :falls_on" do
      gone = RecurrenceSet.drop_when(~o"2026-04-25", falls_on: ~o"2026-04-25")
      stays = RecurrenceSet.drop_when(~o"2026-04-25", falls_on: RecurrenceSet.new!([gone]))

      assert days(Tempo.to_interval(RecurrenceSet.new!([stays]))) == ["2026Y4M25D"]
    end

    test "wraps a conditional member whose condition reads an expression" do
      observances = RecurrenceSet.new!([typed("2026-04-09", :observance)])
      moved = RecurrenceSet.move_when(~o"2026-04-09", falls_on: observances, to_next: ~o"4K")

      dropped = RecurrenceSet.drop_when(moved, falls_on: ~o"2026-04-16")
      assert days(Tempo.to_interval(RecurrenceSet.new!([dropped]))) == []

      kept = RecurrenceSet.drop_when(moved, falls_on: ~o"2026-04-17")
      assert days(Tempo.to_interval(RecurrenceSet.new!([kept]))) == ["2026Y4M16D"]
    end

    test "refuses to wrap a conditional member whose condition reads metadata" do
      moved =
        RecurrenceSet.move_when(~o"2026-04-09", falls_on: %{type: :observance}, to_next: ~o"4K")

      assert_raise ArgumentError, ~r/:falls_on/, fn ->
        RecurrenceSet.drop_when(moved, falls_on: ~o"2026-04-16")
      end

      assert_raise ArgumentError, ~r/:falls_on/, fn ->
        RecurrenceSet.keep_when(moved, at: [~o"-P1D"], falls_on: ~o"2026-04-15")
      end
    end

    test "carries its metadata and its member's" do
      dropped =
        RecurrenceSet.drop_when(Tempo.put_metadata(~o"2026-04-25", %{type: :public}),
          falls_on: ~o"2026-04-26",
          metadata: %{name: "Anzac Day"}
        )

      {:ok, set} = Tempo.to_interval(RecurrenceSet.new!([dropped]))
      assert IntervalSet.map(set, &Tempo.metadata/1) == [%{name: "Anzac Day", type: :public}]
    end

    test "refuses an option it does not take, and a member that is not an expression" do
      assert_raise ArgumentError, fn ->
        RecurrenceSet.drop_when(~o"2026-04-25", falls_on: ~o"2026-04-25", to_next: ~o"1K")
      end

      assert_raise ArgumentError, fn -> RecurrenceSet.drop_when(~o"2026-04-25", :public) end

      assert_raise Tempo.ConversionError, fn ->
        RecurrenceSet.drop_when(~D[2026-04-25], falls_on: ~o"2026-04-25")
      end
    end

    # Kazakhstan's three days of Nauryz, each observed off a weekend: 21 March
    # 2026 is a Saturday, observed on Monday the 23rd, the third day's own date.
    test "with :matching, is kept where the one that starts with it holds other values" do
      nauryz =
        for day <- ["03-21", "03-22", "03-23"] do
          {:ok, rule} =
            DateRule.parse("#{day} and if saturday then next monday if sunday then next tuesday")

          Tempo.put_metadata(rule, %{name: "Nauryz"})
        end

      holidays = fn options ->
        nauryz
        |> Enum.with_index()
        |> Enum.map(fn {rule, index} ->
          RecurrenceSet.drop_when(
            rule,
            [falls_on: RecurrenceSet.new!(Enum.take(nauryz, index))] ++ options
          )
        end)
        |> RecurrenceSet.new!()
      end

      {:ok, matched} = Tempo.to_interval(holidays.(matching: [:substitute]), within: ~o"2026")

      assert IntervalSet.map(matched, &{Tempo.to_iso8601!(Interval.from(&1)), Tempo.metadata(&1)}) ==
               [
                 {"2026Y3M21D", %{name: "Nauryz"}},
                 {"2026Y3M22D", %{name: "Nauryz"}},
                 {"2026Y3M23D", %{name: "Nauryz", substitute: true}},
                 {"2026Y3M23D", %{name: "Nauryz"}},
                 {"2026Y3M24D", %{name: "Nauryz", substitute: true}}
               ]

      assert days(Tempo.to_interval(holidays.([]), within: ~o"2026")) ==
               ["2026Y3M21D", "2026Y3M22D", "2026Y3M23D", "2026Y3M24D"]
    end

    test "with :matching, is dropped where the one that starts with it holds the same values" do
      {:ok, observed} = DateRule.parse("04-25 and if saturday then next monday")
      anzac_day = Tempo.put_metadata(~o"R/../P1Y/FL4M25DN", %{name: "Anzac Day"})

      once =
        RecurrenceSet.drop_when(Tempo.put_metadata(observed, %{name: "Anzac Day"}),
          falls_on: RecurrenceSet.new!([anzac_day]),
          matching: [:substitute]
        )

      holidays = RecurrenceSet.new!([anzac_day, once])

      assert days(Tempo.to_interval(holidays, within: ~o"2028")) == ["2028Y4M25D"]
      assert days(Tempo.to_interval(holidays, within: ~o"2020")) == ["2020Y4M25D", "2020Y4M27D"]
    end

    test "with :matching, tells a substitute read in another calendar from a holiday's own day" do
      second_day = gregorian("chinese 01-0-02", %{name: "Chinese New Year"})

      substitute =
        gregorian("substitutes chinese 01-0-01 if Sunday then next Monday", %{substitute: true})

      kept =
        RecurrenceSet.drop_when(substitute,
          falls_on: RecurrenceSet.new!([second_day]),
          matching: [:substitute]
        )

      assert days(Tempo.to_interval(RecurrenceSet.new!([second_day, kept]), within: ~o"2023")) ==
               ["2023Y1M23D", "2023Y1M23D"]
    end

    test "with :matching, compares every key given, and a key neither holds is the same" do
      winner = Tempo.put_metadata(~o"2026-04-25", %{name: "Anzac Day", type: :public})

      dropped_by = fn metadata, keys ->
        member =
          RecurrenceSet.drop_when(Tempo.put_metadata(~o"2026-04-25", metadata),
            falls_on: winner,
            matching: keys
          )

        days(Tempo.to_interval(RecurrenceSet.new!([member]))) == []
      end

      assert dropped_by.(%{name: "Anzac Day", type: :public}, [:name, :type])
      assert dropped_by.(%{name: "Anzac Day", type: :public}, [:name, :absent])
      refute dropped_by.(%{name: "Anzac Day", type: :bank}, [:name, :type])
      refute dropped_by.(%{name: "Anzac Day", type: nil}, [:type])
      assert dropped_by.(%{name: "Anzac Day", type: :bank}, [])
    end

    test "with :matching, compares the metadata it is given and the metadata of a map it reads" do
      winner = Tempo.put_metadata(~o"2026-04-25", %{type: :public, substitute: true})

      dropped =
        RecurrenceSet.drop_when(~o"2026-04-25",
          falls_on: %{type: :public},
          matching: [:substitute],
          metadata: %{substitute: true}
        )

      kept =
        RecurrenceSet.drop_when(~o"2026-04-25",
          falls_on: %{type: :public},
          matching: [:substitute]
        )

      assert days(Tempo.to_interval(RecurrenceSet.new!([winner, dropped]))) == ["2026Y4M25D"]

      assert days(Tempo.to_interval(RecurrenceSet.new!([winner, kept]))) ==
               ["2026Y4M25D", "2026Y4M25D"]
    end

    test "refuses a :matching that is not a list" do
      assert_raise ArgumentError, ~r/:matching/, fn ->
        RecurrenceSet.drop_when(~o"2026-04-25", falls_on: ~o"2026-04-25", matching: :substitute)
      end
    end

    test "has no ISO 8601 text" do
      dropped = RecurrenceSet.drop_when(~o"2026-04-25", falls_on: ~o"2026-04-25")

      assert {:error, %Tempo.Iso8601EncodeError{reason: :conditions}} =
               Tempo.to_iso8601(RecurrenceSet.new!([dropped]))
    end
  end

  describe "a diary held against a set" do
    test "clashes where an appointment is a holiday, with no window" do
      {:ok, diary} =
        IntervalSet.new([
          Tempo.new!(year: 2026, month: 1, day: 1),
          Tempo.new!(year: 2026, month: 6, day: 15),
          Tempo.new!(year: 2026, month: 12, day: 25)
        ])

      holidays =
        RecurrenceSet.new!([
          named("R/../P1Y/FL12M25DN", "Christmas"),
          named("R/../P1Y/FL1M1DN", "New Year")
        ])

      {:ok, clashes} = Tempo.intersection(diary, holidays)
      assert days(clashes) == ["2026Y1M1D", "2026Y12M25D"]

      {:ok, named_clashes} = Tempo.intersection(holidays, diary)

      assert IntervalSet.map(named_clashes, &Tempo.metadata(&1)[:name]) == [
               "New Year",
               "Christmas"
             ]
    end
  end

  describe "filter/2" do
    test "keeps the members the function keeps, in order, with the set's metadata" do
      christmas =
        Tempo.put_metadata(Tempo.every!(~o"P1Y", select: [month: 12, day: 25]), %{
          name: "Christmas Day"
        })

      boxing_day =
        Tempo.put_metadata(Tempo.every!(~o"P1Y", select: [month: 12, day: 26]), %{
          name: "Boxing Day"
        })

      new_year =
        Tempo.put_metadata(Tempo.every!(~o"P1Y", select: [month: 1, day: 1]), %{
          name: "New Year's Day"
        })

      holidays =
        RecurrenceSet.new!([christmas, boxing_day, new_year], metadata: %{territory: :GB})

      kept = RecurrenceSet.filter(holidays, &(Tempo.metadata(&1).name != "Boxing Day"))

      assert RecurrenceSet.members(kept) == [christmas, new_year]
      assert Tempo.metadata(kept) == %{territory: :GB}
      assert [] = RecurrenceSet.members(RecurrenceSet.filter(holidays, fn _member -> false end))
    end

    test "a conditional member is given to the function as it is" do
      bridge =
        RecurrenceSet.keep_when(Tempo.every!(~o"P1Y", select: [month: 9, day: 22]),
          at: [~o"-P1D"],
          falls_on: %{type: :public}
        )

      holidays = RecurrenceSet.new!([Tempo.every!(~o"P1Y", select: [month: 9, day: 21]), bridge])
      conditionals = RecurrenceSet.filter(holidays, &(&1 == bridge))

      assert RecurrenceSet.members(conditionals) == [bridge]
    end
  end

  describe "a set of rules with no start beside rules with a domain" do
    # A territory's holidays: most every year, one in 2022 only. Asked of a
    # day, the rules with no start take the frame of the day.
    test "is asked of a day as one set" do
      holidays =
        RecurrenceSet.new!([
          RecurrenceSet.new!([
            Tempo.every!(~o"P1Y", select: [month: 1, day: 1]),
            Tempo.every!(~o"P1Y", select: [month: 1, day: 2])
          ]),
          Tempo.every!(~o"P1Y",
            from: IntervalSet.new!([Tempo.new!(year: 2022)]),
            select: [month: 9, day: 22]
          ),
          Tempo.every!(~o"P1Y", select: [month: 4, day: 25])
        ])

      for {day, holiday?} <- [
            {~o"2019-01-28", false},
            {~o"2019-01-01", true},
            {~o"2022-09-22", true},
            {~o"2023-09-22", false},
            {~o"2019-04-25", true}
          ] do
        assert Tempo.overlaps?(day, holidays, within: day) == holiday?, inspect(day)
      end
    end
  end
end
