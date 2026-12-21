defmodule Tempo.WorkdaysTest do
  use ExUnit.Case, async: true
  import Tempo.Sigils

  alias Tempo.IntervalSet
  alias Tempo.RecurrenceSet

  # Good Friday, Easter Monday and Anzac Day, with the additional day for
  # Anzac Day 2027, which fell on a Sunday. Easter 2027 is 28 March.
  defp holidays do
    RecurrenceSet.new!([
      Tempo.every!(~o"P1Y",
        select: [selection: [event: "easter"], window: ~o"-P7D", day_of_week: 5, instance: -1]
      ),
      Tempo.every!(~o"P1Y",
        select: [selection: [event: "easter"], window: ~o"P2D", day_of_week: 1, instance: 1]
      ),
      Tempo.every!(~o"P1Y", select: [month: 4, day: 25]),
      ~o"2027-04-26"
    ])
  end

  defp school_days do
    [except: holidays()]
  end

  defp days(set) do
    IntervalSet.members(set)
  end

  # The weekdays, Monday to Friday, from one date through another, as `Date` has them.
  defp weekdays(first, last) do
    Date.range(first, last)
    |> Enum.filter(&(Date.day_of_week(&1) <= 5))
    |> Enum.map(&Tempo.from_elixir!/1)
  end

  describe "workdays/1 and weekends/1" do
    test "are the territory's days of the week, as selectors" do
      assert Tempo.workdays(:AU) == {:ok, ~o"{1..5}K"}
      assert Tempo.workdays(:SA) == {:ok, ~o"{1..4,7}K"}
      assert Tempo.workdays(:IN) == {:ok, ~o"{1..6}K"}
      assert Tempo.weekends(:AU) == {:ok, ~o"{6,7}K"}
      assert Tempo.weekends(:SA) == {:ok, ~o"{5,6}K"}
      assert Tempo.workdays!(:BR) == ~o"{1..5}K"
      assert Tempo.weekends!(:BR) == ~o"{6,7}K"
    end

    test "a territory that names none is an error" do
      for territory <- [:"", "", 42, "not a territory"] do
        assert {:error, %ArgumentError{}} = Tempo.workdays(territory)
        assert {:error, %ArgumentError{}} = Tempo.weekends(territory)
      end

      assert_raise ArgumentError, fn -> Tempo.workdays!("not a territory") end
      assert_raise ArgumentError, fn -> Tempo.weekends!("not a territory") end
    end
  end

  describe "a working week" do
    test "is a territory, its workdays, or days of the week written" do
      for working_week <- [:AU, Tempo.workdays(:AU), Tempo.workdays!(:AU), ~o"{1..5}K"] do
        assert Tempo.next_workday(~o"2027-04-23", working_week) == {:ok, ~o"2027-04-26"}
      end
    end

    test "written, its weekend is the days of the week it leaves out" do
      four_days = ~o"{1..4}K"

      refute Tempo.workday?(~o"2026-06-19", four_days)
      assert Tempo.weekend?(~o"2026-06-19", four_days)
      assert Tempo.next_workday(~o"2026-06-18", four_days) == {:ok, ~o"2026-06-22"}
      assert Tempo.count_workdays(~o"2026-06", four_days) == {:ok, 18}
    end

    test "written in weeks that begin on Sunday, means its own days" do
      sundays = ~o"1K[u-fw=sun]"

      assert Tempo.workday?(~o"2026-06-14", sundays)
      assert Tempo.next_workday(~o"2026-06-14", sundays) == {:ok, ~o"2026-06-21"}
    end

    test "of no known shape is an error" do
      for working_week <- [~o"2026-06", ~o"12M25D", ~o"P1D"] do
        assert {:error, %ArgumentError{}} = Tempo.next_workday(~o"2026-06-15", working_week)
      end
    end

    test "days off that are not a Tempo value, or an option a function does not take, are errors" do
      assert {:error, %ArgumentError{}} =
               Tempo.next_workday(~o"2026-06-15", :AU, except: "Christmas")

      assert {:error, %ArgumentError{}} =
               Tempo.add_workdays(~o"2026-06-15", 1, :AU, holidays: holidays())

      assert {:error, %ArgumentError{}} =
               Tempo.count_workdays(~o"2026-06", :AU, roll: :following)

      assert {:error, %ArgumentError{}} = Tempo.roll_to_workday(~o"2026-06-13", :AU, except: 1)
      assert_raise ArgumentError, fn -> Tempo.workday?(~o"2026-06-15", :AU, holidays: []) end
    end
  end

  describe "the workday functions step over the days off" do
    test "the next and previous workday" do
      # The Anzac Day additional day is Monday 26 April 2027.
      assert Tempo.next_workday(~o"2027-04-23", :AU, school_days()) == {:ok, ~o"2027-04-27"}
      assert Tempo.next_workday(~o"2027-04-23", :AU) == {:ok, ~o"2027-04-26"}

      # The last workday before Easter is the Thursday.
      assert Tempo.previous_workday(~o"2027-03-28", :AU, school_days()) == {:ok, ~o"2027-03-25"}
    end

    test "adding workdays crosses the Easter weekend both ways" do
      assert Tempo.add_workdays(~o"2027-03-25", 1, :AU, school_days()) == {:ok, ~o"2027-03-30"}
      assert Tempo.add_workdays(~o"2027-03-30", -1, :AU, school_days()) == {:ok, ~o"2027-03-25"}
      assert Tempo.add_workdays(~o"2027-03-25", 0, :AU, school_days()) == {:ok, ~o"2027-03-25"}
    end

    test "the nearest workday to Good Friday is the Thursday" do
      assert Tempo.nearest_workday(~o"2027-03-26", :AU, school_days()) == {:ok, ~o"2027-03-25"}
      assert Tempo.nearest_workday(~o"2027-03-25", :AU, school_days()) == {:ok, ~o"2027-03-25"}
    end

    test "the nearest workday to a day in a long break is the break's nearer end" do
      # Four weeks off, Monday 5 April to Sunday 2 May 2027.
      break = [except: ~o"2027-04-05/2027-05-02"]

      assert Tempo.nearest_workday(~o"2027-04-18", :AU, break) == {:ok, ~o"2027-05-03"}
      assert Tempo.nearest_workday(~o"2027-04-14", :AU, break) == {:ok, ~o"2027-04-02"}
    end

    test "workday? and weekend?" do
      refute Tempo.workday?(~o"2027-04-26", :AU, school_days())
      assert Tempo.workday?(~o"2027-04-26", :AU)
      assert Tempo.workday?(~o"2027-04-27", :AU, school_days())
      assert Tempo.weekend?(~o"2027-04-24", :AU)
      refute Tempo.weekend?(~o"2027-04-26", :AU)
    end

    test "workday? and weekend? raise what they cannot answer, as predicates do" do
      assert_raise Tempo.ConversionError, fn -> Tempo.workday?(~o"2026-06", :US) end
      assert_raise Tempo.ConversionError, fn -> Tempo.weekend?(~o"2026-06", :US) end
      assert_raise Tempo.ConversionError, fn -> Tempo.workday?(nil, :US) end
      assert_raise ArgumentError, fn -> Tempo.weekend?(~o"2026-06-15", "nowhere") end
    end

    test "counting a span's workdays leaves the days off out" do
      # Term 2 of 2027, Tuesday 27 April to Friday 2 July: nine weeks and four
      # days, with no day off this set holds (King's Birthday is not in it).
      term = ~o"2027-04-27/2027-07-02"

      expected =
        Enum.count(Date.range(~D[2027-04-27], ~D[2027-07-02]), &(Date.day_of_week(&1) <= 5))

      assert Tempo.count_workdays(term, :AU, school_days()) == {:ok, expected}
      assert expected == 49

      assert Tempo.count_workdays(~o"2026-06", :AU, except: ~o"2026-06-08") == {:ok, 21}
    end

    test "days off with no end in the direction walked are an error, not a hang" do
      endless = [except: ~o"2027-04-24/.."]

      assert {:error, %Tempo.ConversionError{reason: :open}} =
               Tempo.next_workday(~o"2027-04-23", :AU, endless)

      assert {:error, %Tempo.ConversionError{reason: :open}} =
               Tempo.add_workdays(~o"2027-04-22", 2, :AU, endless)

      # Walked back, the days off end, and the Thursday is a workday.
      assert Tempo.previous_workday(~o"2027-04-28", :AU, endless) == {:ok, ~o"2027-04-23"}
      assert Tempo.nearest_workday(~o"2027-04-28", :AU, endless) == {:ok, ~o"2027-04-23"}

      # An open start is endless walked back.
      before = [except: ~o"../2027-04-23"]

      assert {:error, %Tempo.ConversionError{reason: :open}} =
               Tempo.previous_workday(~o"2027-04-27", :AU, before)
    end

    test "days off with an end, however long, end" do
      years = [except: ~o"2027-04-24/2030-12-31"]
      assert Tempo.next_workday(~o"2027-04-23", :AU, years) == {:ok, ~o"2031-01-01"}
    end
  end

  describe "select/3 with workdays, less the days off" do
    test "a bounded span keeps each workday no day off falls on" do
      {:ok, weekdays} = Tempo.select(~o"2027-04-19/2027-04-30", Tempo.workdays(:AU))
      {:ok, set} = Tempo.difference(weekdays, holidays())

      expected =
        Date.range(~D[2027-04-19], ~D[2027-04-30])
        |> Enum.filter(&(Date.day_of_week(&1) <= 5))
        |> Enum.reject(&(&1 == ~D[2027-04-26]))
        |> Enum.map(&{:ok, &1})

      assert Enum.map(days(set), &Tempo.to_date/1) == expected
    end

    test "counts what count_workdays/3 counts" do
      term = ~o"2027-04-27/2027-07-02"
      {:ok, weekdays} = Tempo.select(term, Tempo.workdays(:AU))
      {:ok, set} = Tempo.difference(weekdays, holidays())

      assert Tempo.count_workdays(term, :AU, school_days()) == {:ok, IntervalSet.count(set)}
    end

    test "an open-ended span is a stream the days off are filtered from" do
      {:ok, weekdays} = Tempo.select(~o"2027-04-23/..", Tempo.workdays(:AU))
      school_days = Stream.filter(weekdays, &Tempo.workday?(&1, :AU, school_days()))

      assert Enum.take(school_days, 3) == [~o"2027-04-23", ~o"2027-04-27", ~o"2027-04-28"]
    end

    test "an open-ended span goes on after days off with an end" do
      year_off = [except: ~o"2027-04-28/2028-04-27"]
      {:ok, weekdays} = Tempo.select(~o"2027-04-23/..", Tempo.workdays(:AU))
      set = Stream.filter(weekdays, &Tempo.workday?(&1, :AU, year_off))

      assert Enum.take(set, 6) ==
               weekdays(~D[2027-04-23], ~D[2027-04-27]) ++
                 weekdays(~D[2028-04-28], ~D[2028-05-02])
    end

    test "days off a recurrence with no end leaves none to step to" do
      # Its repetitions follow one another: a year from 25 December, then
      # the next.
      assert {:error, %Tempo.ConversionError{reason: :open}} =
               Tempo.next_workday(~o"2026-12-24", :US, except: ~o"R/2026-12-25/P1Y")
    end
  end

  # Decision 127: what 2.11 wrote still runs. Called through `deprecated/2`,
  # so the deprecation warning stays out of this build.
  describe "the deprecated workdays/2" do
    test "holds the days off, and goes where a territory does" do
      {:ok, workdays} = deprecated(:workdays, [:AU, [except: holidays()]])

      assert Tempo.next_workday(~o"2027-04-23", workdays) == {:ok, ~o"2027-04-27"}
      refute Tempo.workday?(~o"2027-04-26", workdays)
      assert Tempo.count_workdays(~o"2027-04-27/2027-07-02", workdays) == {:ok, 49}

      {:ok, set} = Tempo.select(~o"2027-04-19/2027-04-30", workdays)
      refute ~o"2027-04-26" in IntervalSet.members(set)
      assert ~o"2027-04-27" in IntervalSet.members(set)
    end

    test "an open-ended selection ends where days off with no end begin" do
      endless = deprecated(:workdays!, [:AU, [except: ~o"2027-04-28/.."]])
      {:ok, set} = Tempo.select(~o"2027-04-23/..", endless)

      assert Enum.take(set, 6) == weekdays(~D[2027-04-23], ~D[2027-04-27])
    end

    test "an option it does not take is an error" do
      assert {:error, %ArgumentError{}} = deprecated(:workdays, [:AU, [holidays: []]])
      assert_raise ArgumentError, fn -> deprecated(:workdays!, [:AU, [holidays: []]]) end
    end
  end

  defp deprecated(function, arguments) do
    apply(Tempo, function, arguments)
  end

  # The working week is the week less the weekend: the set algebra gives the
  # days `workdays/1` gives, for a weekend at the week's end or across it.
  describe "the week less the weekend" do
    test "selects the days workdays/1 selects" do
      for territory <- [:AU, :SA, :IN, :IL, :AE, :BR] do
        working_week = Tempo.difference!(~o"{1..7}K", Tempo.weekends!(territory))

        assert Tempo.select(~o"2026-02", working_week) ==
                 Tempo.select(~o"2026-02", Tempo.workdays!(territory)),
               inspect(territory)
      end
    end
  end

  describe "the raising forms" do
    test "answer alone, at every arity the function has" do
      friday = ~o"2026-06-19"

      assert Tempo.next_workday!(friday, :AU) == ~o"2026-06-22"
      assert Tempo.previous_workday!(~o"2026-06-22", :AU) == friday
      assert Tempo.add_workdays!(friday, 1, :AU) == ~o"2026-06-22"
      assert Tempo.count_workdays!(~o"2026-02", :SA) == 20

      for {function, arity} <- [
            next_workday!: 1,
            previous_workday!: 1,
            nearest_workday!: 1,
            roll_to_workday!: 1,
            count_workdays!: 1,
            add_workdays!: 2
          ] do
        assert function_exported?(Tempo, function, arity)
      end
    end

    test "raise the error the function returns" do
      assert_raise Tempo.ConversionError, fn -> Tempo.next_workday!(~o"P1D", :AU) end
    end
  end
end
