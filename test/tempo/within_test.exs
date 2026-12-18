defmodule Tempo.WithinTest do
  use ExUnit.Case, async: true

  # The `:within` window: a singular expression bounds a search by its
  # extent; a plural one by the stretch of its members, keeping what lies
  # within one of them (decision 118).

  import Tempo.Sigils

  alias Tempo.IntervalSet
  alias Tempo.RecurrenceSet

  @christmas ~o"R/../P1Y/FL12M25DN"

  defp shown({:ok, expression}) do
    inspect(expression)
  end

  defp years({:ok, set}) do
    IntervalSet.map(set, &Tempo.year/1)
  end

  describe "a plural window" do
    test "of a range of years is the years from its first through its last" do
      assert years(Tempo.to_interval(@christmas, within: ~o"{2026..2030}Y")) ==
               [2026, 2027, 2028, 2029, 2030]

      assert Tempo.to_interval(@christmas, within: ~o"{2026..2030}Y") ==
               Tempo.to_interval(@christmas, within: ~o"2026/2030")
    end

    test "with gaps keeps what lies within one of its members" do
      assert years(Tempo.to_interval(@christmas, within: ~o"{2026,2028}Y")) == [2026, 2028]
      assert years(Tempo.to_interval(@christmas, within: ~o"{2026Y,2028Y}")) == [2026, 2028]
      assert years(Tempo.to_interval(@christmas, within: ~o"{2026Y12M,2028Y1M}")) == [2026]
    end

    test "keeps an occurrence that overlaps one of its members" do
      {:ok, spans} = Tempo.to_interval(~o"R5/2026-12-25/P1Y", within: ~o"{2026,2028}Y")
      assert IntervalSet.count(spans) == 3
    end

    test "bounds a recurrence with a count, a dated set and a recurrence set" do
      assert years(Tempo.to_interval(~o"R5/2026-12-25/P1Y/FL12M25DN", within: ~o"{2026,2028}Y")) ==
               [2026, 2028]

      dated = ~o"{2026-12-25,2027-12-25,2029-12-25}"
      assert years(Tempo.to_interval(dated, within: ~o"{2026,2028..2029}Y")) == [2026, 2029]

      holidays = RecurrenceSet.new!([@christmas, ~o"R/../P1Y/FL1M1DN"])

      assert shown(Tempo.to_interval(holidays, within: ~o"{2026,2028}Y")) ==
               ~s|~o"{2026Y1M1D,2026Y12M25D,2028Y1M1D,2028Y12M25D}"|
    end

    test "places a value with no year on each of its members" do
      assert years(Tempo.to_interval(~o"12M25D", within: ~o"{2026,2028}Y")) == [2026, 2028]
    end

    test "is taken by every function that takes a window" do
      window = ~o"{2026,2028}Y"

      assert {:ok, members} = Tempo.members(@christmas, within: window)
      assert inspect(members) == ~s|[~o"2026Y12M25D", ~o"2028Y12M25D"]|

      assert Tempo.count(@christmas, :day, within: window) == {:ok, 2}

      assert shown(Tempo.intersection(@christmas, ~o"R/../P1Y/FL12MN", within: window)) ==
               ~s|~o"{2026Y12M25D,2028Y12M25D}"|

      assert shown(Tempo.select(~o"R/../P1Y/FL12MN", ~o"25D", within: window)) ==
               ~s|~o"{2026Y12M25D,2028Y12M25D}"|
    end

    test "of floating values bounds a zoned recurrence on its clock" do
      zoned = ~o"R/../P1Y/FL12M25DT10HN[Europe/Paris]"

      assert shown(Tempo.to_interval(zoned, within: ~o"{2026,2028}Y")) ==
               ~s|~o"{2026Y12M25DT10H,2028Y12M25DT10H}[Europe/Paris]"|
    end
  end

  describe "a window refused" do
    test "with no members is named" do
      assert {:error, %Tempo.ConversionError{value: ~o"{}", reason: :empty_window}} =
               Tempo.to_interval(@christmas, within: ~o"{}")

      assert {:error, %Tempo.ConversionError{reason: :empty_window}} =
               Tempo.intersection(@christmas, ~o"R/../P1Y/FL12MN", within: ~o"{}")
    end

    test "with no end is named, not the expression it bounds" do
      assert {:error, %Tempo.ConversionError{value: @christmas, reason: :unbounded_window}} =
               Tempo.to_interval(~o"2026-12-25", within: @christmas)

      window = ~o"{2026Y,R/../P1Y/FL1M1DN}"

      assert {:error, %Tempo.ConversionError{value: ^window, reason: :unbounded_window}} =
               Tempo.to_interval(@christmas, within: window)
    end
  end
end
