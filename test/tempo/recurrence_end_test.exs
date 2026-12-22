defmodule Tempo.RecurrenceEndTest do
  use ExUnit.Case, async: true

  import Tempo.Sigils

  alias Tempo.Interval
  alias Tempo.RRule

  # The end of a recurrence (`until:`, the end after the cadence, `UNTIL`),
  # and the clock it is read on: its own shift, or the one its start has, as
  # the end of an interval is (ISO 8601-1 section 5.5.1).

  # The day each occurrence starts on, by the clock it starts on.
  defp start_days(recurrence) do
    {:ok, members} = Tempo.members(recurrence)
    Enum.map(members, fn member -> Tempo.day(Interval.from(member)) end)
  end

  describe "an end with no time shift takes its start's" do
    test "a date is the day where the recurrence starts" do
      # 00:30 at +02:00 is the day before at UTC, and 23:30 at -05:00 the day after.
      for from <- [~o"2026-01-01T00:30+02:00", ~o"2026-01-01T23:30-05:00", ~o"2026-01-01T09Z"] do
        recurrence = Tempo.every!(~o"P1D", from: from, until: ~o"2026-01-05")
        assert {from, start_days(recurrence)} == {from, [1, 2, 3, 4, 5]}
      end
    end

    test "a week or a month is whole there" do
      from = ~o"2026-01-01T23:30-05:00"

      assert Enum.count(start_days(Tempo.every!(~o"P1D", from: from, until: ~o"2026-01"))) == 31
      assert List.last(start_days(Tempo.every!(~o"P1D", from: from, until: ~o"2026Y2W"))) == 11
    end

    test "a time of day is a reading of that clock" do
      from = ~o"2026-01-01T09+02:00"

      assert start_days(Tempo.every!(~o"P1D", from: from, until: ~o"2026-01-05T09")) ==
               [1, 2, 3, 4, 5]

      assert start_days(Tempo.every!(~o"P1D", from: from, until: ~o"2026-01-05T08")) ==
               [1, 2, 3, 4]
    end

    test "read, built or parsed from an RRULE, it is one recurrence" do
      from = ~o"2026-01-01T00:30+02:00"
      built = Tempo.every!(~o"P1D", from: from, until: ~o"2026-01-05")

      assert Tempo.from_iso8601!("R/2026-01-01T00:30+02:00/P1D/2026-01-05") == built
      assert Tempo.from_iso8601!(Tempo.to_iso8601!(built)) == built
      assert start_days(RRule.parse!("FREQ=DAILY;UNTIL=20260105", from: from)) == [1, 2, 3, 4, 5]
      assert RRule.to_string(built) == {:ok, "FREQ=DAILY;UNTIL=20260105T215959Z"}
    end

    test "a domain's end takes the shift of its members" do
      domain = ~o"{2026-01-01T00:30+02:00,2026-02-01T00:30+02:00}"
      recurrence = Tempo.every!(~o"P1D", from: domain, until: ~o"2026-02-05")

      assert List.last(start_days(recurrence)) == 5
    end
  end

  test "an end with a shift of its own keeps it" do
    from = ~o"2026-01-01T00:30+02:00"

    # Midnight at UTC on the 5th is 02:00 on the 5th at +02:00.
    assert start_days(Tempo.every!(~o"P1D", from: from, until: ~o"2026-01-05T00Z")) ==
             [1, 2, 3, 4, 5]

    assert start_days(Tempo.every!(~o"P1D", from: from, until: ~o"2026-01-04T22Z")) ==
             [1, 2, 3, 4]
  end

  test "an end in a named zone or on the floating line has no shift to take" do
    for text <- [
          "R/2026-01-01T00:30/P1D/2026-01-05",
          "R/2026-01-01T00:30/P1D/2026-01-05[Europe/Paris]"
        ] do
      %Tempo{form: {:every, _first, until, _rule}} = recurrence = Tempo.from_iso8601!(text)

      assert is_nil(until.shift)
      assert start_days(recurrence) == [1, 2, 3, 4, 5]
    end
  end
end
