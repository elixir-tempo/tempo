defmodule Tempo.Spans do
  @moduledoc false

  # The meaning of any expression (section 7.1 of the plan): the ordered
  # sequence of half-open spans it denotes, each a `%Tempo{}` of the `:span`
  # form with concrete value ends, lazily where the sequence is long. Every
  # other core module reads an expression through this one.
  #
  # A value is one span, `[v, next(v))` (law 3), or, with a set, a mask or a
  # group in a unit, each value its units allow (`Tempo.Expand`). A written
  # span runs from the start of its first end to the end of its last when
  # that end is written to a calendar unit and to its start when written to
  # a clock unit (law 9). A set is its members' spans, merged in order of
  # start. A recurrence's occurrences are `Tempo.Recurrence`'s, what a set or
  # a rule leaves out `Tempo.Exclusions`', and what `Enum` yields for an
  # expression, with its readings, `Tempo.Children`'.

  alias Tempo.Calendar
  alias Tempo.Conditions
  alias Tempo.ConversionError
  alias Tempo.Duration
  alias Tempo.Exclusions
  alias Tempo.Expand
  alias Tempo.FrameError
  alias Tempo.IntervalEndpointsError
  alias Tempo.Limit
  alias Tempo.Placed
  alias Tempo.Recurrence
  alias Tempo.Scale
  alias Tempo.Season
  alias Tempo.Select
  alias Tempo.Shift
  alias Tempo.Unit
  alias Tempo.Validate
  alias Tempo.Walk
  alias Tempo.Zone
  alias Tempo.ZoneError

  @day Scale.ticks_per_day()

  # A year of the solar calendars, for looking a year either side.
  @year 366 * @day

  # The units a bound of a window that falls anywhere is written in.
  @moment [
    year: 2000,
    month: 1,
    day: 1,
    hour: 0,
    minute: 0,
    second: 0,
    microsecond: {0, 6}
  ]

  @type frame :: %{
          calendar: module(),
          zone: Zone.t() | nil,
          shift: Zone.shift() | nil,
          frame: Scale.frame()
        }
  @type extent :: {Scale.position() | nil, Scale.position() | nil}

  # ── Frames ────────────────────────────────────────────────────────────

  @doc "The frame an expression lies on: the UTC line, the floating line or a cycle."
  @spec frame(Tempo.t()) :: Scale.frame()
  def frame(%Tempo{form: {:value, units}, zone: zone, shift: shift}) do
    Scale.frame(units, zone, shift)
  end

  def frame(%Tempo{form: {:span, from, to}}) do
    frame(first_value([from, to]))
  end

  # A rule with no start has no date, and may still be written in a zone.
  def frame(%Tempo{form: {:every, %Tempo{form: {:span, :open, _}} = first, _, _}} = rule) do
    if is_nil(rule.zone || first.zone || first.shift) do
      frame(first)
    else
      :utc
    end
  end

  def frame(%Tempo{form: {:every, first, _bound, _rule}}) do
    frame(first)
  end

  # A set's frame is that of its first member with a place of its own: a
  # rule with no start (`R/../P1Y/F…`) takes the frame of what it is beside.
  def frame(%Tempo{form: {kind, [first | _] = members}}) when kind in [:all, :one] do
    members
    |> Enum.map(&member_value/1)
    |> Enum.find(member_value(first), &placed?/1)
    |> frame()
  end

  def frame(%Tempo{form: {:when, member, _conditions}}) do
    frame(member)
  end

  # A set read from a stream takes its frame from its first member.
  def frame(%Tempo{form: {:all, members}}) when not is_list(members) do
    case Enum.take(members, 1) do
      [first] -> frame(first)
      [] -> :floating
    end
  end

  def frame(%Tempo{}) do
    :floating
  end

  # A duration has no place: a set of durations is on no line.
  def frame(%Duration{}) do
    :floating
  end

  defp placed?(%Tempo{form: {:every, %Tempo{form: {:span, :open, _}}, _, _}}) do
    false
  end

  defp placed?(%Tempo{form: {:span, :open, _}}) do
    false
  end

  defp placed?(_member) do
    true
  end

  @doc """
  The first end of a span that is a value, or a value of no units for a
  span open at both ends.
  """
  @spec first_value([Tempo.t() | Duration.t() | :open]) :: Tempo.t()
  def first_value(ends) do
    Enum.find(ends, &match?(%Tempo{}, &1)) || %Tempo{form: {:value, []}}
  end

  # An entry of a set as the value it is, an exclusion among them, for
  # what reads every entry's frame.
  defp member_value({:except, member}) do
    member
  end

  defp member_value(member) do
    member
  end

  @doc """
  Whether the members of a set with no zone of its own lie on one line
  (law 4): a member on the UTC line, in a zone or at a time shift, beside a
  floating one is a `Tempo.FrameError`. A member with no place of its own
  takes the set's, and one with no year lies on a cycle beside either.
  """
  @spec one_line([Tempo.t() | Duration.t() | {:except, Tempo.t()}]) ::
          :ok | {:error, Exception.t()}
  def one_line(members) do
    placed =
      members
      |> Enum.map(&member_value/1)
      |> Enum.filter(&(is_struct(&1, Tempo) and placed?(&1)))

    zoned = Enum.find(placed, &(frame(&1) == :utc))
    floating = Enum.find(placed, &(frame(&1) == :floating))

    if is_nil(zoned) or is_nil(floating) do
      :ok
    else
      {:error, FrameError.exception(a: zoned, b: floating, reason: :floating_and_zoned)}
    end
  end

  @doc """
  A window as an expression's occurrences are looked for in it: on the
  expression's own clock. A floating window beside a zoned expression is read
  in its zone, so that June is the June of that zone, and a zoned window
  beside an expression with a date and no zone is read as its clock shows.
  """
  @spec window_in(Tempo.t() | nil, Tempo.t()) :: Tempo.t() | nil
  def window_in(%Tempo{} = window, %Tempo{} = expression) do
    window_frame = frame(window)

    cond do
      window_frame == :floating and frame(expression) == :utc ->
        on_clock(window, clock_of(expression))

      window_frame == :utc and floating_date?(expression) ->
        on_clock(window, {nil, nil})

      true ->
        window
    end
  end

  def window_in(window, _expression) do
    window
  end

  defp windowed_for(options, expression) do
    case options[:within] do
      %Tempo{} = window -> Keyword.put(options, :within, window_in(window, expression))
      _none -> options
    end
  end

  @doc """
  A rule with no start (`R/../P1D/F…`) on the clock of the window it is
  placed by: it has no place of its own, and takes that of what it is beside,
  as a time of day does. Any other expression is as it was.
  """
  @spec beside(Tempo.t(), Tempo.t() | nil) :: Tempo.t()
  def beside(%Tempo{form: {:every, first, _bound, _rule}} = rule, %Tempo{} = window) do
    if startless?(first) and clock_of(rule) == {nil, nil} and frame(window) == :utc do
      on_clock(rule, clock_of(window))
    else
      rule
    end
  end

  def beside(expression, _window) do
    expression
  end

  # The first repeat of a rule with no start: open, or from every year, or
  # from years left out alone.
  defp startless?(%Tempo{form: {:span, :open, %Duration{}}}) do
    true
  end

  defp startless?(%Tempo{form: {:span, %Tempo{} = domain, %Duration{}}}) do
    Exclusions.only_exclusions?(domain) or Exclusions.every_year?(domain)
  end

  defp startless?(_first) do
    false
  end

  @doc "Whether an expression has a date of its own and no zone to read it in."
  @spec floating_date?(term()) :: boolean()
  def floating_date?(%Tempo{form: {:value, []}}) do
    false
  end

  def floating_date?(%Tempo{form: {:value, _units}} = value) do
    frame(value) == :floating
  end

  def floating_date?(%Tempo{form: {:span, from, to}}) do
    floating_date?(first_value([from, to]))
  end

  def floating_date?(%Tempo{form: {:every, first, _bound, _rule}}) do
    floating_date?(first)
  end

  def floating_date?(%Tempo{form: {:when, member, _conditions}}) do
    floating_date?(member)
  end

  def floating_date?(%Tempo{form: {_all_or_one, members}}) when is_list(members) do
    Enum.any?(members, &floating_date?/1)
  end

  # A set read from a stream is on the line its first member is.
  def floating_date?(%Tempo{form: {_all_or_one, members}}) do
    members
    |> Enum.take(1)
    |> Enum.any?(&floating_date?/1)
  end

  # An exclusion places nothing, and a duration has no place.
  def floating_date?(_exclusion_or_duration) do
    false
  end

  # The zone, or with none the shift, an expression's readings are placed by.
  defp clock_of(%Tempo{form: {:every, first, _bound, _rule}, zone: zone}) do
    {zone || first.zone, frame_of(first).shift || first.shift}
  end

  defp clock_of(%Tempo{form: {:all, [%Tempo{} = first | _]}, zone: nil}) do
    clock_of(first)
  end

  defp clock_of(%Tempo{zone: zone} = expression) do
    {zone, frame_of(expression).shift}
  end

  # An expression with its readings those of a clock: of a zone, of a shift
  # with no zone, or of neither.
  defp on_clock(%Tempo{form: {:value, _}} = value, {nil, shift}) do
    %{value | zone: nil, shift: shift}
  end

  defp on_clock(%Tempo{form: {:value, _}} = value, {zone, _shift}) do
    %{value | zone: zone, shift: nil}
  end

  # A rule with no start has no value to carry its shift, and its first
  # repeat does.
  defp on_clock(%Tempo{form: {:span, :open, %Duration{}}} = first, {zone, shift}) do
    %{on_clock(%{first | form: {:value, []}}, {zone, shift}) | form: first.form}
  end

  defp on_clock(%Tempo{form: {:span, from, to}} = span, {zone, _shift} = clock) do
    %{
      span
      | zone: zone,
        shift: nil,
        form: {:span, end_on_clock(from, clock), end_on_clock(to, clock)}
    }
  end

  defp on_clock(%Tempo{form: {:every, first, bound, rule}} = recurrence, {zone, _} = clock) do
    %{
      recurrence
      | zone: zone,
        form: {:every, end_on_clock(first, clock), end_on_clock(bound, clock), rule}
    }
  end

  defp on_clock(%Tempo{form: {:when, member, conditions}} = expression, {zone, _} = clock) do
    %{expression | zone: zone, form: {:when, end_on_clock(member, clock), conditions}}
  end

  defp on_clock(%Tempo{form: {kind, members}} = set, {zone, _} = clock) when is_list(members) do
    %{set | zone: zone, form: {kind, Enum.map(members, &end_on_clock(&1, clock))}}
  end

  defp on_clock(%Tempo{form: {kind, members}} = set, {zone, _} = clock) do
    %{set | zone: zone, form: {kind, Stream.map(members, &end_on_clock(&1, clock))}}
  end

  defp end_on_clock(%Tempo{} = value, clock) do
    on_clock(value, clock)
  end

  defp end_on_clock({:except, member}, clock) do
    {:except, end_on_clock(member, clock)}
  end

  defp end_on_clock(other, _clock) do
    other
  end

  @doc "The calendar, zone and shift of an expression, as the engine takes them."
  @spec frame_of(Tempo.t()) :: frame()
  def frame_of(%Tempo{form: {:span, from, to}} = span) do
    %{
      calendar: span.calendar,
      zone: span.zone,
      shift: end_shift([from, to]),
      frame: frame(span)
    }
  end

  def frame_of(%Tempo{calendar: calendar, zone: zone, shift: shift} = expression) do
    %{calendar: calendar, zone: zone, shift: shift, frame: frame(expression)}
  end

  defp end_shift(ends) do
    case Enum.find(ends, &match?(%Tempo{}, &1)) do
      %Tempo{shift: shift} -> shift
      nil -> nil
    end
  end

  # ── One span or many ──────────────────────────────────────────────────

  @doc """
  Whether an expression is a set whose members are read as they are asked
  for (`Tempo.IntervalSet.from_stream/2`, a selection over a span with no
  end): it may have no last member, so nothing that needs every member is
  answered of it without a window.
  """
  @spec lazy?(Tempo.t() | Duration.t()) :: boolean()
  def lazy?(%Tempo{form: {kind, members}}) when kind in [:all, :one] do
    not is_list(members)
  end

  def lazy?(_expression) do
    false
  end

  @doc "`:ok` for an expression every member of which can be asked for, and the error for a lazy set."
  @spec whole(Tempo.t() | Duration.t()) :: :ok | {:error, Exception.t()}
  def whole(expression) do
    if lazy?(expression) do
      {:error, conversion(expression, :unbounded)}
    else
      :ok
    end
  end

  @doc "Whether an expression denotes one span: a value with one value in each unit, or a written span with such ends."
  @spec singular?(Tempo.t() | Duration.t()) :: boolean()
  def singular?(%Tempo{form: {:value, units}}) do
    Expand.one_span?(units)
  end

  def singular?(%Tempo{form: {:span, from, to}}) do
    end_singular?(from) and end_singular?(to)
  end

  def singular?(_expression) do
    false
  end

  defp end_singular?(%Tempo{} = value) do
    singular?(value)
  end

  defp end_singular?(_duration_or_open) do
    true
  end

  # ── Extents ───────────────────────────────────────────────────────────

  @doc """
  The half-open extent of a singular expression on its frame: of a value,
  one unit of its resolution; of a written span, from the start of its
  first end to the end of a calendar-unit last end or the start of a
  clock-unit one (law 9). An open end is `nil`.
  """
  @spec extent(Tempo.t()) :: {:ok, extent()} | {:error, Exception.t()}
  def extent(%Tempo{form: {:value, units}} = value) do
    case Expand.extent(units, frame_of(value)) do
      {:ok, extent} -> {:ok, extent}
      {:error, reason} -> {:error, conversion(value, reason)}
    end
  end

  def extent(%Tempo{form: {:span, from, to}} = span) do
    with {:ok, extent} <- span_extent(from, to, span),
         {:ok, extent} <- wrapped(extent, span),
         do: on_the_cycle(extent, span)
  end

  def extent(%Tempo{} = expression) do
    {:error, conversion(expression, :several)}
  end

  # On a cycle an end not after the start runs on through the cycle's end: `T22H/T2H`, `12M/2M`.
  defp wrapped({start, stop}, span)
       when is_integer(start) and is_integer(stop) and stop <= start do
    case frame(span) do
      {:cycle, coarsest} ->
        with {:ok, length} <-
               Scale.cycle_length(coarsest, span.calendar)
               |> cycle_error(span) do
          {:ok, {start, stop + length}}
        end

      _line ->
        {:ok, {start, stop}}
    end
  end

  defp wrapped(extent, _span) do
    {:ok, extent}
  end

  # A span starts within one turn of its cycle: twelve hours to nine in the
  # morning (`PT12H/T9H`) start at 21:00, and not three hours before midnight.
  defp on_the_cycle({start, stop}, span) when is_integer(start) and is_integer(stop) do
    case frame(span) do
      {:cycle, coarsest} ->
        with {:ok, length} <-
               Scale.cycle_length(coarsest, span.calendar)
               |> cycle_error(span) do
          turns = Integer.floor_div(start, length) * length
          {:ok, {start - turns, stop - turns}}
        end

      _line ->
        {:ok, {start, stop}}
    end
  end

  defp on_the_cycle(extent, _span) do
    {:ok, extent}
  end

  defp cycle_error({:ok, length}, _span) do
    {:ok, length}
  end

  defp cycle_error({:error, reason}, span) do
    {:error, conversion(span, reason)}
  end

  defp span_extent(%Tempo{} = from, %Tempo{} = to, _span) do
    with {:ok, {start, _}} <- extent(from),
         {:ok, stop} <- end_position(to) do
      {:ok, {start, stop}}
    end
  end

  defp span_extent(%Tempo{} = from, %Duration{} = duration, span) do
    with {:ok, {start, _}} <- extent(from),
         {:ok, stop} <- shifted(start, duration, frame_of(span), span) do
      {:ok, {start, stop}}
    end
  end

  defp span_extent(%Duration{} = duration, %Tempo{} = to, span) do
    with {:ok, stop} <- end_position(to),
         {:ok, start} <- shifted(stop, negated(duration), frame_of(span), span) do
      {:ok, {start, stop}}
    end
  end

  defp span_extent(%Tempo{} = from, :open, _span) do
    with {:ok, {start, _}} <- extent(from), do: {:ok, {start, nil}}
  end

  defp span_extent(:open, %Tempo{} = to, _span) do
    with {:ok, stop} <- end_position(to), do: {:ok, {nil, stop}}
  end

  defp span_extent(:open, :open, _span) do
    {:ok, {nil, nil}}
  end

  defp span_extent(_from, _to, span) do
    {:error, conversion(span, :open)}
  end

  @doc """
  Where a written end ends: after its last unit for a date, at its reading
  for a time of day.
  """
  @spec end_position(Tempo.t()) :: {:ok, Scale.position()} | {:error, Exception.t()}
  def end_position(%Tempo{} = to) do
    with {:ok, {start, stop}} <- extent(to) do
      if clock_resolution?(to) do
        {:ok, start}
      else
        {:ok, stop}
      end
    end
  end

  @doc "Whether a value is written to a clock unit, so that as an end it is a boundary and not a period."
  @spec clock_resolution?(Tempo.t()) :: boolean()
  def clock_resolution?(%Tempo{form: {:value, units}}) do
    Unit.clock?(Unit.resolution(units))
  end

  def clock_resolution?(_other) do
    false
  end

  # ── Shifting a position by a duration ─────────────────────────────────

  @doc """
  A position moved by a duration: the date part on the day scale through the
  calendar (years, then months with the day clamped, then weeks and days),
  read on the wall clock of the frame; then the clock part in ticks, which is
  elapsed time.
  """
  @spec shifted(
          Scale.position(),
          Duration.t(),
          frame(),
          Tempo.t(),
          :compatible | :earlier | :later | :reject | nil
        ) :: {:ok, Scale.position()} | {:error, Exception.t()}
  def shifted(tick, duration, frame, expression, disambiguation \\ nil)

  def shifted(tick, %Duration{units: units}, %{frame: {:cycle, _}}, expression, _disambiguation)
      when is_integer(tick) do
    if Enum.all?(units, fn {unit, _} -> Unit.clock?(unit) end) do
      {:ok, tick + clock_ticks(units)}
    else
      {:error, conversion(expression, :needs_a_year)}
    end
  end

  def shifted(tick, %Duration{units: units}, frame, expression, disambiguation)
      when is_integer(tick) do
    {date_units, clock_units} =
      Enum.split_with(units, fn {unit, _} -> unit in [:year, :month, :week, :day] end)

    with {:ok, moved} <- date_shifted(tick, date_units, frame, {expression, disambiguation}) do
      {:ok, moved + clock_ticks(clock_units)}
    end
  end

  def shifted(nil, _duration, _frame, expression, _disambiguation) do
    {:error, conversion(expression, :open)}
  end

  # The date part moves the day and keeps the reading of the wall clock; the
  # clock part is added to the position, so an hour is an hour of elapsed time
  # across a change of the clock.
  defp date_shifted(tick, [], _frame, _landing) do
    {:ok, tick}
  end

  defp date_shifted(tick, date_units, frame, landing) do
    wall = Walk.wall(tick, frame)
    day = Integer.floor_div(wall, @day)

    moved =
      day
      |> day_shifted(date_units, frame.calendar)
      |> shown_day(day, frame)

    landed(moved * @day + Integer.mod(wall, @day), frame, landing)
  end

  # A reading the step lands on in a named zone, resolved as the caller said
  # where the clock skips it or shows it twice (decision 109); with nothing
  # said, as `:compatible` resolves it.
  defp landed(wall, %{zone: %Zone{name: name} = zone, shift: nil}, {expression, mode})
       when is_binary(name) and not is_nil(mode) do
    case Zone.resolved_at_wall(zone, wall, mode) do
      {:ok, moment} ->
        {:ok, moment}

      {reason, first, second} ->
        {:error, unresolved(reason, wall, [first, second], zone, expression)}
    end
  end

  defp landed(wall, frame, _landing) do
    {:ok, on_frame(wall, frame)}
  end

  # The reading the step landed on, written as the value is, for the error.
  defp unresolved(reason, wall, offsets, zone, %Tempo{calendar: calendar} = expression) do
    floating = %{expression | zone: nil, shift: nil}
    landed = %{at_position(wall, floating, :start, calendar, nil) | zone: zone}
    shifts = Enum.map(offsets, &Zone.shift_of/1)

    ZoneError.exception(zone: zone.name, reason: reason, value: landed, offsets: shifts)
  end

  # A day the zone's clock leaves out is not landed on: the step goes on to
  # the day after it, or the day before where it runs back.
  defp shown_day(moved, from, %{zone: zone, shift: shift}) do
    cond do
      not Zone.day_skipped?(zone, shift, moved) -> moved
      moved < from -> moved - 1
      true -> moved + 1
    end
  end

  defp day_shifted(day, date_units, calendar) do
    {weeks, rest} = Keyword.pop(date_units, :week, 0)
    rest = Keyword.update(rest, :day, weeks * 7, &(&1 + weeks * 7))
    {y, m, d} = Calendar.date(calendar, day)
    {y2, m2, d2} = Calendar.shift_date(calendar, y, m, d, Elixir.Duration.new!(rest))
    Calendar.iso_days(calendar, y2, m2, d2)
  end

  defp clock_ticks(units) do
    Enum.reduce(units, 0, fn
      {:microsecond, {microseconds, _precision}}, sum -> sum + microseconds
      {unit, n}, sum -> sum + n * Unit.ticks(unit)
    end)
  end

  defp on_frame(wall, %{zone: nil, shift: nil}) do
    wall
  end

  defp on_frame(wall, %{zone: zone, shift: shift}) do
    Zone.utc_of_wall(zone, shift, wall)
  end

  @doc "A duration in the reverse direction."
  @spec negated(Duration.t()) :: Duration.t()
  def negated(%Duration{} = duration) do
    scaled(duration, -1)
  end

  @doc "A duration taken n times."
  @spec scaled(Duration.t(), integer()) :: Duration.t()
  def scaled(%Duration{units: units}, n) do
    %Duration{
      units:
        Enum.map(units, fn
          {:microsecond, {us, precision}} -> {:microsecond, {us * n, precision}}
          {unit, value} -> {unit, value * n}
        end)
    }
  end

  # ── Spans ─────────────────────────────────────────────────────────────

  @doc """
  The spans an expression denotes, lazily and in order, each a `%Tempo{}` of
  the `:span` form with value ends and the expression's calendar, zone and
  metadata. A sequence with no end of its own is bounded by `:within`.
  This is `placed/2` with the places left off: the public layer's reading.
  """
  @spec spans(Tempo.t() | Duration.t(), keyword()) ::
          {:ok, Enumerable.t()} | {:error, Exception.t()}
  def spans(expression, options \\ []) do
    with {:ok, placed} <- placed(expression, options), do: {:ok, Placed.written(placed)}
  end

  @doc """
  The spans an expression denotes, each with its place (`Tempo.Placed`):
  the engine's reading, made as each span is made so that no span is placed
  again by the step that takes it. A sequence with no end of its own is
  bounded by `:within`.
  """
  @spec placed(Tempo.t() | Duration.t(), keyword()) ::
          {:ok, Enumerable.t()} | {:error, Exception.t()}
  def placed(expression, options \\ [])

  def placed(%Duration{} = duration, _options) do
    {:error, conversion(duration, :bare_duration)}
  end

  def placed(%Tempo{form: {:value, units}} = value, options) do
    cond do
      Keyword.has_key?(units, :selection) ->
        with {:ok, values} <- selected_values(value, options), do: each_spans_of(values, [])

      not Unit.anchored?(units) and not is_nil(options[:within]) ->
        placed_value_spans(value, options[:within], Keyword.delete(options, :within))

      Expand.one_span?(units) ->
        with {:ok, span} <- as_placed(value), do: {:ok, [span]}

      true ->
        expanded_spans(value)
    end
  end

  def placed(%Tempo{form: {:span, from, to}} = span, options) do
    if not is_nil(options[:within]) and match?({:cycle, _}, frame(span)) do
      placed_span_spans(span, options[:within], Keyword.delete(options, :within))
    else
      written_spans(span, from, to, options)
    end
  end

  def placed(%Tempo{form: {:every, _, _, _}} = recurrence, options) do
    options = windowed_for(options, recurrence)
    %Tempo{form: {:every, first, bound, rule}} = recurrence = beside(recurrence, options[:within])

    if is_nil(rule) do
      Recurrence.occurrences(first, bound, recurrence, options)
    else
      Recurrence.rule_occurrences(first, bound, rule, recurrence, options)
    end
  end

  # A set read from a stream gives its members' spans as they are asked for.
  # Its members are in order of start, so a window stops the reading.
  def placed(%Tempo{form: {:all, members}} = set, options) when not is_list(members) do
    options = windowed_for(options, set)

    stream =
      members
      |> Stream.flat_map(&member_stream(&1, options))
      |> windowed(options)

    beneath({:ok, stream}, set)
  end

  def placed(%Tempo{form: {:all, members}} = set, options) do
    options = windowed_for(options, set)

    case Enum.split_with(members, &match?({:except, _}, &1)) do
      {[], members} ->
        members
        |> member_spans(options)
        |> overlapping(options)
        |> beneath(set)

      {excluded, members} ->
        set
        |> Exclusions.excluded_spans(members, Enum.map(excluded, &elem(&1, 1)), options)
        |> overlapping(options)
        |> beneath(set)
    end
  end

  def placed(%Tempo{form: {:one, _}} = set, _options) do
    {:error, conversion(set, :one_of)}
  end

  # A domain filter: the members' spans in the years the filter names.
  def placed(%Tempo{form: {:when, member, years: filter}} = expression, options) do
    with {:ok, spans} <- placed(%{member | calendar: expression.calendar}, options) do
      {:ok, Stream.filter(spans, &Exclusions.in_years?(&1.span, filter, expression.calendar))}
    end
  end

  # A rule converted to another calendar (`Tempo.to_calendar/2` of a rule
  # with no end): selected in its own calendar, each span read in this one.
  def placed(%Tempo{form: {:when, member, read_in: calendar}} = converted, options) do
    with {:ok, spans} <- placed(member, options) do
      {:ok, Stream.map(spans, &read_in(&1, calendar, converted.metadata))}
    end
  end

  def placed(%Tempo{form: {:when, _, _}} = member, options) do
    if Conditions.conditional?(member) do
      Conditions.resolve([member], [], options)
    else
      {:error, conversion(member, :conditions)}
    end
  end

  # A span on the line, or written there: the spans its ends name.
  defp written_spans(span, from, to, options) do
    case {plural_end(from), plural_end(to)} do
      {false, false} ->
        with {:ok, resolved} <- resolved_placed(span, options), do: {:ok, [resolved]}

      {true, true} ->
        paired_ends(span, options)

      {true, false} ->
        each_end(span, :from, from, options)

      {false, true} ->
        each_end(span, :to, to, options)
    end
  end

  # A span with no year placed by a window on the line, as a value is
  # (decision 72): from each start the window holds, to the next reading of
  # its end. A window with no year places nothing.
  defp placed_span_spans(%Tempo{form: {:span, from, to}} = span, window, options) do
    if on_the_line?(window) do
      each_placed_span(span, window, options)
    else
      written_spans(span, from, to, options)
    end
  end

  defp each_placed_span(%Tempo{form: {:span, %Tempo{} = from, to}} = span, window, options) do
    with {:ok, starts} <- held_in(from, window, options),
         {:ok, skipped} <- skipped_in(from, window) do
      shown = Enum.flat_map(starts, &placed_from(span, &1, end_after(to, &1, from)))
      begun = Enum.flat_map(skipped -- starts, &begun_after_skip(span, &1, to, from))

      shown
      |> in_order_with(begun)
      |> each_spans_of(open_end_options(to, window))
    end
  end

  # A span with an open start is placed by its end: from where the window
  # begins to each end the window holds.
  defp each_placed_span(%Tempo{form: {:span, :open, %Tempo{} = to}} = span, window, options) do
    with {:ok, ends} <- held_in(to, window, options) do
      ends
      |> Enum.map(&%{span | form: {:span, :open, &1}})
      |> each_spans_of(within: window)
    end
  end

  # A span written as a length before its end is placed by its end, and held
  # where the window holds its start: the twelve hours to nine in the morning
  # that begin on the 15th.
  defp each_placed_span(
         %Tempo{form: {:span, %Duration{} = length, %Tempo{} = to}} = span,
         window,
         options
       ) do
    with {:ok, periods} <- placed(window, []),
         {:ok, periods} <- Limit.take(periods, window),
         :ok <- closed(periods, window),
         {:ok, ends} <- ends_within(periods, to, length, options) do
      bounds = Enum.map(periods, &{&1.start, &1.stop})

      ends
      |> Enum.map(&%{span | form: {:span, length, &1}, calendar: &1.calendar, zone: &1.zone})
      |> Enum.filter(&starts_in?(&1, bounds))
      |> each_spans_of([])
    end
  end

  defp each_placed_span(%Tempo{form: {:span, from, to}} = span, _window, options) do
    written_spans(span, from, to, options)
  end

  # The readings of a start that a zone's clock skips where it goes forward
  # within a window. No selection answers one, and a span is shown from
  # there on.
  defp skipped_in(from, window) do
    with {:ok, periods} <- window_periods(window) do
      {:ok,
       periods
       |> Enum.flat_map(&skips_in/1)
       |> Enum.uniq()
       |> Enum.flat_map(&readings_skipped(from, &1))}
    end
  end

  defp skips_in(%Placed{start: start, stop: stop, span: %Tempo{zone: %Zone{}} = span})
       when is_integer(start) and is_integer(stop) do
    %{zone: zone, shift: shift} = frame_of(span)

    if is_nil(shift) do
      zone
      |> Zone.skips(start, stop)
      |> Enum.map(fn {_change, first, last} -> {first, last, span} end)
    else
      []
    end
  end

  defp skips_in(_on_no_clock_that_changes) do
    []
  end

  defp readings_skipped(from, {first, last, %Tempo{zone: zone} = span}) do
    wall = %{span | zone: nil}

    with {:ok, readings} <-
           readings(from, stretch(first, last, %Duration{units: [second: 0]}, from, wall), []) do
      readings
      |> Enum.filter(&(start_position(&1) in first..(last - 1)//1))
      |> Enum.map(&%{&1 | zone: zone})
      |> Enum.filter(&starts_skipped?/1)
    end
    |> found_readings()
  end

  defp found_readings(readings) when is_list(readings) do
    readings
  end

  defp found_readings({:error, _exception}) do
    []
  end

  defp in_order_with(spans, []) do
    spans
  end

  defp in_order_with(spans, more) do
    Enum.sort_by(spans ++ more, &start_position(first_of(&1)))
  end

  defp closed(periods, window) do
    if Enum.all?(periods, &placed_extent?/1) do
      :ok
    else
      {:error, conversion(window, :open)}
    end
  end

  # A placed span is in the zone of its start; one whose end never comes is
  # no span.
  defp placed_from(_span, _start, :none) do
    []
  end

  defp placed_from(span, start, to) do
    [%{span | form: {:span, start, to}, calendar: start.calendar, zone: start.zone}]
  end

  # Each end, whole, that comes within a period of the window or the length
  # after it.
  defp ends_within(periods, to, length, options) do
    stretches =
      Enum.flat_map(periods, fn %Placed{start: start, stop: stop, span: span} ->
        stretch(start, stop, length, to, span)
      end)

    readings(to, stretches, options)
  end

  # The whole values of an end that a stretch of the line holds. An end at
  # 24:00 is the first instant of the next day, as one with a date is read.
  defp readings(_to, [], _options) do
    {:ok, []}
  end

  defp readings(to, stretches, options) do
    to = midnight_begun(to)

    with {:ok, picked} <- in_each_period(to, %Tempo{form: {:all, stretches}}, options) do
      {:ok,
       picked
       |> Enum.flat_map(&whole_or_none(first_of(&1), to))
       |> Enum.uniq()}
    end
  end

  defp midnight_begun(%Tempo{form: {:value, units}} = to) do
    if Unit.end_of_day?(units) do
      %{to | form: {:value, List.keyreplace(units, :hour, 0, {:hour, 0})}}
    else
      to
    end
  end

  # The line from a position to a length after another, with a unit of the
  # end sought either side, so that an end it holds a part of is held whole.
  defp stretch(start, stop, length, to, like) when is_integer(start) and is_integer(stop) do
    unit = one_of(to)
    frame = frame_of(like)

    reached =
      with {:ok, from} <- shifted(start, negated(unit), frame, like),
           {:ok, reached} <- shifted(stop, length, frame, like),
           {:ok, reached} <- shifted(reached, unit, frame, like) do
        {from, reached}
      end

    stretched(reached, like)
  end

  defp stretch(_start, _stop, _length, _to, _like) do
    []
  end

  defp stretched({from, reached}, like) when is_integer(from) and reached > from do
    moment = %Tempo{
      form: {:value, @moment},
      calendar: like.calendar,
      zone: like.zone,
      shift: frame_of(like).shift
    }

    from = at_position(from, moment, :start, like.calendar, like.zone)
    to = at_position(reached, moment, :end, like.calendar, like.zone)
    [%Tempo{form: {:span, from, to}, calendar: like.calendar, zone: like.zone}]
  end

  defp stretched(_nowhere, _like) do
    []
  end

  defp one_of(%Tempo{form: {:value, units}}) do
    case Unit.grain(Unit.resolution(units)) do
      :microsecond -> %Duration{units: [second: 1]}
      unit -> %Duration{units: [{unit, 1}]}
    end
  end

  defp whole_or_none(first, to) do
    case whole_of(first, to) do
      {:ok, whole, _start} -> [whole]
      {:error, _exception} -> []
    end
  end

  defp starts_in?(span, bounds) do
    case extent(span) do
      {:ok, {start, _stop}} when is_integer(start) -> Enum.any?(bounds, &holds?(&1, start))
      _none -> false
    end
  end

  # An open end of a placed span is placed where the window ends, as the open
  # end of a span with a year is.
  defp open_end_options(:open, window) do
    [within: window]
  end

  defp open_end_options(_end, _window) do
    []
  end

  # The values of an end with no year whose first instant the window holds,
  # each whole (decision 72): a window finer than the value selects a part
  # of it, and the value is that part written to the value's own unit, held
  # where one of the window's periods holds its first instant.
  defp held_in(value, window, options) do
    with {:ok, placed} <- in_each_period(value, window, options),
         {:ok, periods} <- placed(window, []),
         {:ok, periods} <- Limit.take(periods, window) do
      bounds = Enum.map(periods, &{&1.start, &1.stop})

      placed
      |> Enum.flat_map(&held(&1, value, bounds))
      |> Enum.uniq()
      |> then(&{:ok, &1})
    end
  end

  defp held(placed, value, bounds) do
    case whole_of(first_of(placed), value) do
      {:ok, whole, start} -> held_whole(whole, start, bounds)
      {:error, _exception} -> []
    end
  end

  defp held_whole(whole, start, bounds) do
    if Enum.any?(bounds, &holds?(&1, start)) do
      [whole]
    else
      []
    end
  end

  @doc """
  Whether an expression starts at a reading its zone's clock never shows: a
  time in the hour a change leaves out, or a day one leaves out whole.
  """
  @spec starts_skipped?(Tempo.t() | Duration.t() | :open) :: boolean()
  def starts_skipped?(%Tempo{form: {:span, %Tempo{} = from, _to}}) do
    starts_skipped?(from)
  end

  def starts_skipped?(%Tempo{form: {:value, _}, zone: %Zone{} = zone, shift: nil} = value) do
    case extent(%{value | zone: nil}) do
      {:ok, {wall, _stop}} when is_integer(wall) -> skipped_at?(value, zone, wall)
      _no_reading -> false
    end
  end

  def starts_skipped?(_shown) do
    false
  end

  @doc """
  A span a selection placed, with its readings those its zone's clock shows,
  as one placed by a window has them: where it starts at a reading the clock
  skips it begins as the clock comes back (decision 153), none where all of
  it is skipped, and where it ends at one, the end a window finds.
  """
  @spec shown(Tempo.t(), Tempo.t()) :: [Tempo.t()]
  def shown(%Tempo{form: {:span, from, to}} = placed, %Tempo{form: {:span, first, last}}) do
    cond do
      starts_skipped?(placed) ->
        placed
        |> begun_after_skip(from, last, first)
        |> Enum.map(&ended_as(&1, to))

      not starts_skipped?(to) ->
        [placed]

      true ->
        ended_anew(placed, from, to, {first, last})
    end
  end

  @doc """
  A span a selection placed, from the second showing of its start: where the
  period selected in holds that and not the first, as a time of day selected
  there is the second (decision 36). Its end is the next after it.
  """
  @spec from_second_showing(Tempo.t(), Tempo.t(), Tempo.t()) :: [Tempo.t()]
  def from_second_showing(
        %Tempo{form: {:span, _first_showing, to}} = placed,
        %Tempo{} = from,
        %Tempo{form: {:span, first, last}}
      ) do
    ended_anew(placed, from, to, {first, last})
  end

  defp ended_anew(placed, from, to, {first, last}) do
    placed
    |> placed_from(from, end_after(last, from, first))
    |> Enum.map(&ended_as(&1, to))
  end

  # An end found anew is a date, and is written as the selection placed it:
  # a week date beside a week date.
  defp ended_as(%Tempo{form: {:span, from, %Tempo{} = found}} = span, %Tempo{} = to) do
    case end_position(found) do
      {:ok, stop} when is_integer(stop) ->
        %{span | form: {:span, from, value_at(stop, to, :end, from)}}

      _no_place ->
        span
    end
  end

  defp ended_as(span, _length_or_open) do
    span
  end

  # A span whose start the clock skips is what the clock shows of it: it
  # begins as the clock comes back, and keeps its length or the end written.
  # The end is looked for on the wall, where the start has a place: one that
  # is skipped too, or comes no later than the clock does, leaves nothing.
  defp begun_after_skip(span, from, to, written) do
    begun = value_at(start_position(from), from, :start, from)
    on_the_wall = %{from | zone: nil}

    case end_after(on_the_wall(to), on_the_wall, written) do
      %Tempo{} = wall_end -> ended_after_skip(span, begun, %{wall_end | zone: from.zone})
      length_open_or_none -> placed_from(span, begun, length_open_or_none)
    end
  end

  defp on_the_wall(%Tempo{} = to) do
    %{to | zone: nil}
  end

  defp on_the_wall(length_or_open) do
    length_or_open
  end

  defp ended_after_skip(span, begun, to) do
    if not starts_skipped?(to) and ends_after?(to, start_position(begun)) do
      placed_from(span, begun, to)
    else
      []
    end
  end

  # A month or a week is not left out with its first day.
  defp skipped_at?(%Tempo{form: {:value, units}} = value, zone, wall) do
    cond do
      clock_resolution?(value) ->
        Zone.skipped?(zone, wall)

      Unit.resolution(units) in [:day, :day_of_week, :day_of_year] ->
        Zone.day_skipped?(zone, nil, Integer.floor_div(wall, @day))

      true ->
        false
    end
  end

  defp first_of(%Tempo{form: {:span, %Tempo{} = first, _last}}) do
    first
  end

  defp first_of(value) do
    value
  end

  defp whole_of(first, %Tempo{form: {:value, units}}) do
    with {:ok, whole} <- Shift.trunc(first, Unit.grain(Unit.resolution(units))),
         {:ok, {start, _stop}} <- extent(whole) do
      {:ok, whole, start}
    end
  end

  defp holds?({start, stop}, position) when is_integer(start) and is_integer(stop) do
    start <= position and position < stop
  end

  defp holds?(_open, _position) do
    false
  end

  # The end of a placed span is the first reading of its end after its
  # start, within one turn of the cycle it recurs on: the Tuesday after a
  # Friday, the 02:00 after 22:00, and the next day's 09:00 after 09:00. One
  # the clock skips is the reading before it a turn on, as a shift lands it,
  # and a 29th of February may be years off.
  defp end_after(%Tempo{form: {:value, _}} = to, start, from) do
    position = start_position(start)
    turn = turn_of(from)

    first_reading(to, position, turn, start) ||
      skipped_reading(to, position, turn, start) ||
      first_reading(to, position, %Duration{units: [year: 9]}, start) ||
      :none
  end

  defp end_after(duration_or_open, _start, _from) do
    duration_or_open
  end

  defp first_reading(to, position, turn, start) do
    case readings(to, stretch(position, position, turn, to, start), []) do
      {:ok, ends} -> Enum.find(ends, &(ends_after?(&1, position) and said_from?(&1, start)))
      {:error, _exception} -> nil
    end
  end

  # A time of day is its first showing (decision 36), so an end is one too,
  # and the second showing of a reading that came before the start is not it:
  # 02:15 after the first 02:30 is the next day's. From a start at a second
  # showing the clock goes on from there, and shows the end there too.
  defp said_from?(reading, start) do
    not second_showing?(reading) or second_showing?(start)
  end

  # Whether a value is at the second showing of its reading.
  defp second_showing?(%Tempo{zone: %Zone{} = zone, shift: shift} = value)
       when not is_nil(shift) do
    first_or_only = %{shift: nil}
    Zone.at_showing(first_or_only, zone, start_position(value)) != first_or_only
  end

  defp second_showing?(_first_or_only) do
    false
  end

  # A day or a week is a length to step by; a month or a year may not have
  # the day at all, and its next is looked for.
  defp skipped_reading(to, position, %Duration{units: [{unit, _one}]} = turn, start)
       when unit in [:day, :week] do
    frame = frame_of(start)

    with {:ok, before} <- shifted(position, negated(turn), frame, start),
         {:ok, ends} <- readings(to, stretch(before, before, turn, to, start), []),
         [_ | _] = ends <- Enum.reject(ends, &ends_after?(&1, position)),
         last = List.last(ends),
         {:ok, stop} <- end_position(last),
         {:ok, moved} when moved > position <- shifted(stop, turn, frame, start) do
      value_at(moved, last, :end, start)
    end
    |> found()
  end

  defp skipped_reading(_to, _position, _turn, _start) do
    nil
  end

  defp found(%Tempo{} = reading) do
    reading
  end

  defp found(_none) do
    nil
  end

  defp ends_after?(value, position) do
    case end_position(value) do
      {:ok, stop} when is_integer(stop) -> stop > position
      _none -> false
    end
  end

  # One turn of the cycle a value with no year recurs on, that of its
  # coarsest unit.
  defp turn_of(%Tempo{form: {:value, units}}) do
    case Unit.cyclic(units) do
      [_ | _] = cyclic -> cycle_of(Unit.coarsest(cyclic))
      [] -> %Duration{units: [year: 1]}
    end
  end

  defp read_in(%Placed{start: start, stop: stop, span: span}, calendar, metadata) do
    %Tempo{form: {:span, from, to}} = span

    read = %Tempo{
      form:
        {:span, at_position(start, from, :start, calendar, span.zone),
         at_position(stop, to, :end, calendar, span.zone)},
      calendar: calendar,
      zone: span.zone,
      metadata: Map.merge(metadata, span.metadata)
    }

    Placed.new(read, {start, stop})
  end

  defp member_stream(member, options) do
    case placed(member, options) do
      {:ok, spans} -> spans
      {:error, exception} -> raise exception
    end
  end

  # A set's members' spans; members conditional on the others are judged
  # against the others' spans, and the whole put in order of start.
  # A window keeps the members of a set that overlap it, a dated member as
  # an occurrence of a recurrence.
  defp overlapping({:ok, spans}, options) do
    case window_extents(options[:within]) do
      {:ok, extents} ->
        {:ok, Stream.filter(spans, &in_extents?(&1, extents))}

      _none ->
        {:ok, spans}
    end
  end

  defp overlapping(error, _options) do
    error
  end

  defp member_spans(members, options) do
    case Enum.split_with(members, &Conditions.conditional?/1) do
      {[], members} ->
        with {:ok, streams} <- each_spans(members, options), do: {:ok, in_time_order(streams)}

      # The conditions are read over the window and a year either side, so
      # that a day kept between two holidays at the window's edge, or moved
      # into it from before, is judged as it is anywhere; the set keeps
      # what lies in the window.
      {conditionals, members} ->
        wide = widened(options)

        with {:ok, streams} <- each_spans(members, wide),
             {:ok, others} <- Limit.take(in_time_order(streams), hd(conditionals)),
             {:ok, conditional} <- Conditions.resolve(conditionals, others, wide) do
          {:ok, Enum.sort_by(others ++ conditional, &start_of/1)}
        end
    end
  end

  @doc """
  The options with their `:within` window widened by a year either side,
  where it has one: the conditions of a set are read over it.
  """
  @spec widened(keyword()) :: keyword()
  def widened(options) when is_list(options) do
    case window_extent(options[:within]) do
      {:ok, {start, stop}} when is_integer(start) and is_integer(stop) ->
        Keyword.put(options, :within, widened_window(options[:within], start, stop))

      _none ->
        options
    end
  end

  defp widened_window(%Tempo{calendar: calendar, zone: zone} = window, start, stop) do
    day = %Tempo{
      form: {:value, [year: 2000, month: 1, day: 1]},
      calendar: calendar,
      zone: zone,
      shift: frame_of(window).shift
    }

    from = at_position(start - 366 * @day, day, :start, calendar, zone)
    to = at_position(stop + 366 * @day, day, :end, calendar, zone)
    %{window | form: {:span, from, to}, metadata: %{}}
  end

  @doc "Where a span starts, or 0 where it has no start on a line; a placed span knows."
  @spec start_position(Tempo.t() | Placed.t()) :: Scale.position()
  def start_position(%Placed{start: start}) when is_integer(start) do
    start
  end

  def start_position(%Placed{}) do
    0
  end

  def start_position(span) do
    case extent(span) do
      {:ok, {start, _}} when is_integer(start) -> start
      _ -> 0
    end
  end

  defp start_of(placed_or_span) do
    start_position(placed_or_span)
  end

  # ── Selections ────────────────────────────────────────────────────────

  # The values a selection picks: the units before it are the period, placed
  # by the window when they have no year, and the window itself when there
  # are none; the units after it apply to each value picked.
  defp selected_values(%Tempo{form: {:value, units}} = value, options) do
    {prefix, [{:selection, parts} | trailing]} =
      Enum.split_while(units, fn {unit, _} -> unit != :selection end)

    with {:ok, periods} <- selection_periods(value, prefix, options),
         parts = selected_in(parts, value, periods),
         {:ok, picked} <- each_selected(periods, parts, options) do
      {:ok, Enum.flat_map(picked, &with_trailing(&1, trailing, value))}
    end
  end

  # A selection's days of the week are those of its own weeks, whichever
  # day the periods' weeks begin on (decision 122).
  defp selected_in(parts, value, [period | _]) do
    Select.weekdays_in(parts, value.calendar, calendar_of(period))
  end

  defp selected_in(parts, _value, _none) do
    parts
  end

  defp calendar_of(%Placed{span: %Tempo{calendar: calendar}}) do
    calendar
  end

  defp calendar_of(%Tempo{calendar: calendar}) do
    calendar
  end

  defp selection_periods(value, [], options) do
    case options[:within] do
      %Tempo{} = window ->
        with {:ok, spans} <- placed(window, []),
             do: {:ok, Enum.map(spans, &with_metadata(&1, value.metadata))}

      _ ->
        {:error, conversion(value, :needs_a_year)}
    end
  end

  defp selection_periods(value, prefix, options) do
    window = options[:within]
    period = placed_in(%{value | form: {:value, prefix}}, window)

    cond do
      Unit.anchored?(elem(period.form, 1)) -> {:ok, [period]}
      on_the_line?(window) -> in_each_period(%{value | form: {:value, prefix}}, window, [])
      true -> {:error, conversion(value, :needs_a_year)}
    end
  end

  defp with_metadata(%Placed{} = placed, metadata) do
    Placed.update_span(placed, &%{&1 | metadata: metadata})
  end

  # A value with no year placed by a window on the line is the part of each
  # of its occurrences within the window (the set operations guide): placed
  # in the window's one value it fits under, or selected in the whole units
  # of its own resolution each of the window's periods touches, then cut to
  # the window's periods. A window with no year places it on its cycle.
  defp placed_value_spans(value, window, options) do
    if on_the_line?(window) do
      with {:ok, periods} <- window_periods(window),
           {:ok, spans} <- whole_spans_in(value, window, periods, options) do
        {:ok,
         spans
         |> Stream.reject(&starts_skipped?(&1.span))
         |> cut_to(periods)}
      end
    else
      placed(placed_in(value, window), options)
    end
  end

  defp whole_spans_in(value, window, periods, options) do
    placed = placed_in(value, window)

    if Unit.anchored?(elem(placed.form, 1)) do
      placed(placed, options)
    else
      with {:ok, values} <- in_each_cover(value, periods, options) do
        each_spans_of(values, [])
      end
    end
  end

  defp window_periods(window) do
    with {:ok, periods} <- placed(window, []),
         {:ok, periods} <- Limit.take(periods, window) do
      {:ok, Enum.to_list(periods)}
    end
  end

  # The values a value with no year selects in the whole units of its own
  # resolution that each period touches: a unit the period holds only part
  # of is selected whole, to be cut to the period. A day of the week keeps
  # the day it is in the value's own weeks, as in `placed_under/4`.
  defp in_each_cover(_value, [], _options) do
    {:ok, []}
  end

  defp in_each_cover(%Tempo{form: {:value, units}} = value, [first | _] = periods, options) do
    unit = covered_by(List.last(units), units)
    covers = Enum.map(periods, &covering(&1, unit))
    parts = Select.weekdays_in(Unit.cyclic(units), value.calendar, first.span.calendar)

    with :ok <- Select.answerable(parts, first.span, value),
         {:ok, picked} <- each_selected(covers, parts, options) do
      {:ok,
       picked
       |> Enum.uniq()
       |> Enum.map(&%{&1 | metadata: value.metadata})}
    end
  end

  defp covered_by({:group, _held}, _units) do
    :group
  end

  defp covered_by(_last, units) do
    Unit.resolution(units)
  end

  # A quarter, a season and a group of months are looked for in the years
  # about the period, since one may run past the months it touches, and a
  # winter past its year.
  defp covering(%Placed{start: start, stop: stop, span: span} = period, unit)
       when is_integer(start) and is_integer(stop) and stop > start do
    cond do
      unit in [:quarter, :season, :group] ->
        covering_units(period, {start - @year, stop + @year}, :year, span)

      unit == :week and whole_month?(period) ->
        period

      true ->
        covering_units(period, {start, stop}, Unit.grain(unit), span)
    end
  end

  defp covering(period, _unit) do
    period
  end

  # The weeks asked of one whole month are that month's, as a selection in
  # it counts them, so it is not widened to the weeks it touches.
  defp whole_month?(%Placed{start: start, stop: stop, span: span}) do
    month = %{span | form: {:value, [month: 1]}, qualifications: nil}
    extent(value_at(start, month, :start, span)) == {:ok, {start, stop}}
  end

  defp covering_units(period, {start, stop}, grain, span) do
    model = %{span | form: {:value, [{grain, 1}]}, qualifications: nil}
    first_unit = extent(value_at(start, model, :start, span))
    last_unit = extent(value_at(stop - 1, model, :start, span))
    covered(period, first_unit, last_unit)
  end

  defp covered(period, {:ok, {first, _}}, {:ok, {_, last}}) do
    %{period | start: first, stop: last}
  end

  defp covered(period, _first_unit, _last_unit) do
    period
  end

  # Each placed span cut to the periods of the window: whole where a period
  # holds it, the part within a period where it runs past one, and nothing
  # where it lies in none.
  defp cut_to(spans, periods) do
    Enum.flat_map(spans, fn placed -> Enum.flat_map(periods, &cut(placed, &1)) end)
  end

  defp cut(%Placed{start: start, stop: stop} = placed, %Placed{start: from, stop: to} = period)
       when is_integer(start) and is_integer(stop) and is_integer(from) and is_integer(to) do
    cond do
      start >= from and stop <= to -> [placed]
      start < to and from < stop -> [cut_part(placed, period, max(start, from), min(stop, to))]
      true -> []
    end
  end

  defp cut(_placed, _period) do
    []
  end

  defp cut_part(%Placed{span: span}, %Placed{span: period}, start, stop) do
    first = written_at(start, first_of(span), edge_of(period, :from), :start, span)
    last = written_at(stop, last_of(span), edge_of(period, :to), :end, span)
    {first, last} = evenly_at({first, start}, {last, stop}, span)
    Placed.new(%{span | form: {:span, first, last}}, {start, stop})
  end

  defp evenly_at({first, start}, {last, stop}, span) do
    written_evenly({start, stop}, first, last, &value_at(&1, &2, &3, span))
  end

  @doc """
  A span's two ends, at `{start, stop}`, written in one shape (decision
  130): the coarser of the two models' shapes where both ends read back in
  it, else the finer, so that a span an operation or a window cuts is the
  1st through the 14th, not January through the 14th, and 15:00 to 16:00
  stays in hours. Each end keeps its own model, its shift and calendar.
  Two shapes on different axes, a month and a week, meet at the day, and two
  of whole months, a month and a quarter, at the month. A season's end is a
  month or a day, by its kind.
  `write` writes a position in a model, as `:start` or `:end`.
  """
  @spec written_evenly(
          {Scale.position(), Scale.position()},
          Tempo.t(),
          Tempo.t(),
          (Scale.position(), Tempo.t(), :start | :end -> Tempo.t())
        ) :: {Tempo.t(), Tempo.t()}
  def written_evenly({start, stop}, from_model, to_model, write) do
    from_model = off_the_season(from_model)
    to_model = off_the_season(to_model)

    from_model
    |> even_shapes(to_model)
    |> Enum.map(fn {from, to} -> {write.(start, from, :start), write.(stop, to, :end)} end)
    |> Enum.find(&evenly_read_back?(&1, start, stop))
    |> Kernel.||({write.(start, from_model, :start), write.(stop, to_model, :end)})
  end

  # A season's end, as the month or the day it is.
  defp off_the_season(%Tempo{form: {:value, [year: year, season: season]}} = model) do
    if Season.unit(season) == :month do
      %{model | form: {:value, [year: year, month: 1]}}
    else
      %{model | form: {:value, [year: year, month: 1, day: 1]}}
    end
  end

  defp off_the_season(model) do
    model
  end

  defp evenly_read_back?({from, to}, start, stop) do
    reads_back?(from, start, :start) and reads_back?(to, stop, :end)
  end

  # The pairs of models to write two ends in, coarsest first: the models as
  # they are where their shapes are one; the coarser shape then the finer
  # where one shape holds the other's units; the day where neither does.
  defp even_shapes(
         %Tempo{form: {:value, from_units}} = from,
         %Tempo{form: {:value, to_units}} = to
       ) do
    from_keys = Keyword.keys(from_units)
    to_keys = Keyword.keys(to_units)

    cond do
      from_keys == to_keys ->
        [{from, to}]

      from_keys -- to_keys == [] ->
        [{from, shaped(to, from_keys, from_units)}, {shaped(from, to_keys, to_units), to}]

      to_keys -- from_keys == [] ->
        [{shaped(from, to_keys, to_units), to}, {from, shaped(to, from_keys, from_units)}]

      whole_months?(from_keys) and whole_months?(to_keys) ->
        [{shaped(from, [:year, :month], to_units), shaped(to, [:year, :month], from_units)}]

      true ->
        even_shapes(
          shaped(from, on_days(from_keys), to_units),
          shaped(to, on_days(to_keys), from_units)
        )
    end
  end

  defp even_shapes(from, to) do
    [{from, to}]
  end

  defp whole_months?(keys) do
    keys in [[:year, :month], [:year, :quarter]]
  end

  # A shape written on the month's axis: the date to the day, then any clock
  # units it has.
  defp on_days(keys) do
    [:year, :month, :day] ++ Enum.filter(keys, &Unit.clock?/1)
  end

  # A model in a shape: a unit it lacks takes the other model's value, of
  # the form that unit has (a part of a second is a value and a precision),
  # or the first of a date's units.
  defp shaped(%Tempo{form: {:value, units}} = model, keys, other_units) do
    if Keyword.keys(units) == keys do
      model
    else
      shape = Enum.map(keys, &{&1, Keyword.get(units, &1) || Keyword.get(other_units, &1, 1)})
      %{model | form: {:value, shape}}
    end
  end

  defp last_of(%Tempo{form: {:span, _first, %Tempo{form: {:value, _}} = last}}) do
    last
  end

  defp last_of(%Tempo{form: {:span, first, _last}}) do
    first
  end

  defp last_of(value) do
    value
  end

  defp on_the_line?(%Tempo{} = window) do
    not match?({:cycle, _}, frame(window))
  end

  defp on_the_line?(_none) do
    false
  end

  defp in_each_period(%Tempo{form: {:value, units}} = value, window, options) do
    with {:ok, periods} <- placed(window, []),
         {:ok, periods} <- Limit.take(periods, window),
         {:ok, picked} <- each_selected(periods, Unit.cyclic(units), options) do
      {:ok, Enum.map(picked, &%{&1 | metadata: value.metadata})}
    end
  end

  defp each_selected(periods, parts, options) do
    Enum.reduce_while(periods, {:ok, []}, fn period, {:ok, acc} ->
      case Select.in_period(period, parts, options) do
        {:ok, picked} -> {:cont, {:ok, acc ++ picked}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp with_trailing(picked, [], _value) do
    [picked]
  end

  defp with_trailing(%Tempo{form: {:value, units}} = picked, trailing, _value) do
    case Expand.expand(units ++ trailing, frame_of(picked)) do
      {:ok, values} ->
        values
        |> Enum.take(Limit.values())
        |> Enum.map(&%{picked | form: {:value, &1}})

      {:error, _} ->
        []
    end
  end

  defp with_trailing(picked, _trailing, _value) do
    [picked]
  end

  # ── Several spans: plural ends, sets and several values ───────────────

  # Two ends plural in the same date units (`T22H/T2H` placed on every day of
  # a month) are paired value by value; each pair wraps as a span does.
  defp paired_ends(%Tempo{form: {:span, %Tempo{} = from, %Tempo{} = to}} = span, options) do
    %Tempo{form: {:value, a}} = from
    %Tempo{form: {:value, b}} = to

    if Unit.date_units(a) == Unit.date_units(b) and not Unit.plain?(Unit.date_units(a)) do
      paired(span, from, to, options)
    else
      {:error, conversion(span, :several)}
    end
  end

  defp paired_ends(span, _options) do
    {:error, conversion(span, :several)}
  end

  defp paired(span, from, to, options) do
    with {:ok, froms} <- members(from, options),
         {:ok, tos} <- members(to, options) do
      pairs =
        Enum.zip_with(froms, tos, fn f, t ->
          run_on(%{span | form: {:span, f, t}}, %{span | form: {:span, f, t}})
        end)

      each_spans_of(pairs, Keyword.delete(options, :within))
    end
  end

  defp each_spans_of(pairs, options) do
    with {:ok, streams} <- each_spans(pairs, options), do: {:ok, Stream.concat(streams)}
  end

  defp each_spans(members, options) do
    members
    |> Enum.reduce_while({:ok, []}, fn member, {:ok, acc} ->
      case placed(member, options) do
        {:ok, stream} -> {:cont, {:ok, [stream | acc]}}
        error -> {:halt, error}
      end
    end)
    |> in_member_order()
  end

  defp in_member_order({:ok, reversed}) do
    {:ok, Enum.reverse(reversed)}
  end

  defp in_member_order(error) do
    error
  end

  # A set carries its metadata to each of its occurrences, beneath the
  # occurrence's own, as a recurrence does, whether it is converted itself or
  # held as a member: a holiday's name, on the day it falls and on the day it
  # is observed (decision 113).
  defp beneath({:ok, spans}, %Tempo{metadata: metadata}) when map_size(metadata) > 0 do
    {:ok,
     Stream.map(
       spans,
       &Placed.update_span(&1, fn span ->
         %{span | metadata: Map.merge(metadata, span.metadata)}
       end)
     )}
  end

  defp beneath(result, _set) do
    result
  end

  # A set's members' spans, each in the order of time, are its spans in that
  # order: merged as they are asked for, since a member may have no end.
  #
  # The merge holds each member's next span, its head, in an ordered set
  # keyed by where the span starts and then by the member's place in the
  # set, so that spans starting together keep the members' order. Taking
  # the earliest head and putting back that member's next is a logarithmic
  # step, where a list scanned for the earliest made merging a set of n
  # members n² steps.
  defp in_time_order(streams) do
    merged(streams)
  end

  @doc """
  Several sequences of placed spans, each in the order of time, as one
  sequence in that order, merged as they are asked for.
  """
  @spec merged([Enumerable.t()]) :: Enumerable.t()
  def merged([stream]) do
    stream
  end

  def merged(streams) do
    Stream.resource(
      fn ->
        streams
        |> Enum.with_index()
        |> Enum.reduce(:gb_sets.new(), &put_head/2)
      end,
      &earliest/1,
      fn _heads -> :ok end
    )
  end

  defp put_head({enumerable, place}, heads) do
    put_next(
      &Enumerable.reduce(enumerable, &1, fn span, _ -> {:suspend, span} end),
      place,
      heads
    )
  end

  # A sequence's next span, or its last, which a sequence that ends with it
  # (one taken to a count) gives as it halts, with no continuation.
  defp put_next(:done, _place, heads) do
    heads
  end

  defp put_next(continuation, place, heads) do
    case continuation.({:cont, nil}) do
      {:suspended, placed, next} -> :gb_sets.add({start_of(placed), place, placed, next}, heads)
      {:halted, %Placed{} = last} -> :gb_sets.add({start_of(last), place, last, :done}, heads)
      {_done_or_halted, _} -> heads
    end
  end

  defp earliest(heads) do
    if :gb_sets.is_empty(heads) do
      {:halt, heads}
    else
      {{_start, place, span, next}, rest} = :gb_sets.take_smallest(heads)
      {[span], put_next(next, place, rest)}
    end
  end

  defp plural_end(%Tempo{} = value) do
    not singular?(value)
  end

  defp plural_end(_duration_or_open) do
    false
  end

  # An end that holds a set is each of its values, with the other end as
  # written (`2026Y6M{1,15}D/P1D`). A value that would end the span before it
  # starts makes none, as a date the calendar has no room for makes none:
  # `2018Y5M{1,20}D/2018Y5M11D` is the 1st through the 11th (decision 163).
  defp each_end(span, side, plural, options) do
    with {:ok, values} <- members(plural, options),
         :ok <- other_end_placed(span, side) do
      values
      |> Stream.map(&end_span(span, side, &1, options))
      |> forward_of(side, span)
    end
  end

  # The end written as one value is the same for each, so one with no place (a
  # season in a calendar that has none) is found before any is made.
  defp other_end_placed(%Tempo{form: {:span, _from, %Tempo{} = to}}, :from) do
    with {:ok, _extent} <- extent(to), do: :ok
  end

  defp other_end_placed(%Tempo{form: {:span, %Tempo{} = from, _to}}, :to) do
    with {:ok, _extent} <- extent(from), do: :ok
  end

  defp other_end_placed(_a_length_or_open, _side) do
    :ok
  end

  # The values come in the order of time, so the starts that are too late are
  # the last of them, and the ends that are too early the first, of which no
  # more are passed over than a set may hold.
  defp forward_of(spans, :from, span) do
    forward = Stream.take_while(spans, &forward?/1)

    if Enum.empty?(forward) and not Enum.empty?(spans) do
      backward(span)
    else
      {:ok, forward}
    end
  end

  defp forward_of(spans, :to, span) do
    limit = Limit.values()

    passed =
      spans
      |> Stream.take(limit + 1)
      |> Enum.take_while(&(not forward?(&1)))
      |> Enum.count()

    rest = Stream.drop(spans, passed)

    cond do
      passed > limit -> {:error, conversion(span, :too_many_values)}
      passed > 0 and Enum.empty?(rest) -> backward(span)
      true -> {:ok, Stream.filter(rest, &forward?/1)}
    end
  end

  defp backward(%Tempo{form: {:span, from, to}}) do
    {:error, IntervalEndpointsError.exception(from: from, to: to, reason: :order)}
  end

  defp forward?(%Placed{start: start, stop: stop}) when is_integer(start) and is_integer(stop) do
    start < stop
  end

  defp forward?(%Placed{}) do
    true
  end

  defp end_span(%Tempo{form: {:span, from, to}} = span, side, value, options) do
    {from, to} =
      if side == :from do
        {value, to}
      else
        {from, value}
      end

    {:ok, [resolved]} = placed(%{span | form: {:span, from, to}}, options)
    resolved
  end

  defp expanded_spans(%Tempo{form: {:value, units}} = value) do
    case Expand.expand(units, frame_of(value)) do
      {:ok, stream} ->
        {:ok, Stream.map(stream, fn units -> as_placed!(%{value | form: {:value, units}}) end)}

      {:error, reason} ->
        {:error, conversion(value, reason)}
    end
  end

  @doc """
  A value with no year placed on each period of a window: the window's units
  coarser than the value's own, before them. A window no coarser than the
  value places nothing, and the value is returned as it is. A span's ends
  are placed each, and a set's members.
  """
  @spec placed_in(Tempo.t(), Tempo.t() | nil) :: Tempo.t()
  # ── Placing in a window ───────────────────────────────────────────────

  def placed_in(value, window)

  def placed_in(
        %Tempo{form: {:value, units}} = value,
        %Tempo{form: {:value, window_units}} = window
      ) do
    case Unit.cyclic(units) do
      # Any year (`X*Y`) placed in a window is the window.
      [] -> %{value | form: {:value, window_units}}
      cyclic -> placed_under(value, cyclic, window_units, window)
    end
  end

  def placed_in(%Tempo{form: {:span, from, to}} = span, %Tempo{form: {:value, _}} = window) do
    placed = %{span | form: {:span, placed_end(from, window), placed_end(to, window)}}

    if placed == span do
      span
    else
      placed
      |> in_window(window)
      |> run_on(span)
    end
  end

  def placed_in(%Tempo{form: {:every, first, bound, rule}} = recurrence, window) do
    first = placed_in(first, window)
    rule = rule && Select.weekdays_in(rule, recurrence.calendar, first.calendar)
    placed = %{recurrence | form: {:every, first, placed_end(bound, window), rule}}

    if placed == recurrence do
      recurrence
    else
      in_window(placed, window)
    end
  end

  # A set read from a stream is placed already: its members are come to one
  # at a time, and are not gone through to be placed.
  def placed_in(%Tempo{form: {kind, members}} = set, _window)
      when kind in [:all, :one] and not is_list(members) do
    set
  end

  def placed_in(%Tempo{form: {kind, members}} = set, %Tempo{form: {:value, _}} = window)
      when kind in [:all, :one] do
    placed = %{set | form: {kind, Enum.map(members, &placed_in(&1, window))}}

    if placed == set do
      set
    else
      in_window(placed, window)
    end
  end

  def placed_in(value, _window) do
    value
  end

  defp placed_end(%Tempo{} = value, window) do
    placed_in(value, window)
  end

  defp placed_end(other, _window) do
    other
  end

  # A span that ran through its cycle's end (`T22H/T2H`, `12M/2M`) runs into
  # the next period once placed: its end is moved on by one turn of the cycle
  # the span recurs on, that of its coarsest unit.
  defp run_on(%Tempo{form: {:span, %Tempo{} = from, %Tempo{} = to}} = span, written) do
    case {extent(from), end_position(to)} do
      {{:ok, {start, _}}, {:ok, stop}}
      when is_integer(start) and is_integer(stop) and stop <= start ->
        run_on_to(span, next_end(span, written, shown_stop(to, stop)))

      # A 29th of February the window's year has not.
      {{:ok, _start}, {:error, _exception}} ->
        run_on_to(span, next_end(span, written, nil))

      _ ->
        span
    end
  end

  defp run_on(span, _written) do
    span
  end

  # An end the clock skips is placed where the clock comes back, which is no
  # place to step a turn from: midnight, on a day that begins at one.
  defp shown_stop(to, stop) do
    if starts_skipped?(to) do
      nil
    else
      stop
    end
  end

  # A turn of the clock or of the week is a length; a day of a month, and of
  # a year, is found in the next month or year to have it.
  defp next_end(span, %Tempo{form: {:span, from, to}}, stop) do
    turn = turn_of(from)

    if is_nil(stop) or Enum.any?(turn.units, fn {unit, _count} -> unit in [:month, :year] end) do
      {:span, placed_from, _to} = span.form

      case end_after(to, placed_from, from) do
        %Tempo{} = found -> end_position(found)
        :none -> {:error, conversion(span, :order)}
      end
    else
      shifted(stop, turn, frame_of(span), span)
    end
  end

  defp run_on_to(%Tempo{form: {:span, from, to}} = span, {:ok, moved}) do
    %{span | form: {:span, from, value_at(moved, to, :end, span)}}
  end

  defp run_on_to(span, {:error, _}) do
    span
  end

  defp cycle_of(unit) when unit in [:week, :month, :day_of_year] do
    %Duration{units: [year: 1]}
  end

  defp cycle_of(:day_of_week) do
    %Duration{units: [week: 1]}
  end

  defp cycle_of(:day) do
    %Duration{units: [month: 1]}
  end

  defp cycle_of(unit) do
    if Unit.clock?(unit) do
      %Duration{units: [day: 1]}
    else
      %Duration{units: [year: 1]}
    end
  end

  # A day of the week keeps the day it is where the window's weeks begin on
  # another (decision 122): 1K is Monday in a Hebrew month too.
  defp placed_under(value, cyclic, window_units, window) do
    coarsest = Unit.coarsest(cyclic)

    above = Enum.take_while(window_units, fn {unit, _} -> Unit.compare(unit, coarsest) == :lt end)

    if written_under?(List.last(above), coarsest) do
      cyclic = Select.weekdays_in(cyclic, value.calendar, window.calendar)
      in_window(%{value | form: {:value, Expand.filled(above ++ cyclic)}}, window)
    else
      value
    end
  end

  # Whether a unit written after a window's units means there what it means
  # with no year: the 15th is a day of a month, and written after a quarter
  # or a week it would be the 15th day of that (decision 136), or no day at
  # all. Such a value is not written under the window but selected in it. A
  # season has no units written after it.
  defp written_under?(nil, _unit) do
    false
  end

  # A winter begun the year before is partly in a year, as is its own.
  defp written_under?(_container, :season) do
    false
  end

  defp written_under?({container, _held}, unit)
       when unit in [:month, :traditional_month, :week, :day_of_year] do
    container in [:century, :decade, :year]
  end

  defp written_under?({container, _held}, :day) do
    container not in [:quarter, :season, :week, :day_of_year]
  end

  defp written_under?({container, _held}, :day_of_week) do
    container not in [:quarter, :season, :day_of_year]
  end

  defp written_under?({container, _held}, unit) do
    container != :season or not Unit.clock?(unit)
  end

  defp in_window(expression, window) do
    %{
      expression
      | calendar: window.calendar,
        zone: expression.zone || window.zone,
        shift: expression.shift || window.shift
    }
  end

  # ── A value as its one span ───────────────────────────────────────────

  @doc """
  The one span of a singular value (law 3): from the value, through the
  value when it is written to a calendar unit, to the next reading when it
  is written to a clock unit.
  """
  @spec as_span(Tempo.t()) :: {:ok, Tempo.t()} | {:error, Exception.t()}
  def as_span(%Tempo{form: {:value, _units}} = value) do
    with {:ok, placed} <- as_placed(value), do: {:ok, placed.span}
  end

  @doc "The one span of a singular value with its place: what `as_span/1` gives, placed as it is made."
  @spec as_placed(Tempo.t()) :: {:ok, Placed.t()} | {:error, Exception.t()}
  def as_placed(%Tempo{form: {:value, _units}} = value) do
    with {:ok, {start, stop}} <- extent(value),
         do: {:ok, Placed.of_value(span_of(value, stop), value, {start, stop})}
  end

  # The span a value names carries its metadata; its ends are points, and
  # carry none.
  def span_of(value, stop) do
    from = %{value | metadata: %{}}

    to =
      if clock_resolution?(from) do
        clock_end(from, stop)
      else
        from
      end

    %Tempo{
      form: {:span, from, to},
      calendar: value.calendar,
      zone: value.zone,
      metadata: value.metadata
    }
  end

  defp as_placed!(value) do
    case as_placed(value) do
      {:ok, placed} -> placed
      {:error, exception} -> raise exception
    end
  end

  # The reading a clock-resolution value ends at, as a value of the same resolution and shift.
  defp clock_end(%Tempo{form: {:value, units}} = value, stop) do
    case frame(value) do
      {:cycle, coarsest} ->
        units = Scale.cycle_units(stop, coarsest, written_unit(units), value.calendar)
        %{value | form: {:value, units}, qualifications: nil}

      _line ->
        ended = %{
          value
          | form: {:value, clock_end_units(units, stop, value)},
            qualifications: nil
        }

        if begins_at?(ended, stop) do
          ended
        else
          as_the_zone_shows(value, units, stop)
        end
    end
  end

  # A reading built at a position begins there where its clock keeps one
  # offset about it: always on the floating line, and in a zone whose clock
  # does not change within a day of it. Elsewhere it is placed to see, since
  # the clock may skip or repeat where it would begin.
  defp begins_at?(%Tempo{zone: nil, shift: nil}, _position) do
    true
  end

  defp begins_at?(%Tempo{zone: %Zone{name: name} = zone, shift: nil} = value, position)
       when is_binary(name) do
    case Zone.steady_offset(zone, nil, position - @day, position + @day) do
      {:ok, _offset} -> true
      :changes -> placed_at?(value, position)
    end
  end

  defp begins_at?(value, position) do
    placed_at?(value, position)
  end

  defp placed_at?(value, position) do
    match?({:ok, {^position, _}}, extent(value))
  end

  # A reading that ends where its zone's clock changes may end on no reading
  # of its own unit at its own shift: the half hour from midnight that ends
  # as the clock goes back to midnight. Its end is then the reading the zone
  # shows there, with the offset it has there.
  defp as_the_zone_shows(%Tempo{zone: %Zone{name: name} = zone} = value, units, stop)
       when is_binary(name) do
    {wall, offset} = Zone.wall_of_utc(zone, nil, stop)
    shown = Walk.at_tick(wall, written_unit(units), value.calendar)
    %{value | form: {:value, shown}, qualifications: nil, shift: Zone.shift_of(offset)}
  end

  defp as_the_zone_shows(value, units, stop) do
    %{value | form: {:value, clock_end_units(units, stop, value)}, qualifications: nil}
  end

  defp clock_end_units(units, stop, value) do
    if own_axis?(units) do
      Shift.rewritten(stop, units, frame_of(value))
    else
      Walk.at_tick(Walk.wall(stop, frame_of(value)), written_unit(units), value.calendar)
    end
  end

  defp written_unit(units) do
    case Unit.resolution(units) do
      :microsecond ->
        {:microsecond,
         units
         |> Keyword.fetch!(:microsecond)
         |> elem(1)}

      unit ->
        unit
    end
  end

  @doc """
  The value a span of exactly one period is: the span its start makes as
  an interval, as `2026Y12M25D/2026Y12M25D` is the day and
  `2026Y6M15DT10H/T11H` the hour. The start, placed in the span's calendar
  and zone, read and made an interval, is the span again. A start the
  reader refuses (an hour the zone's clock skips, which `T02/T04` over the
  change covers) and ends qualified differently are no one period. Shown
  by `inspect/1` as that value (decision 115), and converted to an Elixir
  value as it is.
  """
  @spec one_period(Tempo.t()) :: {:ok, Tempo.t()} | :error
  def one_period(
        %Tempo{
          form:
            {:span, %Tempo{form: {:value, _}, qualifications: qualifications} = from,
             %Tempo{form: {:value, _}, qualifications: qualifications}}
        } = span
      ) do
    start = %{from | calendar: span.calendar, zone: span.zone}

    if match?({:ok, _}, Validate.run(start)) and made_from?(spans(start), span) do
      {:ok, start}
    else
      :error
    end
  end

  def one_period(_expression) do
    :error
  end

  defp made_from?({:ok, spans}, span) do
    same_span?(Enum.take(spans, 2), span)
  end

  defp made_from?({:error, _}, _span) do
    false
  end

  defp same_span?([%Tempo{form: form}], %Tempo{form: form}) do
    true
  end

  defp same_span?(_spans, _span) do
    false
  end

  # ── Written spans ─────────────────────────────────────────────────────

  @doc """
  A written span with its duration end made a value and an open end placed
  by the window, if one is given. A span of two values has neither, and is
  placed only when it is asked where it lies.
  """
  @spec resolved(Tempo.t(), keyword()) :: {:ok, Tempo.t()} | {:error, Exception.t()}
  def resolved(%Tempo{} = span, options) do
    with {:ok, placed} <- resolved_placed(span, options), do: {:ok, placed.span}
  end

  # A written span resolved and placed: a span of two values is placed once
  # here, and one with a duration or an open end at the positions resolving
  # it reckoned, an open end placed by no window staying open.
  defp resolved_placed(%Tempo{form: {:span, %Tempo{}, %Tempo{}}} = span, _options) do
    with {:ok, extent} <- extent(span), do: {:ok, Placed.new(span, extent)}
  end

  defp resolved_placed(%Tempo{form: {:span, written_from, written_to}} = span, options) do
    with {:ok, {start, stop}} <- extent(span),
         {:ok, from, from_at} <- resolved_end(written_from, start, stop, :from, span, options),
         {:ok, to, to_at} <- resolved_end(end_of(span, start), start, stop, :to, span, options) do
      placed_open? = :open in [written_from, written_to]
      {from, to} = placed_ends({from, from_at}, {to, to_at}, span, placed_open?)
      {:ok, Placed.new(%{span | form: {:span, from, to}}, {from_at, to_at})}
    end
  end

  # The end a span is resolved to: its own, or, for a length of more than a
  # turn before an end with no date, that length after its start.
  defp end_of(%Tempo{form: {:span, %Duration{} = length, to}} = span, start) do
    case extent(span) do
      {:ok, {_start, stop}} when is_integer(stop) ->
        if past_a_turn?(start, stop, span) do
          length
        else
          to
        end

      _none ->
        to
    end
  end

  defp end_of(%Tempo{form: {:span, _from, to}}, _start) do
    to
  end

  # An open end a window placed is a cut, written evenly with the other end
  # (decision 130).
  defp placed_ends({%Tempo{}, _} = from, {%Tempo{}, _} = to, span, true) do
    evenly_at(from, to, span)
  end

  defp placed_ends({from, _from_at}, {to, _to_at}, _span, _placed_open?) do
    {from, to}
  end

  # Each end resolved, with the position it stands at: a value where it was,
  # a duration end at the position the span's extent gave it, an open end at
  # the window's edge where a window places it and at none otherwise.
  defp resolved_end(%Tempo{} = value, start, _stop, :from, _span, _options) do
    {:ok, value, start}
  end

  defp resolved_end(%Tempo{} = value, _start, stop, :to, _span, _options) do
    {:ok, value, stop}
  end

  # A duration end is the period, at the other end's resolution, where the span begins or ends.
  defp resolved_end(%Duration{} = duration, start, stop, :to, span, _options) do
    %Tempo{form: {:span, from, _}} = span

    if past_a_turn?(start, stop, span) do
      {:ok, duration, stop}
    else
      {:ok, duration_end(stop, from, duration, :end, span), stop}
    end
  end

  defp resolved_end(%Duration{} = duration, start, _stop, :from, span, _options) do
    %Tempo{form: {:span, _, to}} = span
    {:ok, duration_end(start, to, duration, :start, span), start}
  end

  defp resolved_end(:open, _start, _stop, side, span, options) do
    open_end(Keyword.get(options, :within), side, span)
  end

  # Two readings of a clock are never more than a turn of it apart, so a
  # longer span with no date keeps its duration: `T9H/PT25H`.
  defp past_a_turn?(start, stop, span) do
    case frame(span) do
      {:cycle, coarsest} ->
        {:ok, length} = Scale.cycle_length(coarsest, span.calendar)
        stop - start > length

      _line ->
        false
    end
  end

  # An open end stays open, or is placed where the window begins or ends.
  defp open_end(nil, _side, _span) do
    {:ok, :open, nil}
  end

  defp open_end(%Tempo{} = window, side, %Tempo{form: {:span, from, to}} = span) do
    with :ok <- placeable(span),
         {:ok, {wstart, wstop}} <- extent(window) do
      placed_end(side, {wstart, wstop}, {from, to}, window, span)
    end
  end

  # A window open at the side it is asked for places nothing there.
  defp placed_end(:from, {nil, _wstop}, _ends, _window, _span) do
    {:ok, :open, nil}
  end

  defp placed_end(:to, {_wstart, nil}, _ends, _window, _span) do
    {:ok, :open, nil}
  end

  defp placed_end(:from, {wstart, _wstop}, {_from, to}, window, span) do
    value = written_at(wstart, model_of(to, window), edge_of(window, :from), :start, span)
    {:ok, value, wstart}
  end

  defp placed_end(:to, {_wstart, wstop}, {from, _to}, window, span) do
    value = written_at(wstop, model_of(from, window), edge_of(window, :to), :end, span)
    {:ok, value, wstop}
  end

  # An end placed at the window's edge is written to the other end's unit
  # where that reads back to the edge, and else to the unit of the edge, in
  # the span's calendar.
  defp written_at(position, model, edge, kind, span) do
    value = value_at(position, model, kind, span)

    if reads_back?(value, position, kind) do
      value
    else
      value_at(position, %{edge | calendar: span.calendar}, kind, span)
    end
  end

  defp reads_back?(value, position, :start) do
    start_position(value) == position
  end

  defp reads_back?(value, position, :end) do
    end_position(value) == {:ok, position}
  end

  # The value a window's edge is written in: the window, or the end of it
  # that is the edge.
  defp edge_of(%Tempo{form: {:value, _}} = window, _side) do
    window
  end

  defp edge_of(%Tempo{form: {:span, %Tempo{form: {:value, _}} = from, _to}}, :from) do
    from
  end

  defp edge_of(%Tempo{form: {:span, _from, %Tempo{form: {:value, _}} = to}}, :to) do
    to
  end

  defp edge_of(%Tempo{form: {:span, from, to}}, _side) do
    first_value([from, to])
  end

  defp placeable(span) do
    case frame(span) do
      {:cycle, _} -> {:error, conversion(span, :needs_a_year)}
      _line -> :ok
    end
  end

  defp model_of(%Tempo{} = value, _window) do
    value
  end

  defp model_of(_other, %Tempo{form: {:value, _}} = window) do
    window
  end

  defp model_of(_other, %Tempo{form: {:span, from, to}}) do
    first_value([from, to])
  end

  # A duration may end within the period the other end is written to: a day
  # from January is its first, where January itself would be the month. The
  # end is then written to the duration's own unit, or else to the day.
  defp duration_end(position, %Tempo{form: {:value, units}} = other, duration, kind, span) do
    {finest, _} = List.last(duration.units)
    value = value_at(position, finer_model(other, duration), kind, span)

    if Unit.clock?(finest) or not wider_than_a_day?(units) or
         reads_back?(value, position, kind) do
      value
    else
      [month_units(units), day_units(units)]
      |> Enum.map(&value_at(position, %{other | form: {:value, &1}}, kind, span))
      |> first_reading_back(position, kind)
    end
  end

  defp wider_than_a_day?(units) do
    Unit.compare(Unit.grain(Unit.resolution(units)), :day) == :lt
  end

  defp first_reading_back([month, day], position, kind) do
    if reads_back?(month, position, kind) do
      month
    else
      day
    end
  end

  # The day of a week is one of its days of the week, and any other day is
  # one of its month's.
  defp day_units(units) do
    if Keyword.has_key?(units, :week) do
      Keyword.take(units, [:year, :week]) ++ [day_of_week: 1]
    else
      month_units(units) ++ [day: 1]
    end
  end

  defp month_units(units) do
    if Enum.any?(units, fn {unit, _held} -> Unit.compare(unit, :month) == :lt end) do
      [year: 1, month: 1]
    else
      [month: 1]
    end
  end

  # A duration of hours from a date ends at a time of day: the model takes the duration's finest unit when finer.
  defp finer_model(%Tempo{form: {:value, units}} = model, %Duration{units: duration_units}) do
    {finest, _} = List.last(duration_units)

    if Unit.compare(Unit.resolution(units), finest) == :lt and Unit.clock?(finest) do
      %{model | form: {:value, dated_units(units) ++ clock_minima(finest)}}
    else
      %{model | form: {:value, Shift.finer_fraction(units, duration_units)}}
    end
  end

  # A time of day is on a day, which a week alone does not name.
  defp dated_units(units) do
    if Unit.resolution(units) == :week do
      day_units(units)
    else
      Unit.date_units(units)
    end
  end

  defp clock_minima(finest) do
    [:hour, :minute, :second, :microsecond]
    |> Enum.take_while(&(&1 != finest))
    |> Enum.map(&{&1, 0})
    |> Kernel.++(
      if finest == :microsecond do
        [microsecond: {0, 6}]
      else
        [{finest, 0}]
      end
    )
  end

  @doc """
  An end of a span written 24:00 on a date, with nothing but zeros below the
  hour, read as ISO 8601-1 §5.3.2 (Amendment 1, 2022) has it: the next day's
  first instant, written as the next day's first unit at the resolution
  written. It is placed where the day's extent ends, so a day whose next
  midnight a zone skips ends where the next day begins. Anything else, and a
  24:00 with no date (on the day's cycle, where it stays), is returned as it is.
  """
  @spec next_day_from_end_of_day(term()) :: term()
  def next_day_from_end_of_day(%Tempo{form: {:value, units}} = value) do
    dated = Unit.date_units(units)

    if Unit.end_of_day?(units) and match?([_ | _], dated) do
      next_day_begun(value, dated, units)
    else
      value
    end
  end

  def next_day_from_end_of_day(other) do
    other
  end

  defp next_day_begun(value, dated, units) do
    day = %{value | form: {:value, dated}}

    case extent(day) do
      {:ok, {_start, stop}} when is_integer(stop) ->
        model = %{value | form: {:value, List.keyreplace(units, :hour, 0, {:hour, 0})}}
        value_at(stop, model, :start, value)

      _no_place ->
        value
    end
  end

  @doc """
  The value at a position, written to the resolution of a model value: a
  date end is the period that ends there. An end that is a length is that
  length wherever its span is.
  """
  @spec value_at(Scale.position(), Tempo.t() | Duration.t(), :start | :end, Tempo.t()) ::
          Tempo.t() | Duration.t()
  def value_at(position, model, kind, span)

  def value_at(_position, %Duration{} = length, :end, _span) do
    length
  end

  def value_at(position, %Tempo{form: {:value, _}} = model, kind, %Tempo{} = span)
      when is_integer(position) do
    case frame(span) do
      {:cycle, coarsest} -> cycle_value_at(position, model, kind, coarsest, span)
      _line -> line_value_at(position, model, kind, span)
    end
  end

  # On a cycle a position is read back through the cycle's units; a clock end at the cycle's end stays 24:00.
  defp cycle_value_at(position, %Tempo{form: {:value, units}} = model, kind, coarsest, span) do
    {:ok, length} = Scale.cycle_length(coarsest, span.calendar)

    ticks =
      if kind == :end and position == length do
        position
      else
        Integer.mod(position, length)
      end

    ticks =
      if kind == :end and not clock_unit?(written_unit(units)) do
        ticks - 1
      else
        ticks
      end

    units = Scale.cycle_units(ticks, coarsest, written_unit(units), span.calendar)
    %{model | form: {:value, units}, qualifications: nil}
  end

  defp line_value_at(position, %Tempo{form: {:value, units}} = model, kind, span) do
    frame = frame_of(span)
    resolution = written_unit(units)

    units =
      cond do
        clock_unit?(resolution) and own_axis?(units) ->
          Shift.rewritten(position, units, frame)

        clock_unit?(resolution) ->
          Walk.at_tick(Walk.wall(position, frame), resolution, span.calendar)

        kind == :end ->
          # The day of the last tick before the end, read on the wall clock: so
          # an end at the midnight after a day the clock left out is the day before it.
          Walk.at_day(
            Integer.floor_div(Walk.wall(position - 1, frame), @day),
            day_unit(resolution, units),
            span.calendar
          )

        true ->
          Walk.at_day(
            Integer.floor_div(Walk.wall(position, frame), @day),
            day_unit(resolution, units),
            span.calendar
          )
      end

    value = %{model | form: {:value, units}, qualifications: nil, shift: model.shift}

    if clock_unit?(resolution) do
      at_its_showing(value, position, frame)
    else
      value
    end
  end

  # A reading of the clock that a zone shows twice is written, at its second
  # showing, with the shift the clock has then: the end of the hour from 00:00
  # on a day the clock goes back from 02:00 is 01:00 at the second showing,
  # and with no shift it would be read as the first, an hour earlier.
  defp at_its_showing(%Tempo{shift: nil} = value, position, %{zone: zone}) do
    Zone.at_showing(value, zone, position)
  end

  defp at_its_showing(value, _position, _frame) do
    value
  end

  # A time of day on a week date or an ordinal date is written on that date's own axis.
  defp own_axis?(units) do
    Keyword.has_key?(units, :week) or Keyword.has_key?(units, :day_of_year)
  end

  @doc "Whether a unit, or a part of a second with its precision, is of the clock."
  @spec clock_unit?(Unit.t() | {:microsecond, 1..6}) :: boolean()
  def clock_unit?({:microsecond, _}) do
    true
  end

  def clock_unit?(unit) do
    Unit.clock?(unit)
  end

  # A day of a week is written as a week date where its model is one.
  defp day_unit(:day_of_week, units) do
    if Keyword.has_key?(units, :week) do
      :week_day
    else
      :day
    end
  end

  defp day_unit(:season, units) do
    Season.unit(Keyword.fetch!(units, :season))
  end

  defp day_unit(unit, _units) do
    day_unit(unit)
  end

  defp day_unit(unit) when unit in [:day, :day_of_week, :day_of_year] do
    :day
  end

  defp day_unit(unit) when unit in [:month, :traditional_month] do
    :month
  end

  defp day_unit(unit) when unit in [:year, :decade, :century, :week, :quarter] do
    unit
  end

  defp day_unit(_unit) do
    :day
  end

  @doc """
  The value at a position, written to a model value's resolution in a
  calendar and a zone: how a set operation writes a result's end from the
  operand end that stands there. A model of another calendar is written at
  day resolution, a month of one calendar being no month of another. An end
  of a season is written as its kind is: a month for a meteorological
  season, a day for an astronomical one. A clock resolution is kept, and so
  is an end that is a length.
  """
  @spec at_position(
          Scale.position(),
          Tempo.t() | Duration.t(),
          :start | :end,
          module(),
          Zone.t() | nil
        ) :: Tempo.t() | Duration.t()
  def at_position(position, model, kind, calendar, zone)

  def at_position(_position, %Duration{} = length, :end, _calendar, _zone) do
    length
  end

  def at_position(position, %Tempo{} = model, kind, calendar, zone) do
    model =
      if model.calendar == calendar do
        model
      else
        day_model(model)
      end

    # In a named zone the ends are its wall readings, with no shift of their
    # own. With none, an end that an operand wrote in a zone has that zone no
    # longer and is written at UTC, so that it is the moment still.
    model = placed_model(model, zone)
    context = %Tempo{form: {:span, model, model}, calendar: calendar, zone: zone}
    %{value_at(position, model, kind, context) | calendar: calendar, zone: zone}
  end

  defp placed_model(%Tempo{} = model, %Zone{}) do
    %{model | shift: nil}
  end

  defp placed_model(%Tempo{zone: %Zone{}, shift: nil} = model, nil) do
    %{model | zone: nil, shift: [hour: 0]}
  end

  defp placed_model(%Tempo{} = model, nil) do
    model
  end

  defp day_model(%Tempo{form: {:value, units}} = model) do
    if Unit.clock?(Unit.resolution(units)) do
      model
    else
      %{model | form: {:value, [year: 1, month: 1, day: 1]}}
    end
  end

  # ── Windows ───────────────────────────────────────────────────────────

  @doc """
  A stream of spans, placed or not, with what ends before the `:within`
  window and what starts after it left out.
  """
  @spec windowed(Enumerable.t(), keyword()) :: Enumerable.t()
  def windowed(stream, options) do
    case window_extents(options[:within]) do
      {:ok, [{start, _stop} | _rest] = extents} ->
        {_last_start, stop} = List.last(extents)

        stream
        |> dropped_before(start)
        |> taken_before(stop)
        |> in_gaps_left_out(extents)

      _none ->
        stream
    end
  end

  # A plural window's members may have gaps between them, and what lies
  # only in a gap is not within it.
  defp in_gaps_left_out(stream, [_one]) do
    stream
  end

  defp in_gaps_left_out(stream, extents) do
    Stream.filter(stream, &in_extents?(&1, extents))
  end

  @doc """
  The extent of a window, or `:none` for no window: of a plural window, from
  the start of its first member to the end of its last, the stretch its
  members are looked for in.
  """
  @spec window_extent(Tempo.t() | nil) :: {:ok, extent()} | {:error, Exception.t()} | :none
  def window_extent(%Tempo{} = window) do
    if singular?(window) do
      extent(window)
    else
      with {:ok, extents} <- window_extents(window), do: hull(extents)
    end
  end

  def window_extent(_none) do
    :none
  end

  @doc """
  The extents of a window's members in order, those that meet or overlap
  joined, or `:none` for no window. A span lies within the window where it
  overlaps one of them.
  """
  @spec window_extents(Tempo.t() | nil) :: {:ok, [extent()]} | {:error, Exception.t()} | :none
  def window_extents(%Tempo{} = window) do
    if singular?(window) do
      with {:ok, extent} <- extent(window), do: {:ok, [extent]}
    else
      with {:ok, spans} <- window_placed(window),
           {:ok, spans} <- Limit.take(spans, window),
           {:ok, extents} <- member_extents(spans, window),
           do: some_extents(extents, window)
    end
  end

  def window_extents(_none) do
    :none
  end

  defp some_extents([], window) do
    {:error, conversion(window, :empty_window)}
  end

  defp some_extents(extents, _window) do
    {:ok, extents}
  end

  # A window that recurs with no end is refused as a window.
  defp window_placed(window) do
    case placed(window) do
      {:error, %ConversionError{reason: :unbounded}} ->
        {:error, conversion(window, :unbounded_window)}

      placed ->
        placed
    end
  end

  defp member_extents(spans, window) do
    if Enum.all?(spans, &placed_extent?/1) do
      {:ok, joined_extents(spans)}
    else
      {:error, conversion(window, :unbounded_window)}
    end
  end

  defp placed_extent?(%Placed{start: start, stop: stop}) do
    is_integer(start) and is_integer(stop)
  end

  defp joined_extents(spans) do
    spans
    |> Enum.map(&{&1.start, &1.stop})
    |> Enum.sort()
    |> Enum.reduce([], &joined_extent/2)
    |> Enum.reverse()
  end

  defp joined_extent({start, stop}, [{last_start, last_stop} | rest]) when start <= last_stop do
    [{last_start, max(stop, last_stop)} | rest]
  end

  defp joined_extent(extent, joined) do
    [extent | joined]
  end

  defp hull([{start, _stop} | _rest] = extents) do
    {_last_start, stop} = List.last(extents)
    {:ok, {start, stop}}
  end

  @doc "Whether a span, placed or not, overlaps one of a window's extents; an open end does."
  @spec in_extents?(Placed.t() | Tempo.t(), [extent()]) :: boolean()
  def in_extents?(%Placed{start: start, stop: stop}, extents)
      when is_integer(start) and is_integer(stop) do
    Enum.any?(extents, &Scale.overlap?({start, stop}, &1))
  end

  def in_extents?(%Placed{}, _extents) do
    true
  end

  def in_extents?(%Tempo{} = span, extents) do
    case extent(span) do
      {:ok, {start, stop}} when is_integer(start) and is_integer(stop) ->
        Enum.any?(extents, &Scale.overlap?({start, stop}, &1))

      _open ->
        true
    end
  end

  defp dropped_before(stream, nil) do
    stream
  end

  defp dropped_before(stream, start) do
    Stream.drop_while(stream, &ends_by?(&1, start))
  end

  defp taken_before(stream, nil) do
    stream
  end

  defp taken_before(stream, stop) do
    Stream.take_while(stream, &starts_before?(&1, stop))
  end

  @doc "Whether a span, placed or not, ends at or before a position; an open end does not."
  @spec ends_by?(Tempo.t() | Placed.t(), Scale.position()) :: boolean()
  def ends_by?(%Placed{stop: stop}, start) when is_integer(stop) do
    stop <= start
  end

  def ends_by?(%Placed{}, _start) do
    false
  end

  def ends_by?(occurrence, start) do
    case extent(occurrence) do
      {:ok, {_, stop}} when is_integer(stop) -> stop <= start
      _ -> false
    end
  end

  @doc "Whether a span, placed or not, starts before a position; an open start does."
  @spec starts_before?(Tempo.t() | Placed.t(), Scale.position()) :: boolean()
  def starts_before?(%Placed{start: start}, stop) when is_integer(start) do
    Scale.compare(start, stop) == :lt
  end

  def starts_before?(%Placed{start: nil}, _stop) do
    true
  end

  def starts_before?(occurrence, stop) do
    case extent(occurrence) do
      {:ok, {start, _}} -> Scale.compare(start, stop) == :lt
      _ -> false
    end
  end

  # ── Members ───────────────────────────────────────────────────────────

  @doc """
  What a plural expression is made of (law 6): the values a value with a set
  in a unit allows, the members of a set, the occurrences of a recurrence; a
  singular expression is its own one member.
  """
  @spec members(Tempo.t() | Duration.t(), keyword()) ::
          {:ok, Enumerable.t()} | {:error, Exception.t()}
  def members(expression, options \\ [])

  def members(%Tempo{form: {:value, units}} = value, options) do
    cond do
      Keyword.has_key?(units, :selection) ->
        selected_values(value, options)

      not Unit.anchored?(units) and not is_nil(options[:within]) ->
        placed_members(value, options[:within], Keyword.delete(options, :within))

      Expand.one_span?(units) ->
        {:ok, [value]}

      true ->
        expanded_values(value)
    end
  end

  # A set with exclusions has its members with what they cover taken out (decision 105).
  def members(%Tempo{form: {:all, members}} = set, options) when is_list(members) do
    case Enum.split_with(members, &match?({:except, _}, &1)) do
      {[], members} ->
        {:ok, members}

      {excluded, members} ->
        Exclusions.members(set, members, Enum.map(excluded, &elem(&1, 1)), options)
    end
  end

  # A set read from a stream: its members as they come, those a window holds when one is given.
  def members(%Tempo{form: {:all, members}}, options) do
    {:ok, windowed(members, options)}
  end

  def members(%Tempo{form: {:one, members}}, _options) do
    {:ok, members}
  end

  def members(%Tempo{form: {:every, _, _, _}} = recurrence, options) do
    spans(recurrence, options)
  end

  def members(%Tempo{form: {:span, _, _}} = span, options) do
    spans(span, options)
  end

  def members(%Tempo{form: {:when, _, read_in: _}} = converted, options) do
    spans(converted, options)
  end

  def members(%Tempo{form: {:when, _, _}} = member, _options) do
    {:error, conversion(member, :conditions)}
  end

  def members(%Duration{} = duration, _options) do
    {:error, conversion(duration, :bare_duration)}
  end

  # A value with no year placed by a window, as `placed_value_spans/3`
  # places it: each part of it within the window, a value where the window
  # holds the whole of it.
  defp placed_members(value, window, options) do
    if on_the_line?(window) do
      with {:ok, periods} <- window_periods(window),
           {:ok, values} <- whole_values_in(value, window, periods, options) do
        {:ok, Enum.flat_map(values, &cut_value(&1, periods))}
      end
    else
      members(placed_in(value, window), options)
    end
  end

  defp whole_values_in(value, window, periods, options) do
    placed = placed_in(value, window)

    if Unit.anchored?(elem(placed.form, 1)) do
      members(placed, options)
    else
      in_each_cover(value, periods, options)
    end
  end

  defp cut_value(value, periods) do
    case extent(value) do
      {:ok, extent} ->
        [Placed.new(value, extent)]
        |> cut_to(periods)
        |> Enum.map(& &1.span)

      {:error, _exception} ->
        []
    end
  end

  defp expanded_values(%Tempo{form: {:value, units}} = value) do
    case Expand.expand(units, frame_of(value)) do
      {:ok, stream} -> {:ok, Stream.map(stream, fn units -> %{value | form: {:value, units}} end)}
      {:error, reason} -> {:error, conversion(value, reason)}
    end
  end

  # ── Errors ────────────────────────────────────────────────────────────

  defp conversion(expression, {:no_such_value, _}) do
    ConversionError.exception(value: expression, reason: :no_such_value)
  end

  defp conversion(expression, reason) do
    ConversionError.exception(value: expression, reason: reason)
  end
end
