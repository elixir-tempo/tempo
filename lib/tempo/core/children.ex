defmodule Tempo.Children do
  @moduledoc false

  # What `Enum` yields for an expression (law 6) and its readings. A
  # singular expression's children are its values one unit below its
  # resolution, walked lazily; a plural one's are its members. The
  # readings of an expression are the values an uncertain one may be, for
  # `Tempo.certainty/3`: each margin's year, each member of a one-of set.

  # ── Children (law 6) ──────────────────────────────────────────────────

  alias Tempo.Calendar
  alias Tempo.ConversionError
  alias Tempo.Duration
  alias Tempo.Expand
  alias Tempo.Limit
  alias Tempo.Parts
  alias Tempo.Placed
  alias Tempo.Scale
  alias Tempo.Season
  alias Tempo.Spans
  alias Tempo.Unit
  alias Tempo.Walk
  alias Tempo.Zone

  @doc """
  What `Enum` yields for an expression (law 6): a singular expression's
  children, the values one unit below its resolution (the finer of its ends'
  for a written span), each a value in the expression's frame; a plural
  expression's members.
  """
  @spec children(Tempo.t(), keyword()) :: {:ok, Enumerable.t()} | {:error, Exception.t()}
  def children(expression, options \\ [])

  def children(%Tempo{} = expression, options) do
    if Spans.singular?(expression) do
      walk(expression, child_unit(expression), options)
    else
      Spans.members(expression, options)
    end
  end

  @doc "The unit one below a singular expression's resolution: what its walk yields when none is named."
  @spec child_unit(Tempo.t()) :: Unit.t() | {:microsecond, 1..6} | nil
  def child_unit(%Tempo{form: {:value, units}}) do
    case List.last(units) do
      {:group, {_nth, [{unit, _size}]}} -> unit
      _ -> below(Unit.resolution(units), units)
    end
  end

  def child_unit(%Tempo{form: {:span, from, to}}) do
    [from, to]
    |> Enum.flat_map(&end_resolution/1)
    |> Enum.max_by(fn {unit, _} -> Unit.rank(unit) || 0 end, fn ->
      nil
    end)
    |> then(fn
      nil -> nil
      {unit, units} -> own(unit, units)
    end)
  end

  defp end_resolution(%Tempo{form: {:value, units}}) do
    [{Unit.resolution(units), units}]
  end

  defp end_resolution(%Duration{units: units}) do
    [
      {units
       |> List.last()
       |> elem(0), units}
    ]
  end

  defp end_resolution(_open) do
    []
  end

  # A value's children are one unit down; a label's are the hours of its day, a group's the units it groups.
  defp below(:microsecond, units) do
    case Keyword.fetch!(units, :microsecond) do
      {_, 6} -> nil
      {_, precision} -> {:microsecond, precision + 1}
    end
  end

  defp below(:second, _units) do
    {:microsecond, 1}
  end

  defp below(unit, _units) when unit in [:day_of_week, :day_of_year] do
    :hour
  end

  defp below(unit, _units) when unit in [:quarter, :season, :traditional_month] do
    :day
  end

  defp below(:group, units) do
    units
    |> Keyword.fetch!(:group)
    |> elem(1)
    |> hd()
    |> elem(0)
  end

  defp below(unit, _units) do
    Unit.child(unit)
  end

  # A span is walked at its own resolution: `2026/2028` by years, `T09/T17` by hours.
  defp own(:microsecond, units) do
    {:microsecond,
     units
     |> Keyword.fetch!(:microsecond)
     |> elem(1)}
  end

  defp own(unit, _units) when unit in [:day_of_week, :day_of_year] do
    :day
  end

  defp own(:traditional_month, _units) do
    :month
  end

  # A meteorological season is whole months; an astronomical one is not.
  defp own(:season, units) do
    if Season.abstract?(Keyword.fetch!(units, :season)) do
      :month
    else
      :day
    end
  end

  defp own(:group, units) do
    units
    |> Keyword.fetch!(:group)
    |> elem(1)
    |> hd()
    |> elem(0)
  end

  defp own(unit, _units) do
    unit
  end

  @doc """
  An expression walked at a unit: a singular expression's extent stepped at
  the unit (`Tempo.Walk`), each step a value in the expression's frame; a
  plural expression's members each walked in turn.
  """
  @spec walk(Tempo.t(), Unit.t() | {:microsecond, 1..6} | nil, keyword()) ::
          {:ok, Enumerable.t()} | {:error, Exception.t()}
  def walk(expression, unit, options)

  def walk(%Duration{} = duration, _unit, _options) do
    {:error, conversion(duration, :bare_duration)}
  end

  def walk(%Tempo{} = expression, nil, _options) do
    {:error, conversion(expression, :nothing_finer)}
  end

  def walk(%Tempo{} = expression, unit, options) do
    if Spans.singular?(expression) do
      with {:ok, {start, stop}} <- Spans.extent(expression),
           :ok <- walkable(start, expression),
           {:ok, steps} <- steps(expression, {start, stop}, unit) do
        {:ok, Stream.map(steps, &stepped(expression, &1))}
      end
    else
      # Each member is walked before any is stepped, so a member that cannot
      # be walked is the error, not a raise part way through the stream.
      with {:ok, members} <- Spans.members(expression, options),
           {:ok, walks} <- walks(members, unit, options) do
        {:ok, Stream.concat(walks)}
      end
    end
  end

  @doc """
  How many values of a unit an expression's walk gives: each one its extent
  touches, a plural expression's members counted in turn. An expression
  with no end has a count only within a window.
  """
  @spec count(Tempo.t(), Unit.t() | {:microsecond, 1..6} | nil, keyword()) ::
          {:ok, non_neg_integer()} | {:error, Exception.t()}
  def count(expression, unit, options) do
    with :ok <- countable(expression, options), do: counted(expression, unit, options)
  end

  # A whole year or month is counted by its calendar, where it can be; any
  # other singular expression on a line from its extent, without its values
  # (`Tempo.Walk.touched/3`); one on a cycle as it is walked; a plural
  # expression member by member, as it is walked.
  defp counted(%Tempo{} = expression, unit, options) when not is_nil(unit) do
    if Spans.singular?(expression) do
      counted_span(expression, unit)
    else
      with {:ok, members} <- Spans.members(expression, options),
           do: counted_members(members, unit, options)
    end
  end

  defp counted(expression, unit, options) do
    with {:ok, walked} <- walk(expression, unit, options), do: {:ok, Enum.count(walked)}
  end

  defp counted_span(expression, unit) do
    case by_calendar(expression, unit) do
      {:ok, count} -> {:ok, count}
      :walk -> counted_extent(expression, unit)
    end
  end

  # A named zone's clock may leave out a day the calendar has (Samoa's 30th
  # of December 2011), so its days are walked.
  defp by_calendar(%Tempo{zone: %Zone{name: name}}, :day) when is_binary(name) do
    :walk
  end

  defp by_calendar(%Tempo{form: {:value, [year: year]}, calendar: calendar}, unit)
       when is_integer(year) and unit in [:month, :day] do
    Calendar.count_in_year(calendar, year, unit)
  end

  defp by_calendar(%Tempo{form: {:value, [year: year, month: month]}, calendar: calendar}, :day)
       when is_integer(year) and is_integer(month) and month > 0 do
    Calendar.count_in_month(calendar, year, month)
  end

  defp by_calendar(_expression, _unit) do
    :walk
  end

  defp counted_extent(expression, unit) do
    with {:ok, {start, stop}} <- Spans.extent(expression),
         :ok <- walkable(start, expression) do
      span_count(Spans.frame(expression), expression, {start, stop}, unit)
    end
  end

  # The clock units of a value on a cycle are counted day by day, without
  # their values: a month of seconds is two and a half million of them.
  defp span_count(
         {:cycle, coarsest},
         %Tempo{form: {:value, units}} = value,
         extent,
         unit
       ) do
    if Spans.clock_unit?(unit) and not Unit.clock?(coarsest) and
         not List.keymember?(units, unit, 0) do
      with {:ok, days} <- cycle_days(value, units, coarsest),
           do: clock_count(days, unit, %{Spans.frame_of(value) | zone: nil, shift: nil})
    else
      with {:ok, steps} <- steps(value, extent, unit), do: {:ok, Enum.count(steps)}
    end
  end

  defp span_count({:cycle, _coarsest}, expression, extent, unit) do
    with {:ok, steps} <- steps(expression, extent, unit), do: {:ok, Enum.count(steps)}
  end

  defp span_count(_line, expression, extent, unit) do
    extent
    |> Walk.touched(unit, Spans.frame_of(expression))
    |> walk_error(expression)
  end

  defp counted_members(members, unit, options) do
    Enum.reduce_while(members, {:ok, 0}, fn member, {:ok, total} ->
      case counted(member, unit, options) do
        {:ok, count} -> {:cont, {:ok, total + count}}
        error -> {:halt, error}
      end
    end)
  end

  # One of several has no one count.
  defp countable(%Tempo{form: {:one, _members}} = one, _options) do
    {:error, conversion(one, :one_of)}
  end

  defp countable(expression, options) do
    if Keyword.has_key?(options, :within) or Parts.bounded?(expression) do
      :ok
    else
      {:error, conversion(expression, :unbounded)}
    end
  end

  # On a line the extent is stepped; on a cycle a value's children come from
  # the calendar's counts, and a span's from the cycle's values run through
  # its end (`12M/2M` is December, January and February).
  defp steps(expression, extent, unit) do
    case Spans.frame(expression) do
      {:cycle, coarsest} ->
        cycle_steps(expression, extent, unit, coarsest)

      _line ->
        Walk.steps(extent, unit, Spans.frame_of(expression))
        |> walk_error(expression)
    end
  end

  # A cycle value is walked at a unit it is written to as itself, or as the
  # coarser value it lies in; at a finer calendar unit by the calendar's
  # counts; and at a clock unit by the clock of each of its days. A cycle span
  # is stepped by the clock through midnight, or through the cycle's own values
  # from its start through its end (`12M/2M` is December, January and February).
  defp cycle_steps(%Tempo{form: {:value, units}} = value, {start, stop}, unit, coarsest) do
    cond do
      Spans.clock_unit?(unit) and Unit.clock?(coarsest) ->
        {:ok, Walk.cycle_clock_steps(start, stop, unit)}

      List.keymember?(Unit.cyclic(units), unit, 0) ->
        {:ok, [through(Unit.cyclic(units), unit)]}

      Spans.clock_unit?(unit) ->
        with {:ok, days} <- cycle_days(value, units, coarsest) do
          {:ok, Stream.flat_map(days, &clock_steps_of(&1, unit, value.calendar))}
        end

      unit == child_unit(value) ->
        cycle_children(value, units, unit, coarsest)

      unit == :day and not Spans.clock_unit?(child_unit(value)) ->
        cycle_days(value, units, coarsest)

      true ->
        {:error, conversion(value, :needs_a_year)}
    end
  end

  defp cycle_steps(%Tempo{form: {:span, from, to}} = span, {start, stop}, unit, coarsest) do
    cond do
      Spans.clock_unit?(unit) and Unit.clock?(coarsest) ->
        {:ok, Walk.cycle_clock_steps(start, stop, unit)}

      unit == coarsest and match?(%Tempo{}, from) and match?(%Tempo{}, to) ->
        with {:ok, children} <-
               Expand.children([], unit, Spans.frame_of(span))
               |> walk_error(span) do
          values = Enum.map(children, &elem(&1, 0))
          {:ok, Enum.map(rotated(values, held(from, unit), held(to, unit)), &[{unit, &1}])}
        end

      true ->
        {:error, conversion(span, :needs_a_year)}
    end
  end

  defp cycle_children(value, units, unit, coarsest) do
    case Expand.children(units, unit, Spans.frame_of(value)) do
      {:ok, children} ->
        {:ok, Enum.map(children, &cycle_child(&1, units, unit, coarsest, value.calendar))}

      {:error, reason} ->
        {:error, conversion(value, reason)}
    end
  end

  # The units of a value from its coarsest through one it is written to.
  defp through(units, unit) do
    {coarser, [own | _finer]} =
      Enum.split_while(units, fn {written, _held} -> written != unit end)

    coarser ++ [own]
  end

  # The days of a value on a cycle, one of which is walked by its clock: a
  # value written to a day or finer is its own, and a coarser one is its
  # calendar children's, down to days. A month whose days its year decides
  # (February) has none to give.
  defp cycle_days(value, units, coarsest) do
    child = child_unit(%{value | form: {:value, units}})

    if Spans.clock_unit?(child) do
      {:ok, [Unit.cyclic(units)]}
    else
      with {:ok, children} <- cycle_children(value, units, child, coarsest),
           do: days_of_each(children, value, coarsest)
    end
  end

  defp days_of_each(children, value, coarsest) do
    Enum.reduce_while(children, {:ok, []}, fn units, {:ok, days} ->
      case cycle_days(value, units, coarsest) do
        {:ok, more} -> {:cont, {:ok, days ++ more}}
        error -> {:halt, error}
      end
    end)
  end

  defp clock_steps_of(units, unit, calendar) do
    {start, stop} = clock_span(units, calendar)

    start
    |> Walk.cycle_clock_steps(stop, unit)
    |> Stream.map(&(day_units(units) ++ &1))
  end

  # A day's, or a time of day's, extent from the midnight its day begins on.
  defp clock_span(units, calendar) do
    {:ok, {start, stop}} = Scale.cycle_span(units, calendar)
    from_midnight = Integer.mod(start, Scale.ticks_per_day())
    {from_midnight, from_midnight + stop - start}
  end

  defp clock_count(days, unit, frame) do
    Enum.reduce_while(days, {:ok, 0}, fn units, {:ok, total} ->
      case Walk.touched(clock_span(units, frame.calendar), unit, frame) do
        {:ok, count} -> {:cont, {:ok, total + count}}
        error -> {:halt, error}
      end
    end)
  end

  defp day_units(units) do
    Enum.reject(units, fn {unit, _held} -> Unit.clock?(unit) end)
  end

  defp held(%Tempo{form: {:value, units}}, unit) do
    Keyword.get(units, unit)
  end

  # A child of a group on a cycle is read back from its place on the cycle (`6M2G10DU` walks `6M11D`).
  defp cycle_child({held, span}, units, unit, coarsest, calendar) do
    case {Keyword.has_key?(units, :group), span} do
      {true, {start, _}} when is_integer(start) ->
        Scale.cycle_units(start, coarsest, unit, calendar)

      _ ->
        Unit.cyclic(units) ++ [{unit, held}]
    end
  end

  # The cycle's values from one through another, running on through the cycle's end.
  defp rotated(values, from, through) do
    rotated =
      values
      |> Stream.cycle()
      |> Stream.drop_while(&(&1 != from))
      |> Enum.take(length(values))

    case Enum.find_index(rotated, &(&1 == through)) do
      nil -> rotated
      index -> Enum.take(rotated, index + 1)
    end
  end

  defp walkable(nil, expression) do
    {:error, conversion(expression, :open)}
  end

  defp walkable(_start, _expression) do
    :ok
  end

  defp walk_error({:ok, steps}, _expression) do
    {:ok, steps}
  end

  defp walk_error({:error, reason}, expression) do
    {:error, conversion(expression, reason)}
  end

  defp walks(members, unit, options) when is_list(members) do
    members
    |> Enum.reduce_while({:ok, []}, fn member, {:ok, walks} ->
      case walk(member, unit, options) do
        {:ok, walk} -> {:cont, {:ok, [walk | walks]}}
        error -> {:halt, error}
      end
    end)
    |> in_order()
  end

  # A set read from a stream, a recurrence with no end among them, is walked
  # as it is read, since its members cannot all be walked first: its first
  # member is walked before any step, the members of one rule being of one
  # shape, and a later member that cannot be walked raises its error where
  # the stream reaches it.
  defp walks(members, unit, options) do
    case Enum.take(members, 1) do
      [] ->
        {:ok, []}

      [first] ->
        with {:ok, _walk} <- walk(first, unit, options),
             do: {:ok, [Stream.flat_map(members, &walked!(&1, unit, options))]}
    end
  end

  defp walked!(member, unit, options) do
    case walk(member, unit, options) do
      {:ok, walk} -> walk
      {:error, exception} -> raise exception
    end
  end

  defp in_order({:ok, walks}) do
    {:ok, Enum.reverse(walks)}
  end

  defp in_order(error) do
    error
  end

  # A step as a value of the expression's frame, keeping the marks on the units it shares with its source.
  defp stepped(source, {:shifted, units, shift}) do
    %{stepped(source, units) | shift: shift}
  end

  defp stepped(%Tempo{form: {:span, from, to}} = span, units) do
    stepped(%{Spans.first_value([from, to]) | metadata: span.metadata}, units)
  end

  defp stepped(%Tempo{form: {:value, own}} = source, units) do
    %Tempo{
      form: {:value, units},
      calendar: source.calendar,
      zone: source.zone,
      shift: source.shift,
      qualifications: shared_marks(source.qualifications, own, units),
      metadata: source.metadata
    }
  end

  defp shared_marks(nil, _own, _units) do
    nil
  end

  defp shared_marks(marks, own, units) do
    kept =
      for {unit, mark} <- marks,
          Keyword.get(own, unit) == Keyword.get(units, unit),
          into: %{},
          do: {unit, mark}

    if kept == %{} do
      nil
    else
      kept
    end
  end

  # ── Readings ──────────────────────────────────────────────────────────

  @doc """
  The readings of an uncertain expression, each as an extent: the members of
  a one-of set, each placing of a year with a margin, each value a mask
  allows; an interval with uncertain ends, each pairing of their readings in
  order. An expression with one reading is its own extent.
  """
  @spec readings(Tempo.t() | Duration.t()) ::
          {:ok, [{Scale.position(), Scale.position()}]} | {:error, Exception.t()}
  def readings(%Tempo{form: {:one, members}}) do
    each_readings(members, &readings/1)
  end

  def readings(%Duration{} = duration) do
    {:error, conversion(duration, :bare_duration)}
  end

  def readings(%Tempo{form: {:value, units}} = value) do
    with {:ok, placings} <- placings(value, units), do: closed_extents(placings, value)
  end

  def readings(%Tempo{form: {:span, from, to}} = span) do
    if margin?(from) or margin?(to) do
      paired_readings(span)
    else
      spans_readings(span)
    end
  end

  # A recurrence with no end has no finite readings to judge.
  def readings(%Tempo{form: {:every, _, :infinity, _}} = recurrence) do
    {:error, conversion(recurrence, :unbounded)}
  end

  # A set, a recurrence or a member with conditions has the readings of the spans it names.
  def readings(%Tempo{} = expression) do
    spans_readings(expression)
  end

  # The extents of each of several, or the first error.
  defp each_readings(expressions, read) do
    Enum.reduce_while(expressions, {:ok, []}, fn expression, {:ok, acc} ->
      case read.(expression) do
        {:ok, extents} -> {:cont, {:ok, acc ++ extents}}
        error -> {:halt, error}
      end
    end)
  end

  # The extent of each expression, placed or not, every one closed at both ends.
  defp closed_extents(expressions, source) do
    each_readings(expressions, &closed_extent(&1, source))
  end

  defp closed_extent(%Placed{start: start, stop: stop}, _source)
       when is_integer(start) and is_integer(stop) do
    {:ok, [{start, stop}]}
  end

  defp closed_extent(%Placed{}, source) do
    {:error, conversion(source, :open)}
  end

  defp closed_extent(expression, source) do
    case Spans.extent(expression) do
      {:ok, {start, stop}} when is_integer(start) and is_integer(stop) -> {:ok, [{start, stop}]}
      {:ok, _open} -> {:error, conversion(source, :open)}
      error -> error
    end
  end

  defp margin?(%Tempo{form: {:value, units}}) do
    Enum.any?(units, &match?({_, {n, [margin: _]}} when is_integer(n), &1))
  end

  defp margin?(_other) do
    false
  end

  # A span with a margin at an end (a year's, so on the line) is each pairing
  # of its ends' readings in order.
  defp paired_readings(%Tempo{form: {:span, from, to}} = span) do
    with {:ok, starts} <- readings(from),
         {:ok, ends} <- readings(to) do
      pairs =
        for {start, _} <- starts,
            stop <- Enum.map(ends, &end_of_reading(&1, to)),
            start < stop,
            do: {start, stop}

      case pairs do
        [] -> {:error, conversion(span, :open)}
        [_ | _] -> {:ok, pairs}
      end
    end
  end

  defp end_of_reading({stop_start, stop_end}, to) do
    if Spans.clock_resolution?(to) do
      stop_start
    else
      stop_end
    end
  end

  # Any other span is the spans it names, each an extent: a plural end gives one for each value.
  defp spans_readings(span) do
    with {:ok, spans} <- Spans.placed(span),
         {:ok, spans} <- Limit.take(spans, span),
         do: closed_extents(spans, span)
  end

  # A year with a margin is each year it may be; a value with a mask or a set each value it allows.
  defp placings(value, units) do
    case Enum.find(units, fn {_, held} -> match?({n, [margin: _]} when is_integer(n), held) end) do
      {unit, {n, [margin: m]}} ->
        {:ok,
         for(
           placed <- (n - m)..(n + m),
           do: %{value | form: {:value, Keyword.put(units, unit, placed)}}
         )}

      nil ->
        single_or_members(value, units)
    end
  end

  defp single_or_members(value, units) do
    if Expand.one_span?(units) do
      {:ok, [value]}
    else
      with({:ok, members} <- Spans.members(value), do: Limit.take(members, value))
    end
  end

  defp conversion(expression, {:no_such_value, _}) do
    ConversionError.exception(value: expression, reason: :no_such_value)
  end

  defp conversion(expression, reason) do
    ConversionError.exception(value: expression, reason: reason)
  end
end
