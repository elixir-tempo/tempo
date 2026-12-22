defmodule Tempo.RecurrenceStepTest do
  use ExUnit.Case, async: true

  import Tempo.Sigils

  # What a recurrence steps by where its first repeat is written with two
  # ends: the length of that repeat, to the microsecond.

  test "a repeat of less than a second steps by its length" do
    # The step was cut to whole seconds, which here is none, and never ended.
    {:ok, members} = Tempo.members(~o"R3/2026-01-01T09:00:00.00/2026-01-01T09:00:00.25")

    assert Enum.to_list(members) == [
             ~o"2026-01-01T09:00:00.00/2026-01-01T09:00:00.25",
             ~o"2026-01-01T09:00:00.25/2026-01-01T09:00:00.50",
             ~o"2026-01-01T09:00:00.50/2026-01-01T09:00:00.75"
           ]
  end

  test "a part of a second beyond a whole one is stepped too" do
    {:ok, members} = Tempo.members(~o"R3/2026-01-01T09:00:00.00/2026-01-01T09:00:01.50")

    assert Enum.at(members, 2) == ~o"2026-01-01T09:00:03.00/2026-01-01T09:00:04.50"
  end

  test "times of day with no date step so on the clock" do
    {:ok, members} = Tempo.members(~o"R3/T09:00:00.0/T09:00:00.5")

    assert Enum.at(members, 2) == ~o"T09:00:01.0/T09:00:01.5"
  end
end
