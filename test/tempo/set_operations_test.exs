defmodule Tempo.SetOperationsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Tempo.Sigils

  # The set operations held to `Tempo.Matrix.Sets`, which works each answer
  # out on whole numbers apart from the code under test. Spans are built
  # between numbered points, the days of January 2026, each written as an
  # interval through its last day (law 9) and carrying the mark of the member
  # it is; an answer is read back as positions on the day scale. Every pair
  # of sets of up to two members between four points is run, and generated
  # sets of up to four members between nine.

  alias Tempo.Interval
  alias Tempo.IntervalSet
  alias Tempo.Matrix.Sets
  alias Tempo.Spans

  @day 86_400_000_000
  @epoch Tempo.Calendar.iso_days(Calendar.ISO, 2026, 1, 1)

  defp interval({from, to, id}) do
    Interval.new!(
      from: Tempo.new!(year: 2026, month: 1, day: from),
      to: Tempo.new!(year: 2026, month: 1, day: to - 1),
      metadata: %{id: id}
    )
  end

  defp set(spans) do
    {:ok, set} = IntervalSet.new(Enum.map(spans, &interval/1))
    set
  end

  # A member's positions as points of the line, with its mark.
  defp read(%Tempo{} = member) do
    {:ok, {start, stop}} = Spans.extent(member)
    {div(start, @day) - @epoch + 1, div(stop, @day) - @epoch + 1, member.metadata[:id]}
  end

  defp stretches(%Tempo{form: {:all, members}}) do
    members
    |> Enum.map(&read/1)
    |> Enum.map(fn {a, b, _} -> {a, b} end)
  end

  defp shown({:ok, set}) do
    inspect(set)
  end

  defp marked(%Tempo{form: {:all, members}}) do
    members
    |> Enum.map(&read/1)
    |> Enum.sort()
  end

  defp spans_between(points, count) do
    singles = for from <- 1..(points - 1), to <- (from + 1)..points, do: {from, to}

    for n <- 1..count, combo <- combinations(singles, n) do
      combo
      |> Enum.with_index(1)
      |> Enum.map(fn {{from, to}, id} -> {from, to, id} end)
    end
  end

  defp combinations(_list, 0) do
    [[]]
  end

  defp combinations([], _n) do
    []
  end

  defp combinations([head | tail], n) do
    Enum.map(combinations(tail, n - 1), &[head | &1]) ++ combinations(tail, n)
  end

  defp agree(a, b) do
    sa = set(a)
    sb = set(b)
    {:ok, intersection} = Tempo.intersection(sa, sb)
    {:ok, difference} = Tempo.difference(sa, sb)
    {:ok, symmetric} = Tempo.symmetric_difference(sa, sb)
    {:ok, union} = Tempo.union(sa, sb)
    {:ok, coalesced} = IntervalSet.coalesce(union)
    {:ok, overlapping} = Tempo.members_overlapping(sa, sb)
    {:ok, outside} = Tempo.members_outside(sa, sb)
    {:ok, within} = Tempo.members_within(sa, sb)

    assert stretches(intersection) == Sets.by_member(Sets.shared(a, b), a, b),
           "intersection of #{inspect(a)} and #{inspect(b)}"

    assert stretches(difference) == Sets.by_member(unmarked(Sets.difference(a, b)), a, b),
           "difference of #{inspect(a)} and #{inspect(b)}"

    assert stretches(symmetric) ==
             Sets.by_member(Sets.cover(Sets.symmetric_difference(a, b)), a, b),
           "symmetric difference of #{inspect(a)} and #{inspect(b)}"

    assert stretches(coalesced) == Sets.cover(a ++ b),
           "coalesced union of #{inspect(a)} and #{inspect(b)}"

    # A member both hold is one member of the union (decision 38).
    assert marked(union) == Enum.uniq(Enum.sort(a ++ b)),
           "union of #{inspect(a)} and #{inspect(b)}"

    assert marked(overlapping) == Enum.sort(Sets.members_overlapping(a, b)),
           "members overlapping of #{inspect(a)} and #{inspect(b)}"

    assert marked(outside) == Enum.sort(Sets.members_outside(a, b)),
           "members outside of #{inspect(a)} and #{inspect(b)}"

    assert marked(within) == Enum.sort(Sets.members_within(a, b)),
           "members within of #{inspect(a)} and #{inspect(b)}"

    assert Tempo.overlaps?(sa, sb) == match?([_ | _], Sets.shared(a, b))
    assert Tempo.within?(sa, sb) == Enum.empty?(Sets.difference(a, b))
    assert Tempo.equal?(sa, sb) == (Sets.cover(a) == Sets.cover(b))
  end

  # The model's difference keeps the marks of cut members; the operations' answers are compared as the time covered.
  defp unmarked(spans) do
    Sets.cover(spans)
  end

  test "every pair of sets of up to two members between four points agrees with the model" do
    sets = spans_between(4, 2)
    for a <- sets, b <- sets, do: agree(a, b)
  end

  property "generated sets of up to four members between nine points agree with the model" do
    span =
      gen(all(from <- integer(1..8), length <- integer(1..(9 - from)), do: {from, from + length}))

    spans =
      gen(
        all(
          list <- list_of(span, min_length: 1, max_length: 4),
          do:
            list
            |> Enum.with_index(1)
            |> Enum.map(fn {{f, t}, id} -> {f, t, id} end)
        )
      )

    check all(a <- spans, b <- spans, max_runs: 150) do
      agree(a, b)
    end
  end

  test "the laws hold on covered time" do
    [a, b, c] = Enum.map([[{1, 3, 1}, {5, 7, 2}], [{2, 6, 1}], [{4, 8, 1}, {8, 9, 2}]], &set/1)
    {:ok, ab} = Tempo.intersection(a, b)
    {:ok, ba} = Tempo.intersection(b, a)
    assert Tempo.equal?(ab, ba)
    {:ok, a_or_b} = Tempo.union(a, b)
    {:ok, left} = Tempo.union(a_or_b, c)
    {:ok, b_or_c} = Tempo.union(b, c)
    {:ok, right} = Tempo.union(a, b_or_c)
    assert Tempo.equal?(left, right)
    {:ok, nothing} = Tempo.difference(a, a)
    assert IntervalSet.count(nothing) == 0
    window = Tempo.from_iso8601!("2026-01-01/2026-01-09")
    {:ok, not_a} = Tempo.complement(a, within: window)
    {:ok, not_b} = Tempo.complement(b, within: window)
    {:ok, not_a_or_b} = Tempo.complement(a_or_b, within: window)
    {:ok, not_a_and_not_b} = Tempo.intersection(not_a, not_b)
    assert Tempo.equal?(not_a_or_b, not_a_and_not_b)
  end

  describe "a member both operands of a union hold" do
    # Decision 38: the same member, in span, form and metadata, is one
    # member of the union; members that differ in any of those are two.
    test "is one member" do
      june = Tempo.new!(year: 2026, month: 6)
      {:ok, july} = Tempo.new(year: 2026, month: 7)
      {:ok, june_and_july} = IntervalSet.new([june, july])

      assert {:ok, union} = Tempo.union(june, june)
      assert IntervalSet.count(union) == 1

      assert {:ok, union} = Tempo.union(june_and_july, june)
      assert IntervalSet.count(union) == 2
    end

    test "is two where their forms or their metadata differ" do
      june = Tempo.new!(year: 2026, month: 6)

      {:ok, days_of_june} =
        Interval.new(
          from: Tempo.new!(year: 2026, month: 6, day: 1),
          to: Tempo.new!(year: 2026, month: 6, day: 30)
        )

      {:ok, nine} = Tempo.new(year: 2026, month: 6, day: 15, hour: 9)

      assert {:ok, union} = Tempo.union(june, days_of_june)
      assert IntervalSet.count(union) == 2

      assert {:ok, union} =
               Tempo.union(%{nine | metadata: %{who: "Ann"}}, %{nine | metadata: %{who: "Bob"}})

      assert IntervalSet.count(union) == 2
    end

    test "is one member of a union with no end" do
      {:ok, mondays} =
        Tempo.every([week: 1],
          from: Tempo.new!(year: 2026, month: 6, day: 1),
          select: [day_of_week: 1]
        )

      {:ok, union} = Tempo.union(mondays, Tempo.new!(year: 2026, month: 6, day: 8))

      assert union
             |> Enum.take(3)
             |> Enum.map(&Interval.from/1) ==
               [
                 Tempo.new!(year: 2026, month: 6, day: 1),
                 Tempo.new!(year: 2026, month: 6, day: 8),
                 Tempo.new!(year: 2026, month: 6, day: 15)
               ]
    end
  end

  describe "Tempo.members_within/3" do
    test "keeps a member lying across members of the second that meet" do
      member = ~o"{2026-01-05/2026-01-12}"

      assert shown(
               Tempo.members_within(member, ~o"{2026-01-01/2026-01-08,2026-01-09/2026-01-20}")
             ) ==
               ~s(~o"{2026Y1M5D/12D}")

      assert shown(
               Tempo.members_within(member, ~o"{2026-01-01/2026-01-07,2026-01-09/2026-01-20}")
             ) ==
               ~s(~o"{}")
    end

    test "keeps each member's metadata" do
      {:ok, ann} = Interval.new(from: ~o"2026-01-05", to: ~o"2026-01-06", metadata: %{who: "Ann"})
      {:ok, within} = Tempo.members_within(ann, ~o"2026-01")
      assert IntervalSet.map(within, &Tempo.metadata/1) == [%{who: "Ann"}]
    end

    test "takes the occurrences of a recurrence with no end that lie within" do
      assert shown(Tempo.members_within(~o"R/2026-01-01/P1W", ~o"2026-01-05/2026-01-25")) ==
               ~s(~o"{2026Y1M8D/14D,2026Y1M15D/21D}")
    end

    test "keeps nothing within an empty set" do
      assert shown(Tempo.members_within(~o"2026-01", ~o"{}")) == ~s(~o"{}")
    end

    test "is an error for an option it does not take, a frame of its own and no expression" do
      assert {:error, %ArgumentError{}} = Tempo.members_within(~o"2026-01", ~o"2026", foo: 1)

      assert {:error, %Tempo.FrameError{}} =
               Tempo.members_within(~o"2026-01[Europe/Paris]", ~o"2026")

      assert {:error, %Tempo.ConversionError{}} = Tempo.members_within(:nope, ~o"2026")
    end
  end

  describe "a member with no year across the year's end" do
    # It is placed as two pieces, December's and January's, and judged by both.
    test "overlaps what either piece overlaps" do
      winter = ~o"{12M20D/1M5D,3M1D/3M5D}"
      assert shown(Tempo.members_overlapping(winter, ~o"1M1D/1M10D")) == ~s(~o"{12M20D/1M5D}")
      assert shown(Tempo.members_outside(winter, ~o"1M1D/1M10D")) == ~s(~o"{3M1D/5D}")
      assert shown(Tempo.members_in_exactly_one(~o"{12M20D/1M5D}", ~o"1M1D/1M10D")) == ~s(~o"{}")
    end

    test "is within what holds both pieces" do
      winter = ~o"{12M20D/1M5D,3M1D/3M5D}"
      assert shown(Tempo.members_within(winter, ~o"12M15D/1M10D")) == ~s(~o"{12M20D/1M5D}")
      assert shown(Tempo.members_within(winter, ~o"12M15D/12M31D")) == ~s(~o"{}")

      assert shown(Tempo.members_within(winter, ~o"{12M15D/12M31D,1M1D/1M10D}")) ==
               ~s(~o"{12M20D/1M5D}")
    end
  end

  # Decision 126: a member an operation leaves whole is handed back as it
  # was written, so these compare literally; a member it cuts is spans.
  describe "a member left whole" do
    setup do
      {:ok, weekdays} = Tempo.select(~o"2027-01-25/2027-01-29", ~o"{1..5}K")
      %{weekdays: weekdays}
    end

    test "is the member as written, by every operation", %{weekdays: weekdays} do
      monday = ~o"2027-01-25"
      tuesday = ~o"2027-01-26"

      for {operation, b} <- [
            difference: tuesday,
            members_outside: tuesday,
            intersection: ~o"2027-01",
            members_overlapping: ~o"2027-01-25T10",
            members_within: ~o"2027-01-25/2027-01-27",
            union: ~o"2027-02-01",
            symmetric_difference: tuesday,
            members_in_exactly_one: tuesday
          ] do
        {:ok, answer} = apply(Tempo, operation, [weekdays, b])
        [first | _] = IntervalSet.members(answer)

        assert first == monday, "#{operation}: #{inspect(first)}"
      end
    end

    test "writes and reads back as it is shown", %{weekdays: weekdays} do
      {:ok, business_days} = Tempo.difference(weekdays, ~o"2027-01-26")

      assert Tempo.to_iso8601(business_days) ==
               {:ok, "2027Y1M{25,27..29}D"}

      assert Tempo.from_iso8601!(Tempo.to_iso8601!(business_days)) == business_days
    end

    test "keeps its metadata, and takes the one the option names" do
      day = Tempo.put_metadata(~o"2027-01-25", %{term: 1})
      {:ok, set} = IntervalSet.new([day])

      assert Tempo.difference(set, ~o"2027-02") ==
               {:ok, ~o"{2027-01-25}" |> with_member_metadata(%{term: 1})}

      {:ok, merged} =
        Tempo.intersection(set, Tempo.put_metadata(~o"2027-01", %{month: 1}), metadata: :merge)

      assert IntervalSet.members(merged) ==
               [Tempo.put_metadata(~o"2027-01-25", %{term: 1, month: 1})]
    end

    test "a value of the second operand left whole is as written too" do
      assert Tempo.intersection(~o"2026", ~o"2026-06-15") == {:ok, ~o"{2026-06-15}"}
      assert Tempo.union(~o"2026-01", ~o"2026-03") == {:ok, ~o"2026Y{1,3}M"}
    end

    test "a member cut is spans" do
      {:ok, cut} = Tempo.difference(~o"2026-01", ~o"2026-01-15")

      assert Tempo.equal?(cut, ~o"{2026-01-01/2026-01-14,2026-01-16/2026-01-31}")
      assert Enum.all?(IntervalSet.members(cut), &match?(%Tempo{form: {:span, _, _}}, &1))

      {:ok, trimmed} = Tempo.intersection(~o"2026-06", ~o"2026-06-10/2026-07-10")
      assert Tempo.equal?(trimmed, ~o"2026-06-10/2026-06-30")
    end

    test "a written span left whole stays a span" do
      assert Tempo.difference(~o"2026-06-15/2026-06-15", ~o"2026-07") ==
               {:ok, ~o"{2026-06-15/2026-06-15}"}
    end

    test "is the member as written in a stream with no end" do
      {:ok, fifteenths} = Tempo.select(~o"2026-06-01/..", ~o"15D")
      {:ok, kept} = Tempo.difference(fifteenths, ~o"2026-07")

      assert Enum.take(kept, 2) == [~o"2026-06-15", ~o"2026-08-15"]
    end
  end

  defp with_member_metadata(%Tempo{form: {:all, [member]}} = set, metadata) do
    %{set | form: {:all, [Tempo.put_metadata(member, metadata)]}}
  end

  # On a cycle a span that runs through the cycle's end is cut in two for
  # the sweep and joined after it; two results that only meet at the
  # cycle's end, Sunday's and Monday's, stay two.
  describe "on a cycle" do
    test "the days of a week less some of them are the days left" do
      assert Tempo.difference(~o"{1..7}K", ~o"{5,6}K") == {:ok, ~o"{1..4,7}K"}
      assert Tempo.difference(~o"{1..7}K", ~o"{3}K") == {:ok, ~o"{1,2,4..7}K"}
      assert Tempo.union(~o"7K", ~o"1K") == {:ok, ~o"{1,7}K"}
    end

    test "a span through the cycle's end is still one span" do
      assert Tempo.union(~o"12M/2M", ~o"6M") == {:ok, ~o"{6M,12M/2M}"}
      assert Tempo.intersection(~o"12M/2M", ~o"11M/1M") == {:ok, ~o"{12M/1M}"}
      assert Tempo.union(~o"T22H/T2H", ~o"T1H/T3H") == {:ok, ~o"{T1H/T3H,T22H/T2H}"}
    end
  end

  # Decision 129: a result whose members are each a whole entry of one
  # operand's value with a list is that value with its list narrowed, as a
  # span cut is the span with its ends moved.
  describe "a value with a list" do
    test "less some of its entries is the value with the rest" do
      assert Tempo.difference(~o"2026Y{1..12}M", ~o"2026Y{6,7}M") ==
               {:ok, ~o"2026Y{1..5,8..12}M"}

      assert Tempo.members_outside(~o"2026Y{1..4}M", ~o"2026-02-10") == {:ok, ~o"2026Y{1,3,4}M"}
    end

    test "is the working week, less the weekend" do
      assert Tempo.difference!(~o"{1..7}K", Tempo.weekends!(:SA)) == Tempo.workdays!(:SA)
      assert Tempo.difference!(~o"{1..7}K", Tempo.weekends!(:AU)) == Tempo.workdays!(:AU)
    end

    test "is the value of either operand whose entries the answer holds" do
      assert Tempo.intersection(~o"2026", ~o"2026Y{1,3}M") == {:ok, ~o"2026Y{1,3}M"}
      assert Tempo.union(~o"{1..3}K", ~o"2K") == {:ok, ~o"{1..3}K"}
    end

    test "keeps its written list when every entry is kept" do
      assert Tempo.union(~o"{1,2,3}K", ~o"2K") == {:ok, ~o"{1,2,3}K"}
    end

    test "is a set where the answer holds a member unlike the others, or a piece of one" do
      assert Tempo.union(~o"{1..3}K", ~o"5KT9H") == {:ok, ~o"{1K,2K,3K,5KT9H}"}
      assert Tempo.union(~o"{1..3}K", ~o"6K/7K") == {:ok, ~o"{1K,2K,3K,6K/7K}"}

      {:ok, cut} = Tempo.difference(~o"2026Y{1..3}M", ~o"2026-02-10")
      assert [_, _, _, _] = IntervalSet.members(cut)
    end
  end

  # Decision 134: an answer whose members are values alike in all but one
  # unit is one value with a list in that unit.
  describe "values alike in all but one unit" do
    test "are one value with a list in it" do
      assert Tempo.union(~o"2026-06", ~o"2026-08") == {:ok, ~o"2026Y{6,8}M"}
      assert Tempo.union(~o"2026", ~o"2028") == {:ok, ~o"{2026,2028}Y"}
      assert Tempo.union(~o"2026-06", ~o"2027-06") == {:ok, ~o"{2026,2027}Y6M"}
      assert Tempo.union(~o"T09", ~o"T17") == {:ok, ~o"T{9,17}H"}

      assert Tempo.union(~o"2026-06[Europe/Paris]", ~o"2026-08[Europe/Paris]") ==
               {:ok, ~o"2026Y{6,8}M[Europe/Paris]"}
    end

    test "write a run of three or more as a range" do
      assert Tempo.union(~o"{2026-06-15,2026-06-17}", ~o"2026-06-16") ==
               {:ok, ~o"2026Y6M{15..17}D"}

      assert Tempo.union(~o"{1K,2K,3K}", ~o"{4K,5K}") == {:ok, Tempo.workdays!(:AU)}
    end

    test "are so for every set operation" do
      months = ~o"{2026-06,2026-08,2026-10}"

      assert Tempo.intersection(months, ~o"2026") == {:ok, ~o"2026Y{6,8,10}M"}
      assert Tempo.difference(months, ~o"2026-08") == {:ok, ~o"2026Y{6,10}M"}
      assert Tempo.symmetric_difference(~o"{1..3}K", ~o"{2..5}K") == {:ok, ~o"{1,4,5}K"}
      assert Tempo.complement(~o"{2,4,6}K", within: ~o"{1..7}K") == {:ok, ~o"{1,3,5,7}K"}

      assert Tempo.members_overlapping(months, ~o"2026-07/2026-12") ==
               {:ok, ~o"2026Y{8,10}M"}
    end

    test "cover the time the set did" do
      {:ok, gathered} = Tempo.union(~o"2026-06", ~o"2026-08")

      assert Tempo.equal?(gathered, ~o"{2026-06,2026-08}")
      assert Tempo.members(gathered) == {:ok, [~o"2026-06", ~o"2026-08"]}
    end

    test "stay a set when they differ in more than one unit, in form or in metadata" do
      assert Tempo.union(~o"2026-06-15", ~o"2026-08-20") ==
               {:ok, ~o"{2026-06-15,2026-08-20}"}

      assert Tempo.union(~o"2026-06", ~o"2026-06-20") == {:ok, ~o"{2026-06,2026-06-20}"}

      june = Tempo.put_metadata(~o"2026-06", %{name: "June"})
      august = Tempo.put_metadata(~o"2026-08", %{name: "August"})
      {:ok, set} = Tempo.union(june, august)

      assert IntervalSet.members(set) == [june, august]
    end

    test "are not gathered in a set the caller builds" do
      assert IntervalSet.new!([~o"2026-06", ~o"2026-08"]) == ~o"{2026-06,2026-08}"
    end
  end

  # Decision 130: the two ends of a span an operation cuts are written to
  # one resolution, the coarser of the operands' ends there where both read
  # back in it, else the finer.
  describe "a span an operation cuts" do
    test "is written with both ends at one resolution" do
      assert Tempo.difference(~o"2026-01", ~o"2026-01-15") ==
               {:ok, ~o"{2026Y1M1D/14D,2026Y1M16D/31D}"}

      assert Tempo.difference(~o"2026", ~o"2026-06") == {:ok, ~o"{2026Y1M/5M,2026Y7M/12M}"}
      assert Tempo.complement(~o"{6,7}K", within: ~o"2026-W06") == {:ok, ~o"{2026Y6W1K/5K}"}
    end

    test "is written to the coarser resolution where both ends read back in it" do
      assert Tempo.difference(~o"2026-06-15T15/T17", ~o"2026-06-15T16:00/T17") ==
               {:ok, ~o"{2026Y6M15DT15H/T16H}"}
    end

    test "with a clock end is written to the clock, its end a boundary" do
      assert Tempo.difference(~o"2026-06-15", ~o"2026-06-15T12/T13") ==
               {:ok, ~o"{2026Y6M15DT0H/T12H,2026Y6M15DT13H/16DT0H}"}
    end

    test "between a month and a week is written to the day" do
      assert Tempo.difference(~o"2026-06", ~o"2026-W25") ==
               {:ok, ~o"{2026Y6M1D/14D,2026Y6M22D/30D}"}
    end

    test "cut by a window is written so too" do
      assert Tempo.to_interval(~o"6M", within: ~o"2026-06-10/2026-07-05") ==
               {:ok, ~o"2026Y6M10D/30D"}

      assert Tempo.to_interval(~o"2026-06/..", within: ~o"2026-06-01T00/2026-06-03T00") ==
               {:ok, ~o"2026Y6M1DT0H/3DT0H"}
    end

    test "at a part of a second keeps its precision" do
      assert Tempo.difference(~o"2026-06-15", ~o"2026-06-15T10:30:45.5") ==
               {:ok, ~o"{2026Y6M15DT0H0M0.0S/T10H30M45.5S,2026Y6M15DT10H30M45.6S/16DT0H0M0.0S}"}
    end

    test "is the same time as before, read back from its text" do
      for {a, b} <- [
            {~o"2026-01", ~o"2026-01-15"},
            {~o"2026", ~o"2026-06-15T10:30:45.123456"},
            {~o"2026-06[Europe/Paris]", ~o"2026-06-15T12/T13[Europe/Paris]"},
            {~o"2026-06-15T09/T17", ~o"2026-06-15T12:30/T13"}
          ] do
        {:ok, answer} = Tempo.difference(a, b)
        assert Tempo.equal?(Tempo.from_iso8601!(Tempo.to_iso8601!(answer)), answer)
        assert Tempo.equal?(Tempo.union!(answer, b), a)
      end
    end
  end
end
