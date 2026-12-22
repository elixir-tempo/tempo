defmodule Tempo.PlacingTest do
  use ExUnit.Case, async: true

  # One value placed on another with `Tempo.at/2` and `Tempo.on/2`: an
  # interval end by end, a selection after the units it selects in.

  import Tempo.Sigils

  alias Tempo.Interval

  # Values of every unit, to be placed on one another.
  @placed [
    ~o"10M",
    ~o"5D",
    ~o"10M5D",
    ~o"11M",
    ~o"T09",
    ~o"T09:30",
    ~o"T30M",
    ~o"1K",
    ~o"25W",
    ~o"25W1K",
    ~o"166O",
    ~o"2q",
    ~o"25M",
    ~o"1h",
    ~o"{1,15}D",
    ~o"L1K1IN",
    ~o"L(easter)eN",
    ~o"10ML1K1IN",
    ~o"T09[Europe/Paris]",
    ~o"T09Z",
    ~o"X*Y10M",
    ~o"202J",
    ~o"2026",
    ~o"2026-10",
    ~o"2026-10-05",
    ~o"2026-W25",
    ~o"2026Y2q",
    ~o"2026-10-05T09",
    ~o"2026-06-15[Asia/Tokyo]"
  ]

  # Windows of every date unit, and what is asked for in each.
  @windows [
    ~o"2026",
    ~o"2026Y2q",
    ~o"2026Y1h",
    ~o"2026-06",
    ~o"2026-06-15",
    ~o"2026-W25",
    ~o"2026Y25W1K",
    ~o"2026Y166O",
    ~o"2026-25",
    ~o"2026-05-10/2026-06-20",
    ~o"2026-06-15T09/2026-06-15T17",
    ~o"2027-04[u-fw=sun]",
    ~o"2027Y2q[u-fw=sun]",
    ~o"2026Y2q[Europe/Paris]",
    ~o"2026-05-10/2026-08-20",
    ~o"2025-12/2026-01",
    ~o"{2026Y2q,2026Y4q}",
    ~o"{2026-W24,2026-W26}"
  ]

  @asked [
    ~o"2q",
    ~o"1h",
    ~o"1G4MU",
    ~o"25M",
    ~o"28M",
    ~o"6M",
    ~o"{4,6}M",
    ~o"25W",
    ~o"15D",
    ~o"{1,15}D",
    ~o"-1D",
    ~o"1K",
    ~o"166O",
    ~o"T10H",
    ~o"15DT10H",
    ~o"6M15D",
    ~o"25W1K",
    ~o"2q15D",
    ~o"2q1M"
  ]

  describe "an interval" do
    test "is placed end by end" do
      assert Tempo.on(~o"4M2D/4M16D", ~o"2027") == {:ok, ~o"2027-04-02/2027-04-16"}
      assert Tempo.on(~o"2027", ~o"4M2D/4M16D") == {:ok, ~o"2027-04-02/2027-04-16"}
      assert Tempo.on(~o"T09/T17", ~o"2026-06-15") == {:ok, ~o"2026-06-15T09/2026-06-15T17"}
      assert Tempo.at(~o"2026-06-15", ~o"T09/T17") == {:ok, ~o"2026-06-15T09/2026-06-15T17"}
    end

    test "an open end, or one a duration gives, stays as it is" do
      assert Tempo.on(~o"4M2D/..", ~o"2027") == {:ok, ~o"2027-04-02/.."}
      assert Tempo.on(~o"4M2D/P14D", ~o"2027") == {:ok, ~o"2027-04-02/P14D"}
    end

    test "placed, must still start before it ends, on dates the year has" do
      assert {:error, %Tempo.IntervalEndpointsError{}} = Tempo.on(~o"12M20D/1M5D", ~o"2027")
      assert {:error, %Tempo.InvalidDateError{}} = Tempo.on(~o"2M29D/3M2D", ~o"2026")
    end
  end

  describe "a selection" do
    test "follows the units it selects in, with nothing filled beside it" do
      assert Tempo.on(~o"4ML1K1IN", ~o"2027") == {:ok, ~o"2027Y4ML1K1IN"}
      assert Tempo.on(~o"L(easter)eN", ~o"2027") == {:ok, ~o"2027YL(easter)eN"}
      assert Tempo.at(~o"2027Y4ML1K1IN", ~o"T09") == {:ok, ~o"2027Y4ML1K1INT9H"}
    end

    test "placed, names what it selects there" do
      {:ok, first_monday} = Tempo.on(~o"4ML1K1IN", ~o"2027")
      assert Tempo.members(first_monday) == {:ok, [~o"2027-04-05"]}

      {:ok, easter} = Tempo.on(~o"L(easter)eN", ~o"2027")
      assert Tempo.members(easter) == {:ok, [~o"2027-03-28"]}

      {:ok, at_nine} = Tempo.at(~o"2027Y4ML1K1IN", ~o"T09")
      assert Tempo.members(at_nine) == {:ok, [~o"2027-04-05T09"]}
    end
  end

  describe "a value with no year in a :within window" do
    test "is placed in a window that is one value" do
      assert Tempo.members(~o"6M", within: ~o"2026") == {:ok, [~o"2026-06"]}
    end

    test "is placed on each period of a window that is a span" do
      assert Tempo.members(~o"6M", within: ~o"2026/2027") == {:ok, [~o"2026-06", ~o"2027-06"]}

      assert Tempo.members(~o"5K", within: ~o"2026-06-01/2026-06-14") ==
               {:ok, [~o"2026-06-05", ~o"2026-06-12"]}
    end
  end

  describe "an interval with no year in a :within window" do
    # Decision 72: from each start the window holds, to the next reading of
    # its end.
    test "is placed from each start the window holds, to the next reading of its end" do
      assert Tempo.to_interval(~o"T22/T02", within: ~o"2026-06-01/2026-06-02") ==
               {:ok, ~o"{2026-06-01T22/2026-06-02T02,2026-06-02T22/2026-06-03T02}"}

      assert Tempo.to_interval(~o"5K/2K", within: ~o"2026-06-01/2026-06-14") ==
               {:ok, ~o"{2026-06-05/2026-06-09,2026-06-12/2026-06-16}"}
    end

    test "runs on through the cycle's end into the next" do
      assert Tempo.to_interval(~o"12M/2M", within: ~o"2026") == {:ok, ~o"2026-12/2027-02"}
    end

    test "is placed in a window that is one value" do
      assert Tempo.to_interval(~o"6M1D/6M5D", within: ~o"2026") ==
               {:ok, ~o"2026-06-01/2026-06-05"}

      assert Tempo.members(~o"T22/T02", within: ~o"2026-06-01") ==
               {:ok, [~o"2026-06-01T22/2026-06-02T02"]}
    end

    test "is not placed by a window with no year" do
      assert Tempo.to_interval(~o"T22/T02", within: ~o"6M") == {:ok, ~o"T22/T02"}
    end
  end

  describe "two values placed on one another" do
    # Decision 160: either order gives one answer, and nothing is dropped.
    test "give one answer in either order" do
      assert Tempo.at(~o"10M", ~o"5D") == {:ok, ~o"10M5D"}
      assert Tempo.at(~o"5D", ~o"10M") == {:ok, ~o"10M5D"}
      assert Tempo.at(~o"T09", ~o"5D") == {:ok, ~o"5DT9H"}
      assert Tempo.at(~o"T09", ~o"10M5D") == {:ok, ~o"10M5DT9H"}
      assert Tempo.at(~o"1K", ~o"25W") == {:ok, ~o"25W1K"}
      assert Tempo.at(~o"L1K1IN", ~o"10M") == {:ok, ~o"10ML1K1IN"}
      assert Tempo.at(~o"T09", ~o"L1K1IN") == {:ok, ~o"L1K1INT9H"}

      for a <- @placed, b <- @placed do
        assert outcome(Tempo.at(a, b)) == outcome(Tempo.at(b, a)),
               "#{inspect(a)} and #{inspect(b)}"
      end
    end

    test "keep every unit either names" do
      for a <- @placed, b <- @placed, {:ok, placed} <- [Tempo.at(a, b)] do
        for %Tempo{form: {:value, units}} <- [a, b], {unit, held} <- units, held != :any do
          assert {unit, held} in elem(placed.form, 1),
                 "#{inspect(a)} and #{inspect(b)} lost the #{unit}"
        end
      end
    end

    test "write a unit both name once where they agree on it" do
      assert Tempo.at(~o"10M", ~o"10M5D") == {:ok, ~o"10M5D"}
      assert Tempo.at(~o"2026-10-05T09", ~o"10M") == {:ok, ~o"2026-10-05T09"}
      assert Tempo.at(~o"2026-10-05/2026-10-09", ~o"10M") == {:ok, ~o"2026-10-05/2026-10-09"}
      assert Tempo.at(~o"T09", ~o"T09:30") == {:ok, ~o"T09:30"}
    end

    test "are an error where both name a unit, a zone or a shift and differ" do
      for {a, b, named} <- [
            {~o"10M5D", ~o"11M", :month},
            {~o"2026-10-05", ~o"11M", :month},
            {~o"2026-10-05T09", ~o"T10", :hour},
            {~o"10M/11M", ~o"10M", :month},
            {~o"{10M,12M}", ~o"2026-10", :month},
            {~o"2026-06-15[Asia/Tokyo]", ~o"T09[Europe/Paris]", :zone},
            {~o"T09Z", ~o"T09:30+02:00", :shift},
            {~o"10M[u-ca=hebrew]", ~o"10M5D", :calendar}
          ] do
        assert {:error, %Tempo.FrameError{reason: {:both_name, ^named}} = error} = Tempo.at(a, b)
        assert Exception.message(error) =~ "both name the #{named}"
        assert {:error, %Tempo.FrameError{reason: {:both_name, ^named}}} = Tempo.at(b, a)
      end
    end

    test "are an error where they name a date two ways" do
      for {a, b} <- [
            {~o"5D", ~o"25W"},
            {~o"10M5D", ~o"2026-W25"},
            {~o"2026-W25", ~o"10M"},
            {~o"2026-02", ~o"2q"},
            {~o"2026-02", ~o"1h"},
            {~o"10M5D", ~o"10ML1K1IN"}
          ] do
        assert {:error, %Tempo.FrameError{reason: :two_ways} = error} = Tempo.at(a, b)
        assert Exception.message(error) =~ "two ways"
      end
    end

    test "keep a unit written with a gap above it as it is said" do
      assert Tempo.at(~o"2026YT9H", ~o"10M") == {:ok, ~o"2026Y10MT9H"}
      assert Tempo.at(~o"2026Y5D", ~o"10M") == {:ok, ~o"2026-10-05"}
    end

    test "keep a group, and a qualification of either" do
      assert Tempo.at(~o"2026Y1h", ~o"T09") == {:ok, ~o"2026Y1G6MUT9H"}
      assert Tempo.at(~o"2026Y1h", ~o"2M") == {:ok, ~o"2026Y1G6MU2M"}
      assert Tempo.at(~o"2026-10", ~o"5D?") == {:ok, ~o"2026Y10M5?D"}
    end

    test "are an error, not a raise, in a decade with no year named" do
      assert {:error, %Tempo.ConversionError{reason: :needs_a_year}} =
               Tempo.at(~o"202J", ~o"10M")
    end

    test "give an interval, a set and a recurrence the calendar and zone of their parts" do
      time = ~o"T09[Europe/Paris]"

      for dated <- [
            ~o"5786Y1M1D/5D[u-ca=hebrew]",
            ~o"{5786Y1M1D,5786Y1M5D}[u-ca=hebrew]",
            ~o"R/5786Y1M1D/P1M[u-ca=hebrew]"
          ] do
        assert {:ok, placed} = Tempo.at(dated, time)
        assert placed.calendar == Calendrical.Hebrew
        assert placed == Tempo.on!(dated, time)
        assert placed == Tempo.from_iso8601!(Tempo.to_iso8601!(placed))
      end
    end
  end

  # What an answer is, or which error: its two values are named as given.
  defp outcome({:ok, placed}) do
    placed
  end

  defp outcome({:error, error}) do
    {error.__struct__, Map.get(error, :reason)}
  end

  describe "what cannot be placed" do
    test "is an error, not a raise" do
      assert {:error, %Tempo.ConversionError{reason: :selection}} =
               Tempo.on(~o"L1K1IN", ~o"L(easter)eN")

      assert {:error, %Tempo.FrameError{}} = Tempo.on(~o"4M2D/4M16D", ~o"2027/2028")
      assert {:error, %Tempo.FrameError{}} = Tempo.on(~o"2026-04-02/2026-04-16", ~o"2027")

      for value <- [nil, "", :"", 42] do
        assert {:error, %Tempo.ConversionError{reason: :not_an_expression}} =
                 Tempo.on(value, ~o"2027")

        assert {:error, %Tempo.ConversionError{reason: :not_an_expression}} =
                 Tempo.at(~o"2027", value)
      end
    end
  end

  # Decision 151: one with no year ends at the first reading of its end after
  # its start.
  describe "the end of an interval with no year in a :within window" do
    test "is after its start, once round where the two are the same" do
      for {interval, window, expected} <- [
            {~o"T09/T09", ~o"2026-06-15", ~o"2026-06-15T09/2026-06-16T09"},
            {~o"T09:30/T09", ~o"2026-06-15", ~o"2026-06-15T09:30/2026-06-16T09"},
            {~o"T00/T24", ~o"2026-06-15", ~o"2026-06-15T00/2026-06-16T00"},
            {~o"T23/T24", ~o"2026-06-15", ~o"2026-06-15T23/2026-06-16T00"},
            {~o"1KT9H/1KT9H", ~o"2026-06-15", ~o"2026-06-15T09/2026-06-22T09"},
            {~o"5DT9H/5DT9H", ~o"2026-06", ~o"2026-06-05T09/2026-07-05T09"},
            {~o"25D/5D", ~o"2026-06", ~o"2026-06-25/2026-07-05"},
            {~o"30D/29D", ~o"2026-01", ~o"2026-01-30/2026-03-29"},
            {~o"3M1D/2M29D", ~o"2026", ~o"2026-03-01/2028-02-29"}
          ] do
        assert_placed(interval, window, [expected])
      end
    end

    test "is where a shift lands it when the clock skips it" do
      assert_placed(~o"T22/T02:30", ~o"2026-03-28[Europe/Paris]", [
        ~o"2026-03-28T22/2026-03-29T03:30[Europe/Paris]"
      ])
    end

    test "is in the window's calendar and zone" do
      assert Tempo.to_interval(~o"T09/T10", within: ~o"2026-06-15[Europe/Paris]") ==
               {:ok, ~o"2026-06-15T09/2026-06-15T10[Europe/Paris]"}

      assert Tempo.to_interval(~o"25D/5D", within: ~o"5786Y7M[u-ca=hebrew]") ==
               {:ok, ~o"5786Y7M25D/5786Y8M5D[u-ca=hebrew]"}
    end
  end

  describe "a length before an end with no year in a :within window" do
    test "is placed by its end, where the window holds its start" do
      for {interval, window, expected} <- [
            {~o"PT3H/T09", ~o"2026-06-15", [~o"2026-06-15T06/2026-06-15T09"]},
            {~o"PT12H/T09", ~o"2026-06-15/2026-06-16",
             [~o"2026-06-15T21/2026-06-16T09", ~o"2026-06-16T21/2026-06-17T09"]},
            {~o"PT90M/T01", ~o"2026-06-15", [~o"2026-06-15T23:30/2026-06-16T01"]},
            {~o"PT24H/T09", ~o"2026-06-15", [~o"2026-06-15T09/2026-06-16T09"]},
            {~o"PT25H/T09", ~o"2026-06-15", [~o"2026-06-15T08/2026-06-16T09"]},
            {~o"P2D/T09", ~o"2026-06-15", [~o"2026-06-15T09/2026-06-17T09"]},
            {~o"P7D/1K", ~o"2026-06-01/2026-06-14",
             [~o"2026-06-02/2026-06-08", ~o"2026-06-09/2026-06-15"]},
            {~o"P1M/6M", ~o"2026", [~o"2026-06"]},
            {~o"PT12H/T09", ~o"2026-03-28[Europe/Paris]",
             [~o"2026-03-28T20/2026-03-29T09[Europe/Paris]"]}
          ] do
        assert_placed(interval, window, expected)
      end
    end

    test "is refused in a window with an open end, as two readings are" do
      for interval <- [~o"PT12H/T09", ~o"T21/T09"] do
        assert {:error, %Tempo.ConversionError{reason: :open}} =
                 Tempo.to_interval(interval, within: ~o"2026-06-15/..")
      end
    end
  end

  # `to_interval/2` places it, and `select/2` picks it, at the same spans.
  defp assert_placed(interval, window, expected) do
    for {:ok, placed} <- [
          Tempo.to_interval(interval, within: window),
          Tempo.select(window, interval)
        ] do
      {:ok, members} = Tempo.members(placed)
      assert {interval, length(members)} == {interval, length(expected)}

      for {member, span} <- Enum.zip(members, expected) do
        assert {interval, member, Tempo.equal?(member, span)} == {interval, member, true}
      end
    end
  end

  # Decision 152: what a window places is in the window's calendar and zone,
  # and so is the set of it.
  describe "a set placed by a :within window" do
    test "is written, and reads back" do
      for window <- [
            ~o"2026-06-15/2026-06-16[Europe/Paris]",
            ~o"{2026-06-15,2026-06-17}[Europe/Paris]",
            ~o"2026-06-15T00+02:00/2026-06-17T00+02:00",
            ~o"5786Y7M1D/5786Y7M2D[u-ca=hebrew]",
            ~o"5786Y7M1D/5786Y7M2D[Asia/Jerusalem][u-ca=hebrew]"
          ],
          expression <- [
            ~o"T09",
            ~o"T09/T10",
            ~o"PT1H/T10",
            ~o"T{9,11}H",
            ~o"{T09,T11/T12}",
            ~o"R/../P1D/FLT9HN"
          ] do
        placed = Tempo.to_interval!(expression, within: window)
        assert {expression, {:ok, placed}} == {expression, read_back(placed)}
      end
    end

    test "is at the window's own times of day" do
      paris = ~o"2026-06-15/2026-06-16[Europe/Paris]"
      nine = ~o"{2026-06-15T09,2026-06-16T09}[Europe/Paris]"

      for expression <- [~o"T09", ~o"T09/T10", ~o"R/../P1D/FLT9HN"] do
        assert Tempo.equal?(Tempo.to_interval!(expression, within: paris), nine)
        assert Tempo.equal?(Tempo.intersection!(paris, expression), nine)
        assert Tempo.equal?(Tempo.intersection!(expression, expression, within: paris), nine)
        assert Tempo.equal?(Tempo.select!(paris, expression), nine)
      end

      shifted =
        Tempo.to_interval!(~o"T09/T10", within: ~o"2026-06-15T00+02:00/2026-06-17T00+02:00")

      assert Tempo.equal?(shifted, ~o"{2026-06-15T09+02:00,2026-06-16T09+02:00}")
    end

    test "leaves out a reading the clock skips" do
      spring = ~o"2026-03-29[Europe/Paris]"

      for skipped <- [~o"T02:30", ~o"T02", ~o"T02:15/T02:45"] do
        assert {:ok, placed} = Tempo.to_interval(skipped, within: spring)
        assert Tempo.members(placed) == {:ok, []}
      end
    end

    # Decision 153: the hour that passes is taken, and not left free.
    test "places what the clock shows of an interval that starts at one" do
      spring = ~o"2026-03-29[Europe/Paris]"
      upkeep = ~o"T02:30/T04"

      assert {:ok, taken} = Tempo.intersection(spring, upkeep)
      assert Tempo.equal?(taken, ~o"2026-03-29T03/T04[Europe/Paris]")

      assert {:ok, free} = Tempo.difference(spring, upkeep)

      assert Tempo.equal?(
               free,
               ~o"{2026-03-29T00/2026-03-29T03,2026-03-29T04/2026-03-30T00}[Europe/Paris]"
             )

      assert {:ok, nights} = Tempo.to_interval(upkeep, within: ~o"2026[Europe/Paris]")
      assert {:ok, members} = Tempo.members(nights)
      assert Tempo.count(~o"2026", :day) == {:ok, length(members)}
      assert members == Enum.sort(members, Tempo)
    end

    test "places one by the window that holds where the clock comes back" do
      upkeep = ~o"T02:30/T04"
      after_it = ~o"2026-03-29T03/T05[Europe/Paris]"

      assert Tempo.equal?(
               Tempo.to_interval!(upkeep, within: after_it),
               ~o"2026-03-29T03/T04[Europe/Paris]"
             )

      before_it = ~o"2026-03-29T00/T01[Europe/Paris]"
      assert Tempo.members(Tempo.to_interval!(upkeep, within: before_it)) == {:ok, []}
    end
  end

  describe "a zoned window beside dates with no zone" do
    test "is read as its clock shows" do
      new_york = ~o"2026-06-15[America/New_York]"

      for dated <- [~o"R/2026-06-01/P1D", ~o"{2026-06-14,2026-06-15,2026-06-16}"] do
        assert Tempo.to_interval(dated, within: new_york) == {:ok, ~o"{2026-06-15/2026-06-15}"}
      end

      assert Tempo.to_interval(~o"{T09,2026-06-15}", within: new_york) ==
               {:ok, ~o"{2026-06-15/2026-06-15,2026-06-15T09/T10}"}
    end

    test "is on another line in a set operation" do
      for floating <- [~o"2026-06-15", ~o"{T09,2026-06-15}", ~o"R/2026-06-15/P1D"] do
        assert {:error, %Tempo.FrameError{reason: :floating_and_zoned}} =
                 Tempo.intersection(~o"2026-06-15[Europe/Paris]", floating)
      end

      assert {:error, %Tempo.FrameError{reason: :floating_and_zoned}} =
               Tempo.intersection(~o"R/../P1D/FLT9HN[Europe/Paris]", ~o"2026-06-15")
    end
  end

  describe "a value with no year in a quarter, a week or a season (decision 158)" do
    test "is each one there, not a part counted from the window's start" do
      for {asked, window, named} <- [
            {~o"15D", ~o"2026Y2q", ~o"{2026-04-15,2026-05-15,2026-06-15}"},
            {~o"6M", ~o"2026Y2q", ~o"2026-06"},
            {~o"25W", ~o"2026Y2q", ~o"2026-W25"},
            {~o"15D", ~o"2026-W25", ~o"2026-06-15"},
            {~o"15D", ~o"2026Y25W1K", ~o"2026-06-15"},
            {~o"4M", ~o"2026-25", ~o"2026-04"},
            {~o"6M", ~o"2026-25", ~o"2026-06-01/2026-06-20"}
          ] do
        assert same_time?(Tempo.to_interval!(asked, within: window), named)
        assert same_time?(Tempo.intersection!(window, asked), named)
      end
    end

    test "is that part where it is written as one value (decision 136)" do
      assert same_time?(~o"2026Y2q15D", ~o"2026-04-15")
      assert same_time?(Tempo.to_interval!(~o"2q15D", within: ~o"2026"), ~o"2026-04-15")
    end

    test "is taken from the window by a difference" do
      assert same_time?(Tempo.difference!(~o"2026Y2q", ~o"5M"), ~o"{2026-04,2026-06}")
    end
  end

  describe "a day of the week in a window whose weeks begin on another day" do
    test "is the day it is in its own weeks (decision 122)" do
      for window <- [
            ~o"2027-04[u-fw=sun]",
            ~o"2027Y2q[u-fw=sun]",
            ~o"5786-04[u-ca=hebrew]",
            ~o"5786Y2q[u-ca=hebrew]"
          ] do
        assert ["Monday"] == weekdays(Tempo.to_interval!(~o"1K", within: window))
        assert ["Monday"] == weekdays(Tempo.intersection!(window, ~o"1K"))
        assert ["Monday"] == weekdays(Tempo.select!(window, ~o"1K"))
      end

      assert ["Sunday"] == weekdays(Tempo.to_interval!(~o"1K[u-fw=sun]", within: ~o"2027-04"))
    end

    test "is that day in a recurrence or a selection placed there" do
      for monday <- [~o"R/../P1W/FL1KN", ~o"L1K1IN"],
          window <- [~o"5786-04[u-ca=hebrew]", ~o"5786Y2q[u-ca=hebrew]"] do
        assert ["Monday"] == weekdays(Tempo.to_interval!(monday, within: window))
      end
    end
  end

  # What a value with no year names in a window is what a selection finds in
  # the years about it, cut to the window; a selection in the window is
  # those that are whole there; and a set operation takes the same time. The
  # weeks asked of one whole month are that month's, and not the year's.
  describe "a window, a selection and a set operation" do
    test "name the same time for the same value" do
      for window <- @windows, asked <- @asked do
        {:ok, about} = Tempo.select(looked_in(window, asked), asked)
        {:ok, expected} = Tempo.intersection(about, window)
        {:ok, placed} = Tempo.to_interval(asked, within: window)
        {:ok, met} = Tempo.intersection(window, asked)
        {:ok, less} = Tempo.difference(window, asked)
        {:ok, selected} = Tempo.select(window, asked)
        named = "#{inspect(asked)} in #{inspect(window)}"

        assert same_time?(placed, expected), "the window differs: #{named}"
        assert same_time?(met, expected), "the intersection differs: #{named}"
        assert same_time?(Tempo.union!(met, less), window), "the difference differs: #{named}"
        assert Tempo.empty?(Tempo.difference!(selected, about)), "selected more: #{named}"
      end
    end
  end

  defp same_time?(a, b) do
    Tempo.empty?(Tempo.symmetric_difference!(a, b))
  end

  defp looked_in(window, asked) do
    if Tempo.resolution(window) == :month and asked in [~o"25W", ~o"25W1K"] do
      window
    else
      years_about(window)
    end
  end

  defp years_about(%Tempo{calendar: calendar, zone: zone}) do
    years = Interval.new!(from: Tempo.new!(year: 2025), to: Tempo.new!(year: 2028))
    %{years | calendar: calendar, zone: zone}
  end

  defp weekdays(days) do
    days
    |> Tempo.members!()
    |> Enum.map(&Calendar.strftime(Tempo.to_date!(Tempo.to_calendar!(&1, Calendar.ISO)), "%A"))
    |> Enum.uniq()
  end

  defp read_back(expression) do
    with {:ok, text} <- Tempo.to_iso8601(expression), do: Tempo.from_iso8601(text)
  end
end
