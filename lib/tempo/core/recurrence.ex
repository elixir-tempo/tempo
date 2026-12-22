defmodule Tempo.Recurrence do
  @moduledoc false

  # The occurrences of a recurrence, the `:every` form (law 1): its first
  # span moved by n cadences for each n, scaled rather than accumulated, and
  # bounded by a count, an until or a `:within` window. A recurrence with a
  # rule walks its cadence's periods and selects in each (`Tempo.Select`),
  # each period's extent reckoned once as it is made (decisions 37 and 56);
  # one with a domain steps only through the years the domain names.
  # `Tempo.Spans` gives a recurrence its spans through this module.

  alias Tempo.Calendar
  alias Tempo.Children
  alias Tempo.ConversionError
  alias Tempo.DayByDay
  alias Tempo.Duration
  alias Tempo.Exclusions
  alias Tempo.Limit
  alias Tempo.Matcher
  alias Tempo.Placed
  alias Tempo.Reached
  alias Tempo.Scale
  alias Tempo.Select
  alias Tempo.Shift
  alias Tempo.Spans
  alias Tempo.Unit

  @rule_units [
    :month,
    :traditional_month,
    :week,
    :day,
    :day_of_week,
    :day_of_year,
    :hour,
    :minute,
    :second
  ]

  @day Scale.ticks_per_day()

  # The periods of a day or finer a rule tries one by one, selecting
  # nothing, before it looks ahead for where its parts next name a value.
  @quiet_periods 2

  # The periods a look-ahead steps to, one placed from the next, before it
  # reckons where a value further on lies (decision 84).
  @periods_stepped_to 5

  # ── Repeat rules ──────────────────────────────────────────────────────

  @doc """
  The occurrences of a recurrence with a rule: each repeating interval is
  a period the rule selects within; the units of the start finer than the
  rule's finest unit are inherited (§13.6.3); a count counts the
  occurrences selected, an until bounds them.
  """
  @spec rule_occurrences(Tempo.t(), term(), term(), Tempo.t(), keyword()) ::
          {:ok, Enumerable.t()} | {:error, Exception.t()}
  def rule_occurrences(
        %Tempo{form: {:span, from, _to}} = first,
        bound,
        rule,
        recurrence,
        options
      ) do
    with {:ok, periods} <- rule_periods(aligned(first), from, recurrence, options),
         {:ok, until} <- until_position(bound),
         {:ok, excluded} <- Exclusions.exclusions(from, options) do
      parts = with_inherited(rule, inherited_units(from, rule, first))
      stepped = stepped_first(first, range_start(from))

      # A plain rule is compiled once to a matcher of day numbers, taken in
      # each period in front of the engine (decision 76), and one of many
      # times a day is picked a day at a time (decision 154).
      walk = %{
        first: stepped,
        parts: parts,
        begins: start_of_rule(from),
        options: options,
        matcher: Matcher.compile(parts, period_unit(first), first.calendar),
        by_day: DayByDay.compile(parts, period_unit(first)),
        unseen: unseen(bound, options)
      }

      stream =
        periods
        |> selected_in(walk, first_period(periods, bound, parts, from, options))
        |> Exclusions.left_out(excluded)
        |> to_range_end(from)
        |> in_range_years(from, first.calendar)
        |> Stream.dedup_by(&landing/1)
        |> Stream.map(&with_metadata(&1, recurrence.metadata))
        |> bounded(bound, until, options)

      {:ok, stream}
    end
  end

  # Where a window begins, for a rule whose occurrences before it need not be
  # made: every one of a rule that is counted must be.
  defp unseen(count, _options) when is_integer(count) do
    nil
  end

  defp unseen(_bound, options) do
    case Spans.window_extent(options[:within]) do
      {:ok, {start, _stop}} when is_integer(start) -> start
      _none -> nil
    end
  end

  # An occurrence carries the recurrence's metadata beneath its own.
  defp with_metadata(%Placed{} = placed, metadata) do
    Placed.update_span(placed, fn occurrence ->
      %{occurrence | metadata: Map.merge(metadata, occurrence.metadata)}
    end)
  end

  # A domain's members are each selected in.
  defp selected_in({:each, periods}, walk, _first_step) do
    periods
    |> Stream.map(&eligible(&1, walk.first))
    |> Stream.flat_map(&picked_in(&1, period_extent(&1), walk))
  end

  # A cadence's periods are stepped through by number, so that a run of
  # periods the rule selects nothing in is passed over to the next value its
  # parts name, and a rule that selects nothing in a whole cycle of its
  # calendar's years comes to an end.
  #
  # An interval whose periods never come to a reading the rule names (every
  # second minute from midnight, at a quarter past) selects nothing, and is
  # not walked (decision 154).
  defp selected_in({:steps, period_at} = steps, %{first: first, parts: parts} = walk, first_step) do
    if Reached.any?(picking(parts), elem(first.form, 2), fn -> period_at.(0) end) do
      walked(steps, walk, first_step)
    else
      []
    end
  end

  defp walked({:steps, period_at}, walk, first_step) do
    walk =
      Map.merge(walk, %{
        period_at: period_at,
        horizon: horizon(walk),
        cycle: cycle(walk),
        interval?: by_interval?(walk.first)
      })

    # The walk carries the start of the next period from the period that
    # reckoned it (`occurrence_at/4`), so that each period's start is placed once.
    {first_step, nil, nil}
    |> Stream.unfold(fn {k, quiet_since, carried} ->
      {period, extent, carried} = eligible_at(period_at.({:with_extent, k, carried}), walk.first)
      step(picked_in(period, extent, walk), {period, extent}, k, quiet_since, carried, walk)
    end)
    |> Stream.flat_map(& &1)
  end

  # What a period selects, from where the rule begins: a period that begins
  # there or later selects only from there, and the first is filtered. Each
  # occurrence goes on with its extent, reckoned once as its span is made.
  defp picked_in(period, _extent, %{by_day: %DayByDay{} = by_day, options: options} = walk) do
    options = Keyword.put(options, :unseen, walk.unseen)
    DayByDay.picked(by_day, period, walk.begins, &with_extent/1, options)
  end

  defp picked_in(period, {start, _stop} = extent, %{begins: begins} = walk)
       when start >= begins do
    in_rule_period(Placed.new(period, extent), walk)
  end

  defp picked_in(period, extent, %{begins: begins} = walk) do
    period
    |> placed_period(extent)
    |> in_rule_period(walk)
    |> Enum.filter(fn %Placed{start: start} -> start >= begins end)
  end

  # A period with the extent the walk reckoned for it, where it did.
  defp placed_period(period, nil) do
    period
  end

  defp placed_period(period, extent) do
    Placed.new(period, extent)
  end

  defp period_extent(period) do
    case Spans.extent(period) do
      {:ok, {start, stop}} when is_integer(start) and is_integer(stop) -> {start, stop}
      _ -> nil
    end
  end

  # A day or a finer period that selects nothing is followed by the next,
  # for a few: a weekend in a daily rule of weekdays is passed over a day at
  # a time, each day's weekday asked of it. A longer quiet, and a quiet of
  # coarser periods, is passed over to where the parts next name a value.
  defp step([], {period, extent}, k, quiet_since, carried, walk) do
    {start, stop} = extent || {0, 0}
    {since, quiet_from} = quiet_since || {start, k}

    cond do
      start - since > walk.horizon ->
        nil

      k - quiet_from < quiet_periods(walk.first) ->
        {[], {k + 1, {since, quiet_from}, carried}}

      true ->
        stepped_on(
          next_named(stop, period, {:at, k + 1, carried}, walk),
          k,
          {since, quiet_from},
          carried,
          walk
        )
    end
  end

  # What is picked is a list, or a stream that holds an occurrence.
  defp step(picked, _period, k, _quiet_since, carried, _walk) do
    {picked, {k + 1, nil, carried}}
  end

  defp stepped_on(nil, _k, _quiet_since, _carried, _walk) do
    nil
  end

  defp stepped_on(tick, k, quiet_since, carried, walk) do
    {[], {index_at(tick, walk.period_at, k, k + 1), quiet_since, carried}}
  end

  defp quiet_periods(first) do
    if cadence_unit(first) in [:day, :hour, :minute, :second] do
      @quiet_periods
    else
      0
    end
  end

  defp ends_of(period) do
    case Spans.extent(period) do
      {:ok, {start, stop}} when is_integer(start) and is_integer(stop) -> {start, stop}
      _ -> {0, 0}
    end
  end

  # A count counts from the rule's start; any other bound's occurrences are
  # looked for from the period the window begins in.
  defp first_step({:steps, period_at}, bound, options) when not is_integer(bound) do
    case Spans.window_extent(options[:within]) do
      {:ok, {start, _}} when is_integer(start) -> index_at(start, period_at, 0, 0)
      _none -> 0
    end
  end

  defp first_step(_periods, _bound, _options) do
    0
  end

  # The period a rule's occurrences are looked for from: the window's, or
  # the one before it where an occurrence may run on into the window, and
  # never one before a domain's first.
  defp first_period(periods, bound, parts, from, options) do
    first = first_step(periods, bound, options) - carried_back(bound, parts)

    if range_start(from) do
      max(first, 0)
    else
      first
    end
  end

  # A selection that opens a window (a day observed on the Monday after, a
  # holiday of several days from 19 December) may carry an occurrence into
  # the next period: a window's occurrences are looked for from the period
  # before it, and those before it dropped. A count counts from the rule's
  # start, which no period before reaches.
  defp carried_back(count, _parts) when is_integer(count) do
    0
  end

  defp carried_back(_bound, parts) do
    if Keyword.has_key?(with_nested(parts), :window) do
      1
    else
      0
    end
  end

  # The number of the last period that begins by a position, no less than a
  # least number: reckoned from the length of a period and then stepped to.
  defp index_at(tick, period_at, k, least) do
    start = Spans.start_position(period_at.(k))
    length = max(Spans.start_position(period_at.(k + 1)) - start, 1)

    (k + div(tick - start, length))
    |> max(least)
    |> back_to(tick, period_at, least)
    |> on_to(tick, period_at)
  end

  defp back_to(n, tick, period_at, least) when n > least do
    if Spans.start_position(period_at.(n)) > tick do
      back_to(n - 1, tick, period_at, least)
    else
      n
    end
  end

  defp back_to(n, _tick, _period_at, _least) do
    n
  end

  defp on_to(n, tick, period_at) do
    if Spans.start_position(period_at.(n + 1)) <= tick do
      on_to(n + 1, tick, period_at)
    else
      n
    end
  end

  # Where the rule's parts next name a value from a position on, whatever
  # the cadence: looked for a year, a month or a day at a time, as far as the
  # horizon. A nested selection, or a set of them, is made in the period as a whole (the fifth
  # Sunday of a month, at nine), so its parts are looked for in the next period.
  # The place is the period the value is looked for from: the k-th, with
  # what the period before it carried.
  defp next_named(tick, period, place, walk) do
    parts = picking(walk.parts)

    # A skip gives a period that names nothing a day of its own, so no
    # period is passed over to the next that names one.
    every_period? = Enum.any?([:selection, :all, :skip], &Keyword.has_key?(parts, &1))

    case {every_period?, Select.probe(no_finer_than_period(parts, cadence_unit(walk.first)))} do
      {true, _probe} -> tick
      {false, nil} -> nil
      {false, probe} -> named_from(tick, {tick, walk.cycle}, probe, period, place, walk)
    end
  end

  # A reading finer than a period of the clock is in every one of them (a
  # quarter past, in each hour), so where the parts name a coarser one, that
  # says which period is next. A time of day is in every day, so where the
  # periods are days or longer and the parts name a date, the date says it.
  defp no_finer_than_period(parts, unit) do
    {finer, kept} = Enum.split_with(parts, fn {part, _held} -> finer_reading?(part, unit) end)

    if Enum.empty?(finer) or not Enum.any?(kept, fn {part, _held} -> part in @rule_units end) do
      parts
    else
      kept
    end
  end

  defp finer_reading?(part, unit) when unit in [:hour, :minute, :second] do
    Unit.clock?(part) and Unit.compare(part, unit) == :gt
  end

  defp finer_reading?(part, unit) do
    unit in [:day, :week, :month, :year] and Unit.clock?(part)
  end

  # A search of many years carries its place among the periods from one of
  # its spans to the next, so that each period it passes is placed once. It
  # looks as far as a cycle of its calendar's years for a value of any kind,
  # as a date no year of the cycle has (30 February) is in none, and as far
  # as the horizon once there is one, for the interval to come round to it.
  defp named_from(tick, {from, limit}, {unit, search} = probe, period, place, walk) do
    span = %{period | form: {:value, Shift.period_units(tick, unit, Spans.frame_of(period))}}
    {_start, stop} = ends_of(span)

    case first_named(span, search, from, place, walk) do
      {:ok, found} ->
        found

      {:nothing, place} ->
        named_on(tick, stop, {from, limit}, probe, period, place, walk)

      {:none, place} ->
        named_on(tick, stop, {from, walk.horizon}, probe, period, place, walk)
    end
  end

  defp named_on(tick, stop, {from, limit}, probe, period, place, walk) do
    if stop <= tick or stop - from > limit do
      nil
    else
      named_from(stop, {from, limit}, probe, period, place, walk)
    end
  end

  # A window may carry what it selects back out of its period, so where the
  # parts open one, a period in which anything is selected is the place.
  defp first_named(span, search, from, place, walk) do
    case {Select.in_period(span, search, walk.options), Keyword.has_key?(search, :selection)} do
      {{:ok, [_ | _]}, true} ->
        {:ok, max(from, Spans.start_position(span))}

      {{:ok, []}, _windowed?} ->
        {:nothing, place}

      {{:ok, picked}, _windowed?} ->
        named =
          picked
          |> Enum.map(&{Spans.start_position(&1), &1})
          |> Enum.filter(fn {position, value} ->
            position >= from or runs_past?(value, from, walk)
          end)

        first_selectable(named, place, walk)

      {{:error, _}, _windowed?} ->
        {:none, place}
    end
  end

  # Of the values the parts name, the first a period selects in: any, where
  # every unit of a period is selected in; where an interval of several
  # units selects in its first (decision 84), the first in a period's first
  # unit, a value past it passed over to the next period.
  defp first_selectable([], place, _walk) do
    {:none, place}
  end

  defp first_selectable(named, place, %{interval?: true} = walk) do
    named
    |> Enum.sort_by(&elem(&1, 0))
    |> first_in_first_unit(place, walk)
  end

  defp first_selectable(named, _place, _walk) do
    {position, _value} = Enum.min_by(named, &elem(&1, 0))
    {:ok, position}
  end

  # The periods a look-ahead passes are placed one after another, each from
  # the start the one before it carried; a value further on than the period
  # after next is reached by the walk's reckoning (`index_at/4`).
  defp first_in_first_unit([], place, _walk) do
    {:none, place}
  end

  defp first_in_first_unit(named, {:at, k, carried}, walk) do
    first_in_first_unit(named, placed(k, carried, walk), walk)
  end

  defp first_in_first_unit(
         [{position, _value} = named_value | later] = named,
         {:placed, _k, period, start, next_start, _next} = place,
         walk
       ) do
    cond do
      position < start and runs_past?(elem(named_value, 1), start, walk) ->
        {:ok, start}

      position < start ->
        first_in_first_unit(later, place, walk)

      position >= next_start ->
        first_in_first_unit(named, onward(position, place, walk), walk)

      in_first_unit?(named_value, period, walk.first) ->
        {:ok, position}

      # A month or a day the parts name, longer than the interval, goes on
      # into the period after, though it begins past the first unit of this.
      runs_past?(elem(named_value, 1), next_start, walk) ->
        {:ok, next_start}

      true ->
        later
        |> Enum.drop_while(fn {at, _value} -> at < next_start end)
        |> first_in_first_unit(place, walk)
    end
  end

  # Whether a value an interval's rule names goes on past a position.
  defp runs_past?(value, position, %{interval?: true}) do
    {_start, stop} = ends_of(value)
    stop > position
  end

  defp runs_past?(_value, _position, _walk) do
    false
  end

  # The k-th period, where it starts and where the next does, placed with
  # the start the period before carried where it did.
  defp placed(k, carried, walk) do
    case walk.period_at.({:with_extent, k, carried}) do
      {period, {start, _stop}, {_next_k, _value, next_start} = next}
      when is_integer(start) and is_integer(next_start) ->
        {:placed, k, period, start, next_start, next}

      {period, _extent, _carried} ->
        next_start = Spans.start_position(walk.period_at.(k + 1))
        {:placed, k, period, Spans.start_position(period), next_start, nil}
    end
  end

  # A period placed from the start the one before carried costs one move
  # of the first span, where the walk's reckoning of a period further on
  # costs several: a value a few periods on is stepped to.
  defp onward(position, {:placed, k, _period, start, next_start, next}, walk) do
    reckoned = k + div(position - start, max(next_start - start, 1))

    if reckoned - k <= @periods_stepped_to do
      {:at, k + 1, next}
    else
      {:at, index_at(position, walk.period_at, k + 1, k + 1), nil}
    end
  end

  # A named value is in a period's first unit where it is written in the
  # period's units, down to the cadence's, and agrees with them; one written
  # in other units is in it where it begins before the first unit ends.
  defp in_first_unit?({position, value}, period, first) do
    case written_alike(value, period, first) do
      {:ok, alike?} -> alike?
      :unlike -> begins_in_first_unit?(position, period, first)
    end
  end

  defp written_alike(
         %Tempo{form: {:value, units}},
         %Tempo{form: {:span, %Tempo{form: {:value, period_units}}, _to}},
         %Tempo{form: {:span, _from, %Duration{units: [{unit, _n}]}}}
       ) do
    keys = Keyword.keys(period_units)
    taken = Keyword.take(units, keys)

    if List.last(keys) == unit and Keyword.keys(taken) == keys do
      {:ok, taken == period_units}
    else
      :unlike
    end
  end

  defp written_alike(_value, _period, _first) do
    :unlike
  end

  defp begins_in_first_unit?(position, period, first) do
    case period_extent(eligible(period, first)) do
      {_start, stop} -> position < stop
      nil -> true
    end
  end

  # How long a rule may select nothing before it has no more to select. One
  # that names times of day alone has named them all in two years, a zone's
  # clock changing by the year. Any other has in a cycle of its calendar's
  # years, in which every date and weekday it could name comes round, or in
  # a thousand years in a calendar with no cycle. A rule that repeats by an
  # interval of several units selects in other units in each such span than
  # in the last, until its periods and the span come round together
  # (decision 83).
  defp horizon(%{parts: parts, first: first}) do
    years =
      if times_of_day_alone?(parts) do
        times_of_day_years(cadence_interval(first))
      else
        cycle_years(Calendar.years_in_cycle(first.calendar), first)
      end

    years * 366 * @day
  end

  # How long a rule's parts may name nothing before they name nothing at all,
  # whatever the interval: a cycle of the calendar's years, or a thousand
  # years in a calendar with none.
  defp cycle(%{first: first}) do
    (Calendar.years_in_cycle(first.calendar) || 1000) * 366 * @day
  end

  defp times_of_day_alone?(parts) do
    Enum.all?(Keyword.keys(picking(parts)), &(&1 in [:hour, :minute, :second, :instance]))
  end

  # A period of days or longer holds every time of day; an interval of a
  # clock unit comes round to the same time of day in as many days as it
  # takes to divide them.
  defp times_of_day_years({unit, n}) when unit in [:hour, :minute, :second] do
    2 * realigned(n, div(@day, Unit.ticks(unit)))
  end

  defp times_of_day_years(_cadence) do
    2
  end

  defp cycle_years(nil, first) do
    case cadence_interval(first) do
      {_unit, n} -> 1000 * n
      nil -> 1000
    end
  end

  defp cycle_years(years, first) do
    case cadence_interval(first) do
      {unit, n} -> years * realigned(n, units_in_cycle(unit, years, first))
      nil -> years
    end
  end

  # The spans walked for an interval of n units with a given number of them
  # to a span: as many as bring the interval's periods round to where they
  # began. Where the units cannot be counted, n spans do.
  defp realigned(n, units) when is_integer(units) do
    div(n, Integer.gcd(n, units))
  end

  defp realigned(n, nil) do
    n
  end

  # A cadence's units to a cycle of its calendar's years, asked of the
  # calendar: its months where every year has as many, its days from the
  # first day of a cycle to the first of the next.
  defp units_in_cycle(:year, years, _first) do
    years
  end

  defp units_in_cycle(:month, years, %Tempo{calendar: calendar}) do
    case Calendar.months_in_year_bounds(calendar) do
      {months, months} -> months * years
      _varying -> nil
    end
  end

  defp units_in_cycle(unit, years, %Tempo{form: {:span, from, _cadence}} = first) do
    days = days_in_cycle(years, from, first.calendar)
    units_of_days(unit, days, first.calendar)
  end

  defp days_in_cycle(years, %Tempo{form: {:value, units}}, calendar) do
    units
    |> Keyword.get(:year)
    |> days_in_years(years, calendar)
  end

  defp days_in_cycle(_years, _from, _calendar) do
    nil
  end

  # The days in the years from a year, nil for a value with no year or a
  # year the calendar has no first day for.
  defp days_in_years(year, years, calendar) when is_integer(year) do
    days_between(
      Calendar.first_day(calendar, year: year),
      Calendar.first_day(calendar, year: year + years)
    )
  end

  defp days_in_years(_no_year, _years, _calendar) do
    nil
  end

  defp days_between({:ok, first_day}, {:ok, next_first_day}) do
    next_first_day - first_day
  end

  defp days_between(_first, _next) do
    nil
  end

  defp units_of_days(_unit, nil, _calendar) do
    nil
  end

  defp units_of_days(:day, days, _calendar) do
    days
  end

  defp units_of_days(:week, days, calendar) do
    week = Calendar.days_in_week(calendar)

    if rem(days, week) == 0 do
      div(days, week)
    else
      nil
    end
  end

  defp units_of_days(unit, days, _calendar) when unit in [:hour, :minute, :second] do
    days * div(@day, Unit.ticks(unit))
  end

  defp units_of_days(_unit, _days, _calendar) do
    nil
  end

  # The unit and interval of a cadence of one unit, every n months.
  defp cadence_interval(%Tempo{form: {:span, _from, %Duration{units: [{unit, n}]}}}) do
    {unit, n}
  end

  defp cadence_interval(_first) do
    nil
  end

  # A rule's repeating intervals are whole periods of its cadence's unit, the
  # first the one its start is in (RFC 5545's weeks and months, ISO 8601-2's
  # eligible intervals); occurrences before the start are not counted. A start
  # written to a wider unit than the cadence's (a date, of an hourly rule)
  # begins in the first of them: left as it is, each period would be written to
  # its unit, and the rule would select in the first hour of a day alone.
  defp aligned(
         %Tempo{
           form:
             {:span, %Tempo{form: {:value, _}} = from, %Duration{units: [{unit, _}]} = cadence}
         } = first
       ) do
    case Shift.trunc(from, unit) do
      {:ok, ^from} -> %{first | form: {:span, first_period_of(from, unit), cadence}}
      {:ok, truncated} -> %{first | form: {:span, truncated, cadence}}
      {:error, _} -> first
    end
  end

  defp aligned(first) do
    first
  end

  # The first period of a unit in a value on a line; one on a cycle is its own.
  defp first_period_of(from, unit) do
    case {Spans.frame(from), Spans.extent(from)} do
      {{:cycle, _coarsest}, _extent} ->
        from

      {_line, {:ok, {start, _stop}}} when is_integer(start) ->
        %{from | form: {:value, Shift.period_units(start, unit, Spans.frame_of(from))}}

      _open_or_none ->
        from
    end
  end

  # Of a repeating interval of several units (every second week), the first
  # unit is the one the rule selects in, as RFC 5545's INTERVAL has it.
  defp eligible(
         %Tempo{form: {:span, %Tempo{} = from, _}} = period,
         %Tempo{form: {:span, %Tempo{form: {:value, _}}, %Duration{units: [{unit, n}]}}}
       )
       when n > 1 do
    %{period | form: {:span, from, %Duration{units: [{unit, 1}]}}}
  end

  defp eligible(period, _first) do
    period
  end

  # Whether a rule repeats by an interval of several units, selecting in the
  # first unit of each (`eligible/2`).
  defp by_interval?(%Tempo{
         form: {:span, %Tempo{form: {:value, _}}, %Duration{units: [{_unit, n}]}}
       })
       when n > 1 do
    true
  end

  defp by_interval?(_first) do
    false
  end

  # A period whose extent its building gave keeps it, unless the rule
  # selects in the first unit of a longer repeat; the start of the next
  # period, where its building reckoned it, goes on with it.
  defp eligible_at({period, extent, carried}, first) do
    case eligible(period, first) do
      ^period when not is_nil(extent) -> {period, extent, carried}
      narrowed -> {narrowed, period_extent(narrowed), carried}
    end
  end

  defp start_of_rule(%Tempo{form: {:value, _}} = from) do
    case Spans.extent(from) do
      {:ok, {start, _}} when is_integer(start) -> start
      _ -> 0
    end
  end

  defp start_of_rule(_from) do
    0
  end

  # The start's finer units join the parts that pick the occurrences: the
  # rule's own, or those of a selection whose windows are the occurrences.
  defp with_inherited(rule, []) do
    rule
  end

  defp with_inherited([selection: parts, window: window], inherited) do
    [selection: with_inherited(parts, inherited), window: window]
  end

  # A weekday a week takes from the start is written after the week, before
  # any time of day the rule names.
  defp with_inherited(rule, [{:day_of_week, _day} = weekday | finer]) do
    {to_week, times} = Enum.split_while(rule, fn {unit, _held} -> not Unit.clock?(unit) end)
    to_week ++ [weekday | times] ++ finer
  end

  defp with_inherited(rule, inherited) do
    rule ++ inherited
  end

  defp picking(selection: parts, window: _window) do
    picking(parts)
  end

  defp picking(rule) do
    rule
  end

  # A domain (a set in the start's place) gives its members as the periods;
  # a start gives the cadence's repeating intervals.
  defp rule_periods(first, %Tempo{form: form} = domain, recurrence, options)
       when elem(form, 0) in [:all, :when] do
    cond do
      Exclusions.only_exclusions?(domain) or Exclusions.every_year?(domain) ->
        rule_periods(%{first | form: put_elem(first.form, 1, :open)}, :open, recurrence, options)

      match?(%Tempo{}, range_start(domain)) ->
        steps(aligned(stepped_first(first, range_start(domain))), recurrence)

      true ->
        each_member(domain, first, recurrence, options)
    end
  end

  # A rule with no start (`R/../P1Y/F…`) has the cadence's periods the window runs through.
  defp rule_periods(
         %Tempo{form: {:span, :open, %Duration{units: [{unit, n}]}}} = first,
         :open,
         recurrence,
         options
       ) do
    case Spans.window_extent(options[:within]) do
      {:ok, {start, stop}} when is_integer(start) and is_integer(stop) ->
        # The window says where; the periods are of the rule's own calendar.
        frame = %{Spans.frame_of(options[:within]) | calendar: first.calendar}
        anchor = %{first | form: {:value, Shift.period_units(start, unit, frame)}}
        step = %Duration{units: [{unit, n}]}
        steps(%{first | form: {:span, anchor, step}}, recurrence)

      _none ->
        {:error, conversion(recurrence, :unbounded)}
    end
  end

  defp rule_periods(first, _from, recurrence, _options) do
    steps(first, recurrence)
  end

  # A domain that is one range (`{1848Y..}`) is stepped through from its
  # start by the cadence, to its end.
  defp stepped_first(first, nil) do
    first
  end

  defp stepped_first(first, %Tempo{} = start) do
    %{first | form: put_elem(first.form, 1, start)}
  end

  defp range_start(%Tempo{form: {:all, [%Tempo{form: {:span, %Tempo{} = from, _to}}]}}) do
    from
  end

  # A filter of years on a range (`{2000Y..}e`) is of the range's periods.
  defp range_start(%Tempo{form: {:when, %Tempo{} = inner, [years: _filter]}}) do
    range_start(inner)
  end

  defp range_start(_domain) do
    nil
  end

  defp in_range_years(stream, %Tempo{form: {:when, %Tempo{} = inner, [years: filter]}}, calendar) do
    if not is_nil(range_start(inner)) or Exclusions.every_year?(inner) do
      Stream.filter(stream, &Exclusions.in_years?(&1.span, filter, calendar))
    else
      stream
    end
  end

  defp in_range_years(stream, _from, _calendar) do
    stream
  end

  defp to_range_end(
         stream,
         %Tempo{form: {:all, [%Tempo{form: {:span, %Tempo{}, %Tempo{} = to}}]}}
       ) do
    case Spans.end_position(to) do
      {:ok, stop} when is_integer(stop) ->
        Stream.take_while(stream, fn %Placed{start: start} -> start < stop end)

      _ ->
        stream
    end
  end

  defp to_range_end(stream, %Tempo{form: {:when, %Tempo{} = inner, [years: _filter]}}) do
    to_range_end(stream, inner)
  end

  defp to_range_end(stream, _from) do
    stream
  end

  # A count counts from the domain's first member, so a counted recurrence
  # takes all of a domain that has an end, and the window the occurrences.
  defp each_member(domain, first, recurrence, options) do
    options = domain_window(options, recurrence)

    with {:ok, members} <- Spans.spans(domain, options) do
      periods = Stream.flat_map(members, &cadence_periods(&1, first, options))
      {:ok, {:each, on_steps(periods, domain_start(domain), first, recurrence)}}
    end
  end

  # A range in a domain (`{..2019Y,2021Y..}`) is each period of the cadence
  # it holds, from the first the window reaches, as a domain of one range is;
  # a year or a set of years is its periods already.
  defp cadence_periods(
         %Tempo{form: {:span, _from, _to}} = range,
         %Tempo{form: {:span, _domain, %Duration{units: [{unit, _n}]}}},
         options
       ) do
    case Children.walk(range, unit, []) do
      {:ok, periods} -> from_window(periods, options[:within])
      {:error, _} -> [range]
    end
  end

  defp cadence_periods(member, _first, _options) do
    [member]
  end

  defp from_window(periods, nil) do
    periods
  end

  defp from_window(periods, window) do
    case Spans.window_extent(window) do
      {:ok, {start, _stop}} when is_integer(start) ->
        Stream.drop_while(periods, &Spans.ends_by?(&1, start))

      _none ->
        periods
    end
  end

  # A cadence of several units steps through a domain from its first period:
  # `R/{1848Y..}/P4Y/F…` is every fourth year from 1848.
  defp on_steps(
         members,
         %Tempo{} = start,
         %Tempo{form: {:span, _domain, %Duration{units: [{_unit, n}]} = cadence}} = first,
         recurrence
       )
       when n > 1 do
    case steps(%{first | form: {:span, start, cadence}}, recurrence) do
      {:ok, {:steps, period_at}} -> Stream.filter(members, &on_step?(&1, period_at))
      _no_steps -> members
    end
  end

  defp on_steps(members, _start, _first, _recurrence) do
    members
  end

  # The domain's members a window reaches: every one where the rule is
  # counted, as the count counts from the first; and the year before the
  # window too where an occurrence may run on into it from the period before
  # (a holiday from 19 December into January).
  defp domain_window(options, %Tempo{form: {:every, _first, count, _rule}})
       when is_integer(count) do
    Keyword.delete(options, :within)
  end

  defp domain_window(options, %Tempo{form: {:every, _first, bound, rule}}) do
    if carried_back(bound, rule) == 1 do
      Spans.widened(options)
    else
      options
    end
  end

  defp on_step?(member, period_at) do
    start = Spans.start_position(member)
    Spans.start_position(period_at.(index_at(start, period_at, 0, 0))) == start
  end

  # Where a domain's first period begins, if it has a first.
  defp domain_start(%Tempo{form: {:all, [first | _]}}) do
    first_start(first)
  end

  defp domain_start(_domain) do
    nil
  end

  defp first_start(%Tempo{form: {:span, %Tempo{} = from, _to}}) do
    from
  end

  defp first_start(%Tempo{form: {:value, _}} = value) do
    case Spans.spans(value, []) do
      {:ok, spans} ->
        spans
        |> Enum.take(1)
        |> Enum.map(&elem(&1.form, 1))
        |> List.first()

      {:error, _} ->
        nil
    end
  end

  defp first_start(_member) do
    nil
  end

  # A domain of exclusions alone (`R/^2022Y/P1Y/F…`) names no period of its
  # own: the window gives the periods, and what the exclusions name is left out.
  # The cadence's periods by number: the first, and each a cadence on.
  defp steps(%Tempo{form: {:span, from, to}} = first, recurrence) do
    with {:ok, [base]} <- one_base(first, recurrence),
         {:ok, cadence} <- cadence(from, to, base, recurrence) do
      # `{:with_extent, k, carried}` gives the period with the extent it was
      # built from, where that is known, so that a walk need not reckon it
      # again, and with the start of the period after it for the walk to
      # hand back as `carried` when it asks for that period.

      # Every period is the first moved by whole cadences, so where the
      # first starts is placed once for the walk and not at every step.
      first_start = start_extent(base)

      {:ok,
       {:steps,
        fn
          {:with_extent, k, carried} ->
            occurrence_at(
              base,
              {from, to},
              cadences(cadence, k),
              {recurrence, k, first_start, carried}
            )

          k ->
            occurrence(base, {from, to}, cadences(cadence, k), recurrence)
        end}}
    end
  end

  # A rule's periods are stepped from one first span: a start that names
  # several is refused by name.
  defp one_base(first, recurrence) do
    with {:ok, bases} <- Spans.spans(first, []) do
      case Enum.take(bases, 2) do
        [base] -> {:ok, [base]}
        _none_or_several -> {:error, conversion(recurrence, :several)}
      end
    end
  end

  defp inherited_units(%Tempo{form: {:value, _units}} = from, rule, first) do
    case picking(rule) do
      [] -> place_of_start(from, period_unit(first))
      rule -> unnamed_units(from, rule, first)
    end
  end

  defp inherited_units(_from, _rule, _first) do
    []
  end

  # A rule that names nothing is at its start's own place in each period
  # (ISO 8601-2 §13.6.3): the day of the month in a rule of months, the
  # weekday in one of weeks. A start written on another axis than a date's
  # (a day of the year, a quarter) is read as the date it is or begins on.
  defp place_of_start(%Tempo{form: {:value, units}} = from, :week) do
    if Unit.resolution(units) == :week do
      []
    else
      [{:day_of_week, Tempo.day_of_week(first_day(from))} | Unit.clock_units(units)]
    end
  end

  defp place_of_start(%Tempo{form: {:value, units}} = from, unit) do
    %Tempo{form: {:value, units}} =
      if Enum.all?(Unit.date_units(units), fn {held, _} -> held in [:year, :month, :day] end) do
        from
      else
        first_day(from)
      end

    Enum.filter(units, fn {finer, _held} -> Unit.compare(finer, unit) == :gt end)
  end

  defp first_day(%Tempo{form: {:value, units}} = from) do
    day = Shift.period_units(Spans.start_position(from), :day, Spans.frame_of(from))
    %{from | form: {:value, day ++ Unit.clock_units(units)}}
  end

  defp unnamed_units(%Tempo{form: {:value, units}} = from, rule, first) do
    rule_parts =
      rule
      |> with_nested()
      |> Keyword.take(@rule_units)

    finest =
      case rule_parts do
        [] -> :day
        parts -> Unit.grain(Unit.resolution(parts))
      end

    finest = finer_of(finest, cadence_unit(first))

    units
    |> Enum.filter(fn {unit, _} ->
      Unit.compare(Unit.grain(unit), finest) == :gt and not Keyword.has_key?(rule, unit)
    end)
    |> weekday_of_week(rule, from)
  end

  # What a rule names includes what a selection within it names: the last
  # Sunday of October names a day, and takes no day from the start.
  defp with_nested(rule) do
    Enum.flat_map(rule, fn
      {:selection, nested} -> with_nested(nested)
      {:all, each} -> Enum.flat_map(each, &with_nested/1)
      part -> [part]
    end)
  end

  # A rule whose parts are coarser than its cadence keeps the periods they
  # name (`FREQ=DAILY;BYMONTH=1` is each day of January), so its start gives
  # it only what is finer than a period.
  defp finer_of(unit, nil) do
    unit
  end

  defp finer_of(unit, cadence) do
    if Unit.compare(cadence, unit) == :gt do
      cadence
    else
      unit
    end
  end

  # The unit of a rule's periods: that of its cadence, written as one unit.
  defp period_unit(%Tempo{form: {:span, _from, %Duration{units: [{unit, _}]}}}) do
    unit
  end

  defp period_unit(_first) do
    nil
  end

  defp cadence_unit(%Tempo{form: {:span, _from, %Duration{units: [{unit, _}]}}})
       when unit in [:year, :month, :day, :hour, :minute, :second] do
    unit
  end

  defp cadence_unit(_first) do
    nil
  end

  # A rule that names a week and no day of it takes the day of the week its
  # start falls on, where a rule of months takes the start's day of the month.
  defp weekday_of_week(inherited, rule, from) do
    weekday = Tempo.day_of_week(from)

    if Keyword.has_key?(rule, :week) and not Keyword.has_key?(rule, :day_of_week) and
         is_integer(weekday) do
      [{:day_of_week, weekday} | Keyword.delete(inherited, :day)]
    else
      inherited
    end
  end

  # The matcher picks in a placed period where the rule is plain and the
  # period is one it can test; the engine picks everywhere else.
  defp in_rule_period(%Placed{} = period, %{matcher: %Matcher{} = matcher} = walk) do
    case Matcher.in_period(matcher, period) do
      {:ok, picked} -> picked
      :engine -> in_rule_period(period, %{walk | matcher: nil})
    end
  end

  defp in_rule_period(period, %{parts: parts, options: options, first: first}) do
    case picked_in(period, parts, options, cadence_unit(first)) do
      {:ok, picked} ->
        Enum.flat_map(picked, fn value ->
          value
          |> no_wider(period, cadence_unit(first))
          |> with_extent(period)
        end)

      {:error, _} ->
        []
    end
  end

  # A window is opened from what is selected. Where that is no finer than a
  # day and the periods are of the clock, it is opened from the period, as
  # the period is what is selected with no window (`no_wider/3`).
  defp picked_in(period, [selection: [_ | _] = parts, window: window] = rule, options, unit)
       when unit in [:hour, :minute, :second] do
    if Enum.all?(parts, fn {part, _held} -> part in @rule_units and not Unit.clock?(part) end) do
      with {:ok, [_ | _]} <- Select.in_period(period, parts, options),
           do: Select.in_period(period, [selection: [], window: window], options)
    else
      Select.in_period(period, rule, options)
    end
  end

  defp picked_in(period, rule, options, _unit) do
    Select.in_period(period, rule, options)
  end

  # An hour on a day the parts name is that hour, not its day: an hourly rule
  # of Mondays is each hour of a Monday.
  defp no_wider(
         %Tempo{form: {:value, [_ | _] = units}} = value,
         period,
         unit
       )
       when unit in [:hour, :minute, :second] do
    %Tempo{form: {:span, %Tempo{form: {:value, period_units}} = from, _to}} = spanned(period)

    if Unit.resolution(period_units) == unit and
         Unit.compare(Unit.grain(Unit.resolution(units)), :day) != :gt do
      %{from | qualifications: value.qualifications}
    else
      value
    end
  end

  defp no_wider(picked, _period, _unit) do
    picked
  end

  defp spanned(%Placed{span: period}) do
    period
  end

  defp spanned(period) do
    period
  end

  # A span of two values picked whole is where the walk placed it.
  defp with_extent(
         %Tempo{form: {:span, %Tempo{}, %Tempo{}}} = period,
         %Placed{span: period} = placed
       ) do
    [placed]
  end

  defp with_extent(picked, _period) do
    with_extent(picked)
  end

  # An occurrence with its place: a value picked is the span it covers.
  defp with_extent(%Tempo{form: {:value, _}} = value) do
    case Spans.extent(value) do
      {:ok, {start, stop} = extent} when is_integer(start) and is_integer(stop) ->
        [Placed.new(Spans.span_of(value, stop), extent)]

      {:error, exception} ->
        raise exception
    end
  end

  defp with_extent(picked) do
    occurrence = as_span_or_self(picked)

    case Spans.extent(occurrence) do
      {:ok, {start, stop} = extent} when is_integer(start) and is_integer(stop) ->
        [Placed.new(occurrence, extent)]

      _open ->
        []
    end
  end

  # A window from a selected value, with its end written as a value.
  defp as_span_or_self(%Tempo{form: {:span, %Tempo{}, %Duration{}}} = span) do
    case Spans.resolved(span, []) do
      {:ok, resolved} -> resolved
      {:error, _} -> span
    end
  end

  defp as_span_or_self(other) do
    other
  end

  # ── Recurrences ───────────────────────────────────────────────────────

  @doc """
  The occurrences of a recurrence with no rule: the first span moved by n
  cadences for each n, scaled from the first so a month's cadence from the
  31st lands right on every occurrence; a count, an until value or a
  window bounds it, and with none it runs on.
  """
  @spec occurrences(Tempo.t(), term(), Tempo.t(), keyword()) ::
          {:ok, Enumerable.t()} | {:error, Exception.t()}
  def occurrences(%Tempo{form: {:span, from, to}} = first, bound, recurrence, options) do
    with {:ok, bases} <-
           Spans.placed(%{first | form: {:span, from, to}}, Keyword.delete(options, :within)),
         {:ok, bases} <- Limit.take(bases, recurrence) do
      each_base(bases, from, to, bound, recurrence, options)
    end
  end

  # A first span that names one span is the series; one that names several
  # (a set or a mask in an end, `R3/2026Y6M{1,15}D/P1M`) is each span's
  # series, merged in the order of time.
  defp each_base([%Placed{span: base}], from, to, bound, recurrence, options) do
    series(base, from, to, bound, recurrence, options)
  end

  defp each_base(bases, _from, to, bound, recurrence, options) do
    bases
    |> Enum.reduce_while({:ok, []}, fn %Placed{span: %Tempo{form: {:span, from, _}} = base},
                                       {:ok, streams} ->
      case series(base, from, to, bound, recurrence, options) do
        {:ok, stream} -> {:cont, {:ok, [stream | streams]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, streams} ->
        {:ok,
         streams
         |> Enum.reverse()
         |> Spans.merged()}

      error ->
        error
    end
  end

  defp series(base, from, to, bound, recurrence, options) do
    with {:ok, cadence} <- cadence(from, to, base, recurrence),
         {:ok, indexes} <- indexes(from, bound, recurrence),
         {:ok, until} <- until_position(bound) do
      # Each occurrence is made with its extent, as a rule's periods are
      # (`occurrence_at/4`): where the first starts placed once, and where
      # each next starts carried to it. The extents bound and order the
      # occurrences, which are handed back without them.
      first_start = start_extent(base)

      stream =
        indexes
        |> Stream.transform(nil, fn n, carried ->
          {occurrence, extent, carried} =
            occurrence_at(
              base,
              {from, to},
              cadences(cadence, n),
              {recurrence, n, first_start, carried}
            )

          {[placed_occurrence(occurrence, extent)], carried}
        end)
        |> each_landing(Spans.frame(base))
        |> Stream.map(&with_metadata(&1, recurrence.metadata))
        |> bounded(bound, until, options)

      {:ok, stream}
    end
  end

  # A cycle comes round to where it was, and each time is an occurrence:
  # nine o'clock, a day on, is nine o'clock again.
  defp each_landing(occurrences, {:cycle, _coarsest}) do
    occurrences
  end

  defp each_landing(occurrences, _line) do
    Stream.dedup_by(occurrences, &landing/1)
  end

  # An occurrence at the extent its building gave, or placed once where it
  # gave none: an extent on a line, and on a cycle; none where an end is open.
  defp placed_occurrence(occurrence, {_, _} = extent) do
    Placed.new(occurrence, extent)
  end

  defp placed_occurrence(occurrence, nil) do
    case Spans.extent(occurrence) do
      {:ok, {start, stop}} when is_integer(start) and is_integer(stop) ->
        Placed.new(occurrence, {start, stop})

      _open_or_none ->
        Placed.new(occurrence, {nil, nil})
    end
  end

  # Where an occurrence starts. Two steps that land on one start (the second
  # having stepped over a day the clock left out) are one occurrence; one
  # with no start is its own.
  defp landing(%Placed{start: start}) when is_integer(start) do
    start
  end

  defp landing(%Placed{}) do
    make_ref()
  end

  # The position occurrences start before to be kept. An until value bounds a
  # recurrence in an inclusive manner (RFC 5545 section 3.3.10): written to a
  # date it is read through, and written to a time of day an occurrence that
  # starts on it is the last, so the position is the tick after it. A count
  # or none has no position.
  defp until_position(%Tempo{} = until) do
    with {:ok, position} <- Spans.end_position(until) do
      if Spans.clock_resolution?(until) do
        {:ok, position + 1}
      else
        {:ok, position}
      end
    end
  end

  defp until_position(_count_or_infinity) do
    {:ok, nil}
  end

  # Forward from the start, or, when the start is a duration, back from the end in order.
  defp indexes(%Duration{}, bound, recurrence) do
    with {:ok, backwards} <- backward_indexes(bound, recurrence),
         do: {:ok, Enum.map(backwards, &(-&1))}
  end

  defp indexes(_from, _bound, _recurrence) do
    {:ok, Stream.iterate(0, &(&1 + 1))}
  end

  # The cadence scaled to the nth occurrence, to the one after it and to the one before.
  defp cadences(cadence, n) do
    {Spans.scaled(cadence, n), Spans.scaled(cadence, n + 1), Spans.scaled(cadence, n - 1)}
  end

  # The nth occurrence. A first span written with a length is one of a series
  # of consecutive spans (ISO 8601-1 3.1.1.11), each ending where the next
  # starts: both of its ends are the first's moved by whole cadences, so a
  # month from 31 January ends on 28 February and the next on 31 March. A
  # first span of two values is moved whole.
  defp occurrence(base, _ends, {%Duration{units: []}, _next, _previous}, _recurrence) do
    base
  end

  # A length of more than a turn of the clock, with no date, is kept as the
  # length it is (`T9H/PT25H`), and its start alone is moved.
  defp occurrence(
         %Tempo{form: {:span, from, %Duration{} = length}} = base,
         _ends,
         {step, _next, _previous},
         recurrence
       ) do
    %{base | form: {:span, moved_value(from, step, :start, base, recurrence), length}}
  end

  defp occurrence(
         %Tempo{form: {:span, from, to}} = base,
         {_, %Duration{} = duration},
         {step, next, _previous},
         recurrence
       ) do
    moved = moved_value(from, step, :start, base, recurrence)
    {:ok, {start, _}} = Spans.extent(moved)
    {:ok, {stop, _}} = Spans.extent(moved_value(from, next, :start, base, recurrence))
    stop = later(stop, start, duration, base, recurrence)
    %{base | form: {:span, moved, Spans.value_at(stop, to, :end, base)}}
  end

  defp occurrence(
         %Tempo{form: {:span, from, to}} = base,
         {%Duration{}, _},
         {step, _next, previous},
         recurrence
       ) do
    {:ok, start} = Spans.end_position(moved_value(to, previous, :end, base, recurrence))

    %{
      base
      | form:
          {:span, Spans.value_at(start, from, :start, base),
           moved_value(to, step, :end, base, recurrence)}
    }
  end

  defp occurrence(
         %Tempo{form: {:span, from, to}} = base,
         _ends,
         {step, _next, _previous},
         recurrence
       ) do
    %{
      base
      | form:
          {:span, moved_value(from, step, :start, base, recurrence),
           moved_value(to, step, :end, base, recurrence)}
    }
  end

  # A span written with a length knows its extent as it is built: where it
  # starts, and where the next starts. The next start is handed back with
  # the occurrence, `{k + 1, value, start}`, for the walk to give when it
  # asks for the period after.
  defp occurrence_at(
         %Tempo{form: {:span, from, to}} = base,
         {_, %Duration{} = duration},
         {%Duration{units: [_ | _]} = step, next, _previous},
         {recurrence, k, first_start, carried}
       ) do
    {moved, start} =
      start_at(carried, k, fn -> moved_from(first_start, from, step, :start, base, recurrence) end)

    {moved_next, next_start} =
      reckoned(fn -> moved_from(first_start, from, next, :start, base, recurrence) end)

    stop = later(next_start, start, duration, base, recurrence)

    {%{base | form: {:span, moved, Spans.value_at(stop, to, :end, base)}}, {start, stop},
     {k + 1, moved_next, next_start}}
  end

  defp occurrence_at(base, ends, cadences, {recurrence, _k, _first_start, _carried}) do
    {occurrence(base, ends, cadences, recurrence), nil, nil}
  end

  defp start_extent(%Tempo{form: {:span, %Tempo{} = from, _to}}) do
    Spans.extent(from)
  end

  defp start_extent(_base) do
    nil
  end

  # The start of the kth period and where it starts: the one the period
  # before it reckoned and carried, where it is the kth, or reckoned now.
  defp start_at({k, value, start}, k, _moved) do
    {value, start}
  end

  defp start_at(_other_or_none, _k, moved) do
    reckoned(moved)
  end

  defp reckoned(moved) do
    value = moved.()
    {:ok, {start, _}} = Spans.extent(value)
    {value, start}
  end

  # Where the next occurrence starts, when that is later; where it is not (the
  # next step lands on the same start past a day a clock left out, or a cycle
  # comes round), the occurrence's own length from its start.
  defp later(stop, start, _duration, _base, _recurrence) when stop > start do
    stop
  end

  defp later(_stop, start, duration, base, recurrence) do
    {:ok, stop} = Spans.shifted(start, duration, Spans.frame_of(base), recurrence)
    stop
  end

  defp backward_indexes(count, _recurrence) when is_integer(count) do
    {:ok, Enum.to_list((count - 1)..0//-1)}
  end

  defp backward_indexes(_bound, recurrence) do
    {:error, conversion(recurrence, :unbounded)}
  end

  # A count counts from the sequence's start and an until ends it; of the
  # occurrences either leaves, a window keeps those that overlap it.
  defp bounded(stream, count, _until, options) when is_integer(count) do
    stream
    |> Stream.take(count)
    |> Spans.windowed(options)
  end

  defp bounded(stream, %Tempo{}, until, options) do
    stream
    |> Stream.take_while(fn occurrence -> Spans.starts_before?(occurrence, until) end)
    |> Spans.windowed(options)
  end

  # With no end of its own a sequence is its occurrences that overlap the window.
  defp bounded(stream, :infinity, _until, options) do
    Spans.windowed(stream, options)
  end

  @doc """
  What a recurrence steps by: its written duration, or the length of a first
  repeat written with two ends, in days for ends written to a calendar unit
  and in seconds for ends with a time of day or on a cycle.
  """
  @spec step(Tempo.t()) :: {:ok, Duration.t()} | {:error, Exception.t()}
  def step(%Tempo{form: {:every, %Tempo{form: {:span, from, to}} = first, _, _}} = recurrence) do
    if match?(%Tempo{}, from) and match?(%Tempo{}, to) do
      with {:ok, [base]} <- one_base(first, recurrence),
           do: cadence(from, to, base, recurrence)
    else
      cadence(from, to, first, recurrence)
    end
  end

  @doc """
  Where the first of a recurrence's intervals starts and how long it is: its
  written duration, else the exact length between its ends. One written to
  its end starts that long before it.
  """
  @spec first_occurrence(Tempo.t()) ::
          {:ok, Tempo.t() | :open, Duration.t()} | {:error, Exception.t()}
  def first_occurrence(%Tempo{form: {:span, %Duration{} = length, %Tempo{}}} = first) do
    with {:ok, [base]} <- one_base(first, first) do
      %Tempo{form: {:span, from, _to}} = spanned(base)
      {:ok, from, length}
    end
  end

  def first_occurrence(%Tempo{form: {:span, from, %Duration{} = length}})
      when not is_struct(from, Duration) do
    {:ok, from, length}
  end

  def first_occurrence(%Tempo{form: {:span, %Tempo{} = from, %Tempo{} = to}} = first) do
    with {:ok, [base]} <- one_base(first, first),
         {:ok, length} <- cadence(from, to, base, first),
         {:ok, length} <- Duration.canonical(length, largest: largest_unit(length)) do
      {:ok, from, length}
    end
  end

  def first_occurrence(first) do
    {:error, conversion(first, :open)}
  end

  # An exact length is written in hours, and one of whole days in days.
  defp largest_unit(%Duration{units: [{:day, _days}]}) do
    :day
  end

  defp largest_unit(_elapsed) do
    :hour
  end

  # The cadence of a recurrence: its written duration, else the length of its first span in days or ticks.
  defp cadence(%Duration{} = duration, _to, _base, _recurrence) do
    {:ok, duration}
  end

  defp cadence(_from, %Duration{} = duration, _base, _recurrence) do
    {:ok, duration}
  end

  defp cadence(from, to, base, recurrence) do
    with {:ok, {start, stop}} <- Spans.extent(base) do
      cond do
        is_nil(start) or is_nil(stop) ->
          {:error, conversion(recurrence, :open)}

        match?({:cycle, _}, Spans.frame(base)) ->
          {:ok, elapsed(stop - start)}

        Spans.clock_resolution?(from) or Spans.clock_resolution?(to) ->
          {:ok, elapsed(stop - start)}

        true ->
          {:ok, %Duration{units: [day: div(stop - start, @day)]}}
      end
    end
  end

  # Ticks as seconds, and what is left of a second as its microseconds: a
  # cadence of no length would never leave the first repeat.
  defp elapsed(ticks) do
    second = Unit.ticks(:second)

    case rem(ticks, second) do
      0 -> %Duration{units: [second: div(ticks, second)]}
      left -> %Duration{units: [second: div(ticks, second), microsecond: {left, 6}]}
    end
  end

  defp moved_value(%Tempo{} = value, duration, kind, span, recurrence) do
    moved_from(Spans.extent(value), value, duration, kind, span, recurrence)
  end

  # A value moved by a duration from where it is, its extent given.
  defp moved_from({:ok, {start, stop}}, value, duration, kind, span, recurrence) do
    position =
      if kind == :end and not Spans.clock_resolution?(value) do
        stop
      else
        start
      end

    {:ok, moved} = Spans.shifted(position, duration, Spans.frame_of(span), recurrence)
    Spans.value_at(moved, value, kind, span)
  end

  defp conversion(expression, reason) do
    ConversionError.exception(value: expression, reason: reason)
  end
end
