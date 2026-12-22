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

  # A rule whose step is finer than its start's unit begins in the first step
  # of the start. These never returned.

  test "a rule that steps by less than its start's unit selects in every step" do
    for {recurrence, expected} <- [
          {~o"R3/2026-01-05/PT1H/FLT10HN",
           [~o"2026-01-05T10", ~o"2026-01-06T10", ~o"2026-01-07T10"]},
          {~o"R3/2026-01-05/PT1M/FLT30MN",
           [~o"2026-01-05T00:30", ~o"2026-01-05T01:30", ~o"2026-01-05T02:30"]},
          {~o"R3/2026-01/P1D/FL1KN", [~o"2026-01-05", ~o"2026-01-12", ~o"2026-01-19"]},
          {~o"R3/2026/P1D/FL1KN", [~o"2026-01-05", ~o"2026-01-12", ~o"2026-01-19"]},
          {~o"R3/2026-W02/P1D/FL5KN", [~o"2026-01-09", ~o"2026-01-16", ~o"2026-01-23"]}
        ] do
      assert_occurrences(recurrence, expected)
    end
  end

  test "an hourly rule that names a day is each hour of it" do
    assert_occurrences(~o"R3/2026-01-05/PT1H/FL2KN", [
      ~o"2026-01-06T00",
      ~o"2026-01-06T01",
      ~o"2026-01-06T02"
    ])

    # Whether the start has minutes, which its hours then have, or none.
    for {start, hours} <- [{~o"2026-10-24", 25}, {~o"2026-03-28", 23}] do
      zoned = Tempo.in_zone!(start, "Europe/Paris")
      sunday = Tempo.selection!(day_of_week: 7)
      hourly = Tempo.every!(~o"PT1H", from: zoned, count: 100, select: sunday)
      {:ok, members} = Tempo.members(hourly)

      # The next Sunday is six days on, so the first run of hours is one day's.
      first = Enum.at(members, 0)
      a_day_on = Tempo.shift!(first, ~o"P2D")
      assert Enum.count(members, &(Tempo.compare(&1, a_day_on) == :lt)) == hours
    end
  end

  test "a month or a day that begins between two steps is not passed over" do
    assert_occurrences(~o"R3/2026-01-05/P2D/FL6MN", [
      ~o"2026-06-02",
      ~o"2026-06-04",
      ~o"2026-06-06"
    ])

    assert_occurrences(~o"R3/2026-01-05/P5D/FL6MN", [
      ~o"2026-06-04",
      ~o"2026-06-09",
      ~o"2026-06-14"
    ])

    # Every second hour from nine is an odd hour, and Monday begins at none.
    assert_occurrences(~o"R3/2026-01-01T09/PT2H/FL1KN", [
      ~o"2026-01-05T01",
      ~o"2026-01-05T03",
      ~o"2026-01-05T05"
    ])
  end

  test "a time of day a whole day on is an occurrence again" do
    # Two steps to one place were taken for one occurrence, without end.
    for recurrence <- [~o"R3/T09/PT24H", ~o"R3/T09/PT48H", ~o"R3/T09/T09"] do
      {:ok, members} = Tempo.members(recurrence)
      assert {recurrence, Enum.map(members, &Tempo.hour/1)} == {recurrence, [9, 9, 9]}
    end
  end

  defp assert_occurrences(recurrence, expected) do
    {:ok, members} = Tempo.members(recurrence)
    members = Enum.to_list(members)

    assert length(members) == length(expected)

    for {member, value} <- Enum.zip(members, expected) do
      assert Tempo.equal?(member, value), "#{inspect(member)} is not #{inspect(value)}"
    end
  end
end
