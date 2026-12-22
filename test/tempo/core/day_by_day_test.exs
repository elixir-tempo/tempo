defmodule Tempo.DayByDayTest do
  use ExUnit.Case, async: true

  import Tempo.Sigils

  alias Tempo.DayByDay
  alias Tempo.Duration
  alias Tempo.Placed
  alias Tempo.Select
  alias Tempo.Spans

  @rules [
    [second: 0],
    [minute: 0],
    [minute: [0, 30]],
    [hour: Enum.to_list(1..5), second: 0],
    [month: 3, minute: 0],
    [month: [2, 3], day: [29, 30], minute: 0],
    [day: -1, minute: 0],
    [day_of_week: 7, minute: 0],
    [month: 3, day_of_week: 7, minute: 30],
    [minute: 0, instance: 1],
    [minute: 0, instance: [2, -1]],
    [minute: 0, instance: -3],
    [month: 2, day: 30, minute: 0]
  ]

  # A month and a week need more times a day than a year to be picked by day.
  @every_five Enum.to_list(0..55//5)

  @periods [
    {:year, ~o"2026"},
    {:year, ~o"2026[Europe/Paris]"},
    {:month, ~o"2026-03[Europe/Paris]"},
    {:month, ~o"2026-10[Europe/Paris]"},
    {:month, ~o"2026-02"},
    {:week, ~o"2026-W13[Europe/Paris]"},
    {:week, ~o"2026-W09"}
  ]

  defp for_unit(parts, :year) do
    parts
  end

  defp for_unit(parts, _month_or_week) do
    Enum.map(parts, fn
      {:minute, _held} -> {:minute, @every_five}
      part -> part
    end)
  end

  defp place(value) do
    {:ok, extent} = Spans.extent(value)
    [Placed.new(value, extent)]
  end

  defp by_day(parts, unit, period, begins \\ 0, options \\ []) do
    parts
    |> DayByDay.compile(unit)
    |> DayByDay.picked(period, begins, &place/1, options)
    |> Enum.map(& &1.span)
  end

  describe "picked/5" do
    test "picks what the engine picks in the period as a whole" do
      # A year of minutes is the engine's slowest; hours of a year are enough of it.
      for {unit, period} <- @periods,
          parts <- @rules,
          not (unit == :year and parts == [second: 0]) do
        parts = for_unit(parts, unit)
        {:ok, picked} = Select.in_period(period, parts, [])

        assert Enum.map(by_day(parts, unit, period), &inspect/1) == Enum.map(picked, &inspect/1),
               "#{inspect(parts)} in #{inspect(period)}"
      end
    end

    test "opens a window from each time" do
      rule = [selection: [day: 15, second: 0], window: Duration.new!(minute: 90)]
      {:ok, picked} = Select.in_period(~o"2026-03", rule, [])
      assert by_day(rule, :month, ~o"2026-03") == picked
    end

    test "makes the times of a day as they are asked for" do
      plan = DayByDay.compile([second: 0], :year)
      test = self()

      place = fn value ->
        send(test, :placed)
        place(value)
      end

      assert [_, _] = plan |> DayByDay.picked(~o"2026", 0, place, []) |> Enum.take(2)
      {:messages, placed} = Process.info(self(), :messages)
      assert length(placed) <= 2 * 1440
    end

    test "is an empty list where no day of the period is named" do
      plan = DayByDay.compile([month: 2, day: 30, minute: 0], :year)
      assert DayByDay.picked(plan, ~o"2026", 0, &place/1, []) == []
    end

    test "leaves out what ends by where a window begins" do
      {:ok, {march, _}} = Spans.extent(~o"2026-03")

      assert by_day([minute: 0], :year, ~o"2026", 0, unseen: march) ==
               by_day([minute: 0], :year, ~o"2026", march)
    end
  end

  describe "a recurrence at every minute of its years" do
    # It took seconds for each year; the timeout is far past what it takes.
    @describetag timeout: 20_000

    test "gives its first, its last and a window's without the rest" do
      first = ~o"R6/2026-01-05/P1Y/FLT0SN"

      assert first |> Enum.take(2) |> Enum.map(&inspect/1) ==
               [~s|~o"2026Y1M5DT0H0M0S"|, ~s|~o"2026Y1M5DT0H1M0S"|]

      last = ~o"R6/2026-01-05/P1Y/FLT0S-1IN"
      assert last |> Enum.take(1) |> Enum.map(&inspect/1) == [~s|~o"2026Y12M31DT23H59M0S"|]

      {:ok, day} = Tempo.members(~o"R/2026-01-05/P1Y/FLT0SN", within: ~o"2026-12-30")
      assert Enum.count(day) == 1440
    end
  end

  describe "compile/2" do
    test "leaves few times, other parts and finer cadences to the engine" do
      refute DayByDay.compile([hour: 9], :year)
      refute DayByDay.compile([day: 1], :year)
      refute DayByDay.compile([minute: 0], :month)
      refute DayByDay.compile([minute: @every_five], nil)
      refute DayByDay.compile([day_of_year: 60, minute: 0], :year)
      refute DayByDay.compile([minute: 0, roll: :nearest], :year)
      refute DayByDay.compile([minute: 0, instance: [2..-1//1]], :year)
      refute DayByDay.compile([minute: 0], :day)
    end
  end
end
