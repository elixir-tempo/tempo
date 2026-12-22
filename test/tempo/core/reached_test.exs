defmodule Tempo.ReachedTest do
  use ExUnit.Case, async: true

  import Tempo.Sigils

  alias Tempo.Duration
  alias Tempo.Interval
  alias Tempo.Reached

  @week 7 * 86_400

  # Whether any period of a cadence begins in a reading the parts name,
  # found by stepping through every place the cadence comes to in a week.
  defp stepped?(parts, seconds, offset) do
    0
    |> Stream.iterate(&(&1 + seconds))
    |> Stream.take(div(@week, Integer.gcd(seconds, @week)))
    |> Enum.any?(fn elapsed -> named?(parts, Integer.mod(elapsed + offset, @week)) end)
  end

  defp named?(parts, second) do
    place = [
      day_of_week: div(second, 86_400) + 1,
      hour: second |> rem(86_400) |> div(3600),
      minute: second |> rem(3600) |> div(60)
    ]

    Enum.all?(parts, fn {unit, value} -> place[unit] == value end)
  end

  describe "any?/3" do
    test "agrees with stepping through every place an interval comes to" do
      parts = [
        [minute: 15],
        [hour: 3],
        [hour: 3, minute: 15],
        [day_of_week: 2],
        [day_of_week: 1, minute: 15],
        [day_of_week: 5, hour: 23, minute: 45]
      ]

      monday = ~o"2026-01-05T00:00"

      for parts <- parts, n <- [2, 7, 15, 30, 45, 60, 90, 1440, 1441, 2880, 10_080] do
        assert Reached.any?(parts, Duration.new!(minute: n), fn -> monday end) ==
                 stepped?(parts, n * 60, 0),
               "every #{n} minutes at #{inspect(parts)}"
      end
    end

    test "counts from the start's own reading" do
      odd = ~o"2026-01-05T00:01"
      assert Reached.any?([minute: 15], Duration.new!(minute: 2), fn -> odd end)
      refute Reached.any?([minute: 16], Duration.new!(minute: 2), fn -> odd end)
    end

    test "steps days round the week" do
      monday = ~o"2026-01-05"
      refute Reached.any?([day_of_week: 2], Duration.new!(day: 14), fn -> monday end)
      assert Reached.any?([day_of_week: 2], Duration.new!(day: 2), fn -> monday end)
    end

    test "steps months round the year, as the occurrences say" do
      for n <- 2..14, month <- 1..12 do
        recurrence = Tempo.every!([month: n], from: ~o"2026-06")
        {:ok, months} = Tempo.members(recurrence, within: ~o"2026/2040")
        stepped? = Enum.any?(months, &(Tempo.month(Interval.from(&1)) == month))

        assert Reached.any?([month: month], Duration.new!(month: n), fn -> ~o"2026-06" end) ==
                 stepped?,
               "every #{n} months at month #{month}"
      end

      two = Duration.new!(month: 2)
      assert Reached.any?([month: [3, 4]], two, fn -> ~o"2026-06" end)
      refute Reached.any?([month: [3, 5]], two, fn -> ~o"2026-06" end)

      # A Hebrew year has twelve months or thirteen, so each is come to in time.
      assert Reached.any?([month: 3], two, fn -> ~o"5786-02[u-ca=hebrew]" end)
    end

    test "asks at each offset a zone has" do
      # Midnight and every second hour from it are at odd hours in summer.
      winter = ~o"2026-01-05T00[Europe/Paris]"
      assert Reached.any?([hour: 3], Duration.new!(hour: 2), fn -> winter end)

      # Lord Howe's clock moves by half an hour, and a quarter past is on neither side.
      half = ~o"2026-01-05T00:00[Australia/Lord_Howe]"
      refute Reached.any?([minute: 15], Duration.new!(minute: 60), fn -> half end)
      assert Reached.any?([minute: 30], Duration.new!(minute: 60), fn -> half end)
    end

    test "rules out nothing it cannot count" do
      monday = ~o"2026-01-05T00:00"
      two = Duration.new!(minute: 2)

      assert Reached.any?([minute: -1], two, fn -> monday end)
      assert Reached.any?([minute: 15, roll: :nearest], two, fn -> monday end)
      assert Reached.any?([minute: 15], Duration.new!(minute: 1), fn -> monday end)
      assert Reached.any?([second: 15], two, fn -> monday end)
      assert Reached.any?([minute: 15], Duration.new!(month: 2), fn -> monday end)
      assert Reached.any?([month: -1], Duration.new!(month: 2), fn -> monday end)
    end
  end
end
