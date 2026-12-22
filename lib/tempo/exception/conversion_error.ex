defmodule Tempo.ConversionError do
  @moduledoc """
  An expression that cannot be given the spans asked of it, with the
  reason: a duration has no place on the time line, a one-of set has
  readings and no spans, a value with no year needs one, a sequence with
  no end needs a `:within` window, or more values were asked for at once
  than the application's `:max_values_at_once` allows (10,000 unless it is set).

  """

  defexception [:value, :reason]

  @type reason ::
          :bare_duration
          | :one_of
          | :needs_a_year
          | :unbounded
          | :unbounded_window
          | :empty_window
          | :open
          | :too_many_values
          | :season
          | {:no_hemisphere, atom()}
          | {:season_moved, Tempo.Duration.t()}
          | :selection
          | :exclusion
          | :repeat_rule
          | :no_such_value
          | :group
          | :group_of_what
          | :several
          | :conditions
          | :not_an_expression
          | :not_an_elixir_value
          | :not_a_duration
          | :nothing_finer
          | {:no_walk, atom()}
          | :not_an_interval
          | {:not_written_in, :season | :traditional_month}
          | {:no_increment_of, atom()}
          | :not_days
          | term()

  @type t :: %__MODULE__{value: term(), reason: reason()}

  @impl true
  def exception(bindings) when is_list(bindings) do
    struct!(__MODULE__, bindings)
  end

  @impl true
  def message(%__MODULE__{value: value, reason: reason}) do
    "#{inspect(value)} #{describe(reason)}"
  end

  defp describe(:bare_duration) do
    "is a duration, which has no place on the time line"
  end

  defp describe(:one_of) do
    "is one of several values, which has readings and no spans"
  end

  defp describe({:no_cycle, unit}) do
    "is a #{unit} with no year, and cannot be placed without one or a :within window"
  end

  defp describe(:needs_a_year) do
    "has no year, and cannot be placed without one or a :within window"
  end

  defp describe(:unbounded) do
    "has no end; give a :within window to bound it"
  end

  defp describe(:unbounded_window) do
    "is a :within window with no end, which bounds nothing; give it a last member"
  end

  defp describe(:empty_window) do
    "is a :within window with no members, which has nothing within it"
  end

  defp describe(:open) do
    "has an open end, which has no place to walk from, relate or combine; give it both ends"
  end

  defp describe(:too_many_values) do
    "names more values than :max_values_at_once allows at once"
  end

  defp describe(:season) do
    "is a season with no dates here: a meteorological season (21 to 24) has its months in a territory on one side of the equator (Tempo.in_territory/2), and no season has dates in a calendar that is not the Gregorian"
  end

  defp describe({:season_moved, by}) do
    "is a season, which is moved by whole years and not by #{inspect(by)}: give it its months first (Tempo.in_territory/2), or move its interval (Tempo.to_interval/2)"
  end

  defp describe({:no_hemisphere, territory}) do
    "is a season, and #{inspect(territory)} is on no one side of the equator: give a territory that is, or write an astronomical season (25 to 32)"
  end

  defp describe(:selection) do
    "holds a selection, which names several values; list them with Tempo.to_interval/2 and ask of each"
  end

  defp describe(:exclusion) do
    "holds an exclusion, which this operation does not apply"
  end

  defp describe(:repeat_rule) do
    "has a repeat rule, which this operation does not apply"
  end

  defp describe(:no_such_value) do
    "names a value its calendar has no room for"
  end

  defp describe(:group) do
    "holds a group, which names a span of values and none to count from"
  end

  defp describe(:group_of_what) do
    "holds a group that does not say what it is counted in: write the year, the month or the day before it"
  end

  defp describe(:several) do
    "names several spans, where one is asked for"
  end

  defp describe(:not_an_interval) do
    "is not an interval, which has the ends asked for; Tempo.to_interval/2 makes one"
  end

  defp describe(:conditions) do
    "has conditions on its members, which this operation does not apply; list its members with Tempo.to_interval/2 first"
  end

  defp describe({:no_rrule, :not_a_recurrence}) do
    "is no recurrence, and has no RRULE"
  end

  defp describe({:no_rrule, {:cadence, cadence}}) do
    "steps by #{inspect(cadence)}, which RFC 5545 has no FREQ for"
  end

  defp describe({:no_rrule, {:part, part}}) do
    "selects by #{inspect(part)}, which RFC 5545 has no BY part for"
  end

  defp describe({:no_rrule, {:part_at, part, frequency}}) do
    "selects by #{inspect(part)} in a rule that steps by the #{frequency}, which RFC 5545 does not allow"
  end

  defp describe({:no_rrule, {:calendar, calendar}}) do
    "counts in #{inspect(calendar)}, where RFC 5545 would read its months and years as Gregorian"
  end

  defp describe({:no_rrule, {:until, until}}) do
    "ends at #{inspect(until)}, and an UNTIL has a year of four digits"
  end

  defp describe({:no_rrule, :domain}) do
    "recurs in the periods of a domain, which RFC 5545 has no part for"
  end

  defp describe({:no_rrule, :counted_back}) do
    "counts back from its end, where an RRULE counts on from its start"
  end

  defp describe({:no_rrule, {:start, unit}}) do
    "has a start written to the #{unit} and does not step by whole #{unit}s, so an RRULE from that start gives other occurrences; write the start to a finer unit"
  end

  defp describe({:no_rrule, {:unnamed, unit}}) do
    "selects without naming a #{unit}, which an RRULE takes from its start; name the #{unit}"
  end

  defp describe({:no_rrule, :two_ends}) do
    "repeats an interval of two ends, whose occurrences no FREQ gives; write what it steps by as a duration"
  end

  defp describe({:no_rrule, :month_end}) do
    "steps to the last day of a month that lacks its start's day, where RFC 5545 would pass the month over"
  end

  defp describe({:no_increment_of, unit}) do
    "is not written to #{unit}s, so it has no multiple of them to round to"
  end

  defp describe({:not_written_in, :season}) do
    "is not written in seasons, so names none: a date lies in a season only on one side of the equator, and a year begins in none; write the value in seasons, or give the season of a hemisphere (25 to 32)"
  end

  defp describe({:not_written_in, unit}) do
    "is not written in a #{unit}, so names none; write the value in one"
  end

  defp describe(:not_an_expression) do
    "is not a Tempo expression"
  end

  defp describe(:not_an_elixir_value) do
    "is not one of Elixir's date and time values Tempo reads"
  end

  defp describe(:not_a_duration) do
    "is not a duration, its ISO 8601 text or a keyword list of units"
  end

  defp describe({:no_walk, unit}) do
    "cannot be walked by the #{unit}, which is not a unit a span steps through: walk it by a calendar or a clock unit"
  end

  defp describe(:not_days) do
    "is not a day or a run of days, so has no day start to place it by; write it to the day"
  end

  defp describe(:nothing_finer) do
    "is written to the microsecond, and has nothing finer to walk or enumerate"
  end

  defp describe(reason) when is_binary(reason) do
    reason
  end

  defp describe(reason) do
    inspect(reason)
  end
end
