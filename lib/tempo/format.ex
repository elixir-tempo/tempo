defmodule Tempo.Format do
  @moduledoc false
  # Words for an expression, in a locale, through Localize.
  #
  # An expression is shown as the time it covers. A value written to a year,
  # a quarter, a month or a day is that year, quarter, month or day; a week
  # is shown from its first day to its last, a meteorological season from its
  # first month to its last, an astronomical one from its first day to its
  # last, a decade or a century from its first year to its last, and a value written to a clock
  # unit is its date and time. A format that asks
  # for a finer field than a value has (a day of a month) shows the value
  # as the finer units it covers. A span is shown from its
  # first end to its last as the finer of the two is written, a date end
  # through (law 9) and a clock end as the reading it is. An expression that
  # names several spans is the list of them, and a one-of set its
  # alternatives. A value with no year is shown by the units it has, and one
  # with a list by the locale's list of its entries, runs as ranges; a week
  # or a day of the year with no year has no words. A year before 1 is shown
  # with its era unless a format is asked for.

  alias Localize.DateTime.Relative
  alias Localize.DateTimeIntervalFormatError
  alias Localize.DateTimeInvalidInputError
  alias Localize.Interval
  alias Tempo.{Calendar, ConversionError, Duration, Limit, Season, Shift, Spans, Unit, Walk}

  @to_minus " – "
  # The units a difference is counted in, coarsest first.
  @by_size [:year, :quarter, :month, :week, :day, :hour, :minute, :second]
  # Those a whole one of which may lie between two starts.
  @lying_between [:year, :month, :week, :day, :hour, :minute, :second]
  @day 86_400_000_000
  # The units whose place in a year the locale has no words for without one.
  @needs_year [:week, :day_of_year]

  @doc "A locale's words for an expression or a duration."
  @spec to_string(Tempo.t() | Duration.t(), keyword()) ::
          {:ok, String.t()} | {:error, Exception.t()}
  def to_string(%Duration{units: units}, options) do
    {weeks, rest} = Keyword.pop(units, :week, 0)

    rest =
      if weeks == 0 do
        rest
      else
        Keyword.update(rest, :day, weeks * 7, &(&1 + weeks * 7))
      end

    Localize.Duration.to_string(
      struct(Localize.Duration, Keyword.put_new(rest, :microsecond, {0, 6})),
      Keyword.put_new(options, :except, [])
    )
  end

  def to_string(%Tempo{form: {:one, members}}, options) do
    listed(members, &__MODULE__.to_string(&1, options), :or, options)
  end

  def to_string(%Tempo{} = expression, options) do
    {within, options} = Keyword.pop(options, :within)

    cond do
      cyclic?(expression) and is_nil(within) -> cyclic(expression, options)
      Spans.singular?(expression) -> single(expression, options)
      masked?(expression) -> masked(expression, within, options)
      true -> plural(expression, within, options)
    end
  end

  def to_string(other, _options) do
    {:error, ConversionError.exception(value: other, reason: :not_an_expression)}
  end

  # A value with unspecified digits is some one of the values they allow,
  # and is shown as the stretch those values cover.
  defp masked?(%Tempo{form: {:value, units}}) do
    Enum.any?(units, fn {_, held} -> held == :any or match?({:mask, _}, held) end)
  end

  defp masked?(_expression) do
    false
  end

  # Where the values are one unbroken stretch it is shown as that stretch;
  # where they are apart, as the list of them.
  defp masked(%Tempo{} = value, within, options) do
    with {:ok, spans} <-
           Spans.spans(
             value,
             if within do
               [within: within]
             else
               []
             end
           ),
         {:ok, spans} <- Limit.take(spans, value) do
      extents = Enum.map(spans, &Spans.extent/1)

      if match?([_ | _], spans) and unbroken?(extents) do
        cover(value, hd(spans), hd(extents), List.last(extents), options)
      else
        plural(value, within, options)
      end
    end
  end

  defp unbroken?(extents) do
    extents
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.all?(fn [{:ok, {_, stop}}, {:ok, {start, _}}] -> stop == start end)
  end

  defp cover(value, first, {:ok, {start, _}}, {:ok, {_, stop}}, options) do
    frame = Spans.frame_of(first)

    value
    |> shown_unit()
    |> or_finer(fn unit ->
      from = at(start, unit, frame)

      rendered(
        from,
        at(last_position(stop, unit), unit, frame),
        unit,
        with_era(options, from, unit)
      )
    end)
  end

  defp cyclic?(expression) do
    match?({:cycle, _}, Spans.frame(expression))
  end

  # Each member in its own words: a value as a value, a span as a span.
  defp plural(expression, within, options) do
    with {:ok, members} <-
           Spans.members(
             expression,
             if within do
               [within: within]
             else
               []
             end
           ),
         {:ok, members} <- Limit.take(members, expression) do
      case members do
        [one] -> member(one, expression, options)
        many -> listed(many, &member(&1, expression, options), :standard, options)
      end
    end
  end

  # An expression that is a member of itself has no words of its own to end
  # on, and would be asked for them for ever.
  defp member(%Tempo{form: form}, %Tempo{form: form} = expression, _options) do
    {:error, ConversionError.exception(value: expression, reason: :several)}
  end

  defp member(member, _expression, options) do
    __MODULE__.to_string(member, options)
  end

  defp listed(items, fun, style, options) do
    items
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, acc} ->
      case fun.(item) do
        {:ok, text} -> {:cont, {:ok, acc ++ [text]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> joined(style, options)
  end

  defp joined({:ok, texts}, style, options) do
    Localize.List.to_string(texts, [list_style: style] ++ Keyword.take(options, [:locale]))
  end

  defp joined(error, _style, _options) do
    error
  end

  # ── One span ──────────────────────────────────────────────────────────

  # A value written to a clock unit is the reading it is; a date is the time it covers.
  defp single(%Tempo{form: {:value, _}} = value, options) do
    unit = shown_unit(value)

    with {:ok, span} <- Spans.as_span(value) do
      if Unit.clock?(unit) do
        reading_of(span, unit, options)
      else
        or_finer(unit, &shown(span, &1, options))
      end
    end
  end

  defp single(%Tempo{form: {:span, _, _}} = span, options) do
    with {:ok, [resolved]} <- one_span(span), do: span(resolved, options)
  end

  # A year, a quarter or a month shown in a format that asks for a finer
  # field (a skeleton with a day) is shown as the months or the days it covers.
  defp or_finer(unit, render) do
    case render.(unit) do
      {:error, %DateTimeInvalidInputError{missing: [_ | _]}} = error ->
        finer_shown(unit, render, error)

      words ->
        words
    end
  end

  defp finer_shown(unit, render, _error) when unit in [:year, :quarter] do
    or_finer(:month, render)
  end

  defp finer_shown(:month, render, _error) do
    or_finer(:day, render)
  end

  defp finer_shown(_unit, _render, error) do
    error
  end

  defp reading_of(span, unit, options) do
    with {:ok, {start, _}} <- extent(span) do
      first = at(start, unit, Spans.frame_of(span))
      rendered(first, first, unit, with_era(options, first, unit))
    end
  end

  defp one_span(span) do
    with {:ok, spans} <- Spans.spans(span), do: {:ok, Enum.take(spans, 1)}
  end

  defp span(%Tempo{form: {:span, from, to}} = span, options) do
    from
    |> resolution()
    |> finer(resolution(to))
    |> shown_as()
    |> or_finer(&shown(span, &1, options))
  end

  defp shown_as(:microsecond) do
    :second
  end

  defp shown_as(unit) do
    if unit in [:year, :quarter, :month, :day] or Unit.clock?(unit) do
      unit
    else
      :day
    end
  end

  # A season's end is shown as the month or the day it is, by its kind.
  defp resolution(%Tempo{form: {:value, [year: _year, season: season]}}) do
    Season.unit(season)
  end

  defp resolution(%Tempo{form: {:value, units}}) do
    units
    |> Unit.resolution()
    |> end_unit()
  end

  defp resolution(_other) do
    :day
  end

  defp end_unit(:quarter) do
    :quarter
  end

  defp end_unit(unit) do
    Unit.grain(unit)
  end

  defp finer(a, b) do
    Enum.max_by([a, b], fn unit -> Unit.rank(unit) || 0 end)
  end

  # The unit a value is shown at: itself where CLDR has words for it (a
  # year, a quarter, a month, a day, a clock unit), else the unit it is made of. A
  # week is its days: CLDR numbers weeks by the locale's rules, which need
  # not be the expression's. A meteorological season is its months, and an
  # astronomical one its days.
  defp shown_unit(%Tempo{form: {:value, [year: _year, season: season]}}) do
    Season.unit(season)
  end

  defp shown_unit(%Tempo{form: {:value, units}}) do
    units
    |> Unit.resolution()
    |> unit_shown()
  end

  defp unit_shown(:microsecond) do
    :second
  end

  defp unit_shown(unit) when unit in [:century, :decade] do
    :year
  end

  defp unit_shown(:quarter) do
    :quarter
  end

  defp unit_shown(:week) do
    :day
  end

  defp unit_shown(unit) do
    Unit.grain(unit)
  end

  # A span shown from its first to its last value of a unit.
  defp shown(%Tempo{} = span, unit, options) do
    frame = Spans.frame_of(span)

    with {:ok, {start, stop}} <- extent(span) do
      first = at(start, unit, frame)
      last = at(last_position(stop, unit), unit, end_frame(span, frame))
      rendered(first, last, unit, with_era(options, first, unit))
    end
  end

  # An end written with a time shift of its own is shown on its own clock.
  defp end_frame(%Tempo{form: {:span, _, %Tempo{shift: shift}}}, frame) when is_list(shift) do
    %{frame | shift: shift}
  end

  defp end_frame(_span, frame) do
    frame
  end

  defp extent(span) do
    case Spans.extent(span) do
      {:ok, {start, stop}} when is_integer(start) and is_integer(stop) -> {:ok, {start, stop}}
      {:ok, _open} -> {:error, ConversionError.exception(value: span, reason: :open)}
      error -> error
    end
  end

  # A date unit's last value holds the instant before the end; a clock end is the reading it is.
  defp last_position(stop, unit) do
    if Unit.clock?(unit) do
      stop
    else
      stop - 1
    end
  end

  defp at(position, unit, frame) do
    position
    |> Shift.period_units(unit, frame)
    |> locale_map(frame.calendar)
  end

  defp locale_map(units, calendar) do
    units
    |> Map.new()
    |> Map.put(:calendar, calendar)
  end

  defp rendered(same, same, unit, options) when unit in [:year, :quarter, :month, :day] do
    Localize.Date.to_string(same, options)
  end

  defp rendered(same, same, _clock, options) do
    Localize.DateTime.to_string(same, options)
  end

  defp rendered(%{year: first} = from, %{year: last} = to, :year, options)
       when first < 1 or last < 1 do
    with {:ok, a} <- Localize.Date.to_string(from, Keyword.put(options, :format, :Gy)),
         {:ok, b} <- Localize.Date.to_string(to, Keyword.put(options, :format, :Gy)),
         do: {:ok, a <> @to_minus <> b}
  end

  defp rendered(from, to, _unit, options) do
    Interval.to_string(from, to, options)
  end

  defp with_era(options, %{year: year}, unit) when year < 1 do
    if Keyword.has_key?(options, :format) do
      options
    else
      Keyword.put(options, :format, era_format(unit))
    end
  end

  defp with_era(options, _first, _unit) do
    options
  end

  defp era_format(:year) do
    :Gy
  end

  # CLDR has no format for a quarter and an era, so a quarter before the
  # year 1 is asked for in months, and is shown as them.
  defp era_format(unit) when unit in [:quarter, :month] do
    :GyMMM
  end

  defp era_format(:day) do
    :GyMMMd
  end

  defp era_format(_clock) do
    :GyMMMd
  end

  # ── No year ───────────────────────────────────────────────────────────

  # A value with no year is the units it is written in; a span its two ends.
  # A value with a list in a date unit is the locale's list of its entries,
  # a run of three or more as a range ("Mon – Thu and Sun"); any other
  # expression of several is the list of its members. A value with a unit the
  # locale has no words for without a year needs one: it is never said
  # without that unit.
  defp cyclic(%Tempo{form: {:value, units}} = value, options) do
    units = Unit.cyclic(units)

    cond do
      not worded?(units) ->
        {:error, ConversionError.exception(value: value, reason: :needs_a_year)}

      said_whole?(units) ->
        cyclic_text(locale_map(units, value.calendar), units, options)

      true ->
        cyclic_list(value, listed_entries(units), options)
    end
  end

  defp cyclic(
         %Tempo{form: {:span, %Tempo{form: {:value, a}} = from, %Tempo{form: {:value, b}}}} = span,
         options
       ) do
    if Enum.all?([a, b], &(worded?(&1) and said_whole?(&1))) do
      locale_map(a, from.calendar)
      |> Interval.to_string(locale_map(b, from.calendar), options)
      |> cyclic_span(span)
    else
      {:error, ConversionError.exception(value: span, reason: :needs_a_year)}
    end
  end

  defp cyclic(expression, options) do
    cyclic_list(expression, :none, options)
  end

  defp cyclic_list(%Tempo{form: {:value, units}} = value, {unit, numbers}, options) do
    numbers
    |> Unit.runs()
    |> listed(&cyclic(run_of(value, units, unit, &1), options), :standard, options)
  end

  # A mask with no year is some one of its values, which no list of them
  # says; it needs a year to be shown as the stretch they cover.
  defp cyclic_list(expression, :none, options) do
    if Spans.singular?(expression) or masked?(expression) do
      {:error, ConversionError.exception(value: expression, reason: :needs_a_year)}
    else
      plural(expression, nil, options)
    end
  end

  # Two ends of different units (a Monday and a February) are no span the
  # locale has words for; they are placed by a year.
  defp cyclic_span({:error, %DateTimeIntervalFormatError{reason: :mixed_endpoints}}, span) do
    {:error, ConversionError.exception(value: span, reason: :needs_a_year)}
  end

  defp cyclic_span(words, _span) do
    words
  end

  # A quarter with no year has words of its own ("Q1") but none beside
  # another unit.
  defp worded?(units) do
    keys = Keyword.keys(units)

    not Enum.any?(keys, &(&1 in @needs_year)) and (keys == [:quarter] or :quarter not in keys)
  end

  defp said_whole?(quarter: quarter) do
    is_integer(quarter) and quarter > 0
  end

  defp said_whole?(units) do
    Unit.plain?(units) and Unit.concrete?(units)
  end

  defp held_once?([]) do
    true
  end

  defp held_once?(units) do
    Unit.plain?(units) and Unit.concrete?(units)
  end

  defp numbers_of(%Range{} = range) do
    Enum.to_list(range)
  end

  defp numbers_of(entry) do
    [entry]
  end

  # The value with one entry of its list, or the span of a run of them.
  defp run_of(value, units, unit, first..last//_) do
    %{value | form: {:span, run_of(value, units, unit, first), run_of(value, units, unit, last)}}
  end

  defp run_of(value, units, unit, number) do
    %{value | form: {:value, List.keyreplace(units, unit, 0, {unit, number})}}
  end

  # The one date unit of a value that holds a list of whole numbers counted
  # from the start, its finest unit, beside units that each hold one. A run
  # of a coarser unit is no span (9 AM on Monday to Friday is five hours),
  # nor is a run of clock readings, so their entries are listed one by one.
  defp listed_entries(units) do
    case Enum.filter(units, fn {_unit, held} -> is_list(held) end) do
      [{unit, held}] ->
        entries_of(unit, held, Keyword.delete(units, unit), Unit.resolution(units))

      _other ->
        :none
    end
  end

  defp entries_of(unit, held, rest, unit) do
    numbers = Enum.flat_map(held, &numbers_of/1)

    if not Unit.clock?(unit) and Enum.all?(numbers, &(is_integer(&1) and &1 > 0)) and
         held_once?(rest) do
      {unit, numbers}
    else
      :none
    end
  end

  defp entries_of(_unit, _held, _rest, _resolution) do
    :none
  end

  defp cyclic_text(map, units, options) do
    case {Unit.date_units(units), Unit.clock_units(units)} do
      {[], _clock} -> Localize.Time.to_string(map, options)
      {_date, []} -> Localize.Date.to_string(map, options)
      {_date, _clock} -> Localize.DateTime.to_string(map, options)
    end
  end

  # ── Relative ──────────────────────────────────────────────────────────

  @doc "A locale's words for where an expression starts relative to another: yesterday, in 3 hours."
  @spec to_relative_string(Tempo.t(), keyword()) :: {:ok, String.t()} | {:error, Exception.t()}
  def to_relative_string(%Tempo{} = value, options) do
    {from, options} = Keyword.pop_lazy(options, :from, &Tempo.utc_now/0)
    {unit, options} = Keyword.pop(options, :unit)

    with {:ok, there} <- reading(value, Spans.frame_of(value)),
         {:ok, here} <- reading(from, here_frame(from, value)) do
      {unit, count} = counted(unit, value, there, here)
      Relative.to_string(count, [unit: unit] ++ options)
    end
  end

  def to_relative_string(other, _options) do
    {:error, ConversionError.exception(value: other, reason: :not_an_expression)}
  end

  # Where both are zoned the reference is read on the value's clock.
  defp here_frame(from, value) do
    {here, there} = {Spans.frame_of(from), Spans.frame_of(value)}

    if here.frame == :utc and there.frame == :utc do
      there
    else
      here
    end
  end

  # The start of an expression as a wall reading on a frame: its units to the second.
  defp reading(%Tempo{} = expression, frame) do
    with :ok <- anchored(expression),
         {:ok, [first | _]} <- one_span(expression),
         {:ok, {start, _}} <- extent_start(first) do
      wall = Walk.wall(start, frame)
      units = Walk.at_tick(wall, :second, frame.calendar)
      {:ok, %{units: units, wall: wall, at: start, line: frame.frame, calendar: frame.calendar}}
    end
  end

  defp extent_start(span) do
    case Spans.extent(span) do
      {:ok, {start, _}} = ok when is_integer(start) -> ok
      _ -> {:error, ConversionError.exception(value: span, reason: :open)}
    end
  end

  defp anchored(expression) do
    if cyclic?(expression) do
      {:error, ConversionError.exception(value: expression, reason: :needs_a_year)}
    else
      :ok
    end
  end

  # A unit asked for is the unit counted in. Where none is, it is the
  # largest of which a whole one lies between the two starts, and never one
  # finer than the expression is written to: two minutes across midnight are
  # two minutes, and the year a day is in is this year.
  defp counted(nil, value, there, here) do
    own = own_unit(value)
    between = Enum.find(@lying_between, own, &whole?(there, here, &1))

    if coarser?(between, own) do
      {between, difference(there, here, between)}
    else
      {own, periods(there, here, own)}
    end
  end

  defp counted(unit, _value, there, here) do
    {unit, difference(there, here, unit)}
  end

  defp coarser?(unit, other) do
    size(unit) < size(other)
  end

  defp size(unit) do
    Enum.find_index(@by_size, &(&1 == unit))
  end

  # The unit an expression is written to, among those counted in.
  defp own_unit(%Tempo{form: {:value, _}} = value) do
    counted_as(resolution(value))
  end

  defp own_unit(%Tempo{form: {:span, %Tempo{} = from, _}}) do
    own_unit(from)
  end

  defp own_unit(_other) do
    :second
  end

  defp counted_as(unit) when unit in [:century, :decade] do
    :year
  end

  defp counted_as(unit) do
    if unit in @by_size do
      unit
    else
      :second
    end
  end

  # Whether a whole one of a unit lies between two starts: a year and a
  # month by the calendar's own, from a day and a time to the same again.
  defp whole?(there, here, :year) do
    {earlier, later} = in_order(there, here)

    reached =
      if within_year(later) < within_year(earlier) do
        1
      else
        0
      end

    later.units[:year] - earlier.units[:year] - reached >= 1
  end

  defp whole?(there, here, :month) do
    {earlier, later} = in_order(there, here)

    reached =
      if within_month(later) < within_month(earlier) do
        1
      else
        0
      end

    difference(later, earlier, :month) - reached >= 1
  end

  defp whole?(there, here, :week) do
    abs(passed(there, here)) >= 7 * @day
  end

  defp whole?(there, here, :day) do
    abs(passed(there, here)) >= @day
  end

  defp whole?(there, here, unit) do
    abs(passed(there, here)) >= Unit.ticks(unit)
  end

  defp in_order(there, here) do
    if passed(there, here) < 0 do
      {there, here}
    else
      {here, there}
    end
  end

  defp within_year(%{units: units} = reading) do
    {units[:month], units[:day], Integer.mod(reading.wall, @day)}
  end

  defp within_month(%{units: units} = reading) do
    {units[:day], Integer.mod(reading.wall, @day)}
  end

  # The time that passes between two starts, and the periods of a unit of
  # the clock it carries one into from the other: half past twelve is in
  # the hour of twelve.
  defp passed(%{line: :utc} = there, %{line: :utc} = here) do
    there.at - here.at
  end

  defp passed(there, here) do
    there.wall - here.wall
  end

  defp periods(there, here, unit) when unit in [:hour, :minute, :second] do
    ticks = Unit.ticks(unit)
    Integer.floor_div(Integer.mod(here.wall, ticks) + passed(there, here), ticks)
  end

  defp periods(there, here, unit) do
    difference(there, here, unit)
  end

  defp difference(there, here, :year) do
    there.units[:year] - here.units[:year]
  end

  # A quarter and a week are counted as a year and a month are, by the
  # periods of the calendar: the first of July is next quarter from the
  # last of June, and a Monday next week from the Friday before it.
  defp difference(there, here, :quarter) do
    quarter(there) - quarter(here)
  end

  defp difference(there, here, :month) do
    there.units[:year] * 12 + there.units[:month] -
      (here.units[:year] * 12 + here.units[:month])
  end

  defp difference(there, here, :week) do
    div(week_begins(there) - week_begins(here), Calendar.days_in_week(there.calendar))
  end

  defp difference(there, here, :day) do
    Integer.floor_div(there.wall, @day) - Integer.floor_div(here.wall, @day)
  end

  # Hours, minutes and seconds are those that pass: across a change of a
  # zone's clock that is not the difference of the two readings.
  defp difference(there, here, unit) do
    div(passed(there, here), Unit.ticks(unit))
  end

  defp day_of(%{wall: wall}) do
    Integer.floor_div(wall, @day)
  end

  defp quarter(%{calendar: calendar} = reading) do
    [year: year, quarter: quarter] = Walk.at_day(day_of(reading), :quarter, calendar)
    year * 4 + quarter
  end

  defp week_begins(%{calendar: calendar} = reading) do
    {:ok, day} = Calendar.first_day(calendar, Walk.at_day(day_of(reading), :week, calendar))
    day
  end
end
