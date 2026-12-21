defmodule Tempo.InspectTest do
  use ExUnit.Case, async: true

  # `inspect/1` shows an expression as the sigil that reads it, and a span of
  # exactly one period, the one its start makes as an interval, as that
  # period where a value reads in its place: as the whole expression and as
  # a member of a set (decision 115). `Tempo.to_iso8601/1` writes every span
  # in full, so stored text reads back as the span.

  import Tempo.Sigils

  alias Tempo.IntervalSet
  alias Tempo.RecurrenceSet

  defp shown(value) do
    {:ok, span} = Tempo.to_interval(value)
    inspect(span)
  end

  describe "a span of one period" do
    test "is shown as the period, for each unit" do
      assert shown(~o"2026") == ~s|~o"2026Y"|
      assert shown(~o"2026-06") == ~s|~o"2026Y6M"|
      assert shown(~o"2026-W25") == ~s|~o"2026Y25W"|
      assert shown(~o"2026-06-15") == ~s|~o"2026Y6M15D"|
      assert shown(~o"2026-06-15T10") == ~s|~o"2026Y6M15DT10H"|
      assert shown(~o"2026-06-15T23") == ~s|~o"2026Y6M15DT23H"|
      assert shown(~o"2026-06-15T10:30") == ~s|~o"2026Y6M15DT10H30M"|
      assert shown(~o"2026-06-15T10:30:45") == ~s|~o"2026Y6M15DT10H30M45S"|
    end

    test "keeps its zone and its calendar in the suffix" do
      assert shown(~o"2026-06-15T10[Europe/Paris]") == ~s|~o"2026Y6M15DT10H[Europe/Paris]"|
      assert shown(~o"5786-03-01[u-ca=hebrew]") == ~s|~o"5786Y3M1D[u-ca=hebrew]"|
    end

    test "is shown the same when read from text" do
      assert inspect(~o"2026-06-15/2026-06-15") == ~s|~o"2026Y6M15D"|
      assert inspect(~o"2026-06-15T10/T11") == ~s|~o"2026Y6M15DT10H"|
    end

    test "is shown as the period in a set" do
      {:ok, days} = Tempo.to_interval(~o"R/2026-12-25/P1Y/FL12M25DN", within: ~o"2026/2027")
      assert inspect(days) == ~s|~o"{2026Y12M25D,2027Y12M25D}"|

      {:ok, set} = IntervalSet.new([~o"2026-06-15/2026-06-15", ~o"2026-06-17/2026-06-18"])
      assert inspect(set) == ~s|~o"{2026Y6M15D,2026Y6M17D/18D}"|
    end

    test "is written in full by to_iso8601/1, and reads back as the span" do
      {:ok, span} = Tempo.to_interval(~o"2026-12-25")
      assert Tempo.to_iso8601(span) == {:ok, "2026Y12M25D/2026Y12M25D"}
      assert Tempo.from_iso8601(Tempo.to_iso8601!(span)) == {:ok, span}

      {:ok, days} = Tempo.to_interval(~o"R/2026-12-25/P1Y/FL12M25DN", within: ~o"2026/2027")
      assert Tempo.to_iso8601!(days) == "{2026Y12M25D/2026Y12M25D,2027Y12M25D/2027Y12M25D}"
    end

    test "is shown as the value it reads back as, which is the span again as an interval" do
      {:ok, span} = Tempo.to_interval(~o"2026-12-25")

      assert inspect(span) == inspect(~o"2026-12-25")
      assert Tempo.to_interval(~o"2026-12-25") == {:ok, span}
      assert Tempo.relation(~o"2026-12-25", span) == :equals
    end
  end

  describe "a span shown in full" do
    test "is one of more than one period" do
      assert inspect(~o"2026-06-15/2026-06-16") == ~s|~o"2026Y6M15D/16D"|
      assert inspect(~o"2026-06-15T09/T17") == ~s|~o"2026Y6M15DT9H/T17H"|
      assert inspect(~o"2026-06/2026-07") == ~s|~o"2026Y6M/7M"|
    end

    test "is one whose ends are not the period its start makes" do
      assert inspect(~o"2026-06-01/2026-06-30") == ~s|~o"2026Y6M1D/30D"|
      assert inspect(~o"2026-06-15T10:00/T11:00") == ~s|~o"2026Y6M15DT10H0M/T11H0M"|
    end

    test "is the interval of a recurrence, which a period cannot be" do
      {:ok, rule} = Tempo.from_iso8601("R/2023-09-03/2023-09-03")
      assert inspect(rule) == ~s|~o"R/2023Y9M3D/2023Y9M3D"|
    end

    test "is one over an hour the zone's clock skips, which the reader refuses as a value" do
      {:ok, selected} = Tempo.select(~o"2024-03-10[America/New_York]", ~o"T02/T04")
      assert inspect(selected) == ~s|~o"{2024Y3M10DT2H/T4H}[America/New_York]"|
    end

    test "is one whose ends are qualified differently" do
      assert inspect(~o"2026?/2026") == ~s|~o"2026Y?/2026Y"|
    end
  end

  # A conditional member has no text, so it is shown as the call that
  # builds it, and a set holding one as `Tempo.RecurrenceSet.new!/1`; each
  # reads back as the value shown (decision 128).
  describe "a conditional member" do
    setup do
      carnival =
        RecurrenceSet.drop_when(~o"R/../P1Y/FLL(easter)eN/P-49D1K1IN",
          falls_on: ~o"{R/../P1Y/FLL(easter)eN/P-48D2K1IN}",
          matching: [:substitute]
        )

      %{carnival: carnival}
    end

    test "is shown as the call that builds it", %{carnival: carnival} do
      assert inspect(carnival) ==
               ~s|Tempo.RecurrenceSet.drop_when(~o"R/../P1Y/FLL(easter)eN/P-49D1K1IN", | <>
                 ~s|falls_on: ~o"{R/../P1Y/FLL(easter)eN/P-48D2K1IN}", matching: [:substitute])|

      assert inspect(RecurrenceSet.keep_when(~o"R/../P1Y/FL12M25DN", falls_on: %{name: "Eve"})) ==
               ~s|Tempo.RecurrenceSet.keep_when(~o"R/../P1Y/FL12M25DN", falls_on: %{name: "Eve"})|
    end

    test "in a set, shows the set as the call that builds it", %{carnival: carnival} do
      set = RecurrenceSet.new!([~o"R/../P1Y/FL1M1DN", carnival])

      assert inspect(set) ==
               ~s|Tempo.RecurrenceSet.new!([~o"R/../P1Y/FL1M1DN", | <> inspect(carnival) <> "])"

      assert read_back(set) == set
    end

    test "with exclusions, shows them as the option", %{carnival: carnival} do
      {:ok, set} = IntervalSet.new([carnival], except: [~o"2027"])

      assert inspect(set) ==
               "Tempo.RecurrenceSet.new!([" <> inspect(carnival) <> ~s|], except: [~o"2027Y"])|

      assert read_back(set) == set
    end

    test "a rule read in another calendar is shown as the conversion" do
      christmas = Tempo.to_calendar!(~o"R/../P1Y/FL12M25DN", Calendrical.Hebrew)

      assert inspect(christmas) ==
               ~s|Tempo.to_calendar!(~o"R/../P1Y/FL12M25DN", Calendrical.Hebrew)|

      assert read_back(christmas) == christmas
    end
  end

  defp read_back(value) do
    {read, _binding} = Code.eval_string("import Tempo.Sigils\n" <> inspect(value))
    read
  end
end
