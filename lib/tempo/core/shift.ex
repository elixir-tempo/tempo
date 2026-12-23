defmodule Tempo.Shift do
  @moduledoc false
  # One arithmetic: an expression moved by a duration, and the rounding,
  # truncation and extension of a value to a unit.
  #
  # A value is shifted at its own resolution, extended to the duration's
  # finest unit where that is finer: a year a day on is its second day. The
  # move is one of the position of the value's start (`Tempo.Spans.shifted/4`:
  # the calendar part through the calendar's `shift_date`, the clock part in
  # ticks through the zone), and the value is written back at the moved
  # position on its own axis: a week date stays a week date, a time of day a
  # time of day. A value with no year is shifted in each of a run of years
  # and is the one answer they agree on, or an error when they disagree.
  # A value that names several (a set in a unit, a mask) is each value it
  # names shifted, gathered back into one value where one can hold them.

  alias Tempo.{
    Algebra,
    Calendar,
    ConversionError,
    Disambiguation,
    Duration,
    Expand,
    InvalidDateError,
    Limit,
    Scale,
    Season,
    Spans,
    Unit,
    Validate,
    Walk,
    Zone
  }

  @day 86_400_000_000
  @sample_years 33

  # The least value of each unit a value's out-of-range parts are carried
  # from, and the unit of a duration that carries them.
  @carried_from [
    month: 1,
    week: 1,
    day: 1,
    day_of_year: 1,
    day_of_week: 1,
    hour: 0,
    minute: 0,
    second: 0
  ]
  @carried_by [
    month: :month,
    week: :week,
    day: :day,
    day_of_year: :day,
    day_of_week: :day,
    hour: :hour,
    minute: :minute,
    second: :second
  ]

  @type expression :: Tempo.t()

  # ── Shifting ──────────────────────────────────────────────────────────

  @doc """
  An expression moved by a duration: a value, a span end by end, a set
  member by member. A step of the calendar that lands on a reading the
  zone's clock skips or shows twice is resolved as `mode` says
  (`Tempo.Zone.resolved_at_wall/3`); the default is `:compatible`.
  """
  @spec shift(expression(), Duration.t(), atom()) :: {:ok, expression()} | {:error, Exception.t()}
  def shift(expression, by, mode \\ :compatible)

  # A duration of no units is no length, and moves nothing.
  def shift(%Tempo{} = expression, %Duration{units: []}, _mode) do
    {:ok, expression}
  end

  # A season moved by whole years is the season of another year. It has no
  # other move that is a season: a month on from a season is no season.
  def shift(
        %Tempo{form: {:value, [year: year, season: season]}} = value,
        %Duration{units: units} = by,
        _mode
      )
      when is_integer(year) and is_integer(season) do
    case units do
      [year: years] -> {:ok, %{value | form: {:value, [year: year + years, season: season]}}}
      _finer -> {:error, conversion(%{value | metadata: %{}}, {:season_moved, by})}
    end
  end

  def shift(%Tempo{form: {:value, units}} = value, %Duration{} = by, mode) do
    cond do
      Keyword.has_key?(units, :selection) ->
        {:error, conversion(value, :selection)}

      Keyword.has_key?(units, :group) ->
        {:error, conversion(value, :group)}

      Unit.anchored?(units) and Unit.concrete?(units) and Expand.one_span?(units) ->
        shift_one(value, by, mode)

      Unit.anchored?(units) ->
        shift_each(value, by, mode)

      true ->
        shift_unanchored(value, by)
    end
  end

  def shift(%Tempo{form: {:span, from, to}} = span, %Duration{} = by, mode) do
    if not Duration.exact?(by) and several_lengths?(from, to) do
      shift_spans(span, by, mode)
    else
      shift_ends(span, from, to, by, mode)
    end
  end

  def shift(%Tempo{form: {:every, first, bound, rule}} = recurrence, %Duration{} = by, mode) do
    with {:ok, first} <- shift(first, by, mode),
         {:ok, bound} <- shift_bound(bound, by, mode, starts_in(first, rule)) do
      {:ok, %{recurrence | form: {:every, first, bound, rule}}}
    end
  end

  # A set's exclusions move with its members (decision 106).
  def shift(%Tempo{form: {kind, members}} = set, %Duration{} = by, mode)
      when kind in [:all, :one] do
    with :ok <- Spans.whole(set),
         {:ok, shifted} <- each(members, &shifted_entry(&1, by, mode)),
         do: {:ok, %{set | form: {kind, shifted}}}
  end

  def shift(%Tempo{} = expression, %Duration{}, _mode) do
    {:error, conversion(expression, :conditions)}
  end

  def shift(%Duration{} = duration, _by, _mode) do
    {:error, conversion(duration, :bare_duration)}
  end

  @doc """
  An expression with each value written with parts out of range carried
  into range, as ISO 8601-2's Amendment 1 (2025) reads them (§14.5, D.3.1):
  `2018Y13M` is January 2019 and `2020Y2M59D` is 30 March 2020. A value is
  carried when it has a year and a date, holds whole numbers no lower than
  its units' least, and is no date as written: its parts are offsets from
  their least, added in turn. A negative day counts back from the end of its
  month (§4.4.1.4) and is not carried. Anything else is left as it is, for
  validation to answer.
  """
  @spec carried(term()) :: {:ok, term()} | {:error, Exception.t()}
  def carried(%Tempo{form: {:value, units}} = value) do
    if carriable?(value, units) do
      carried_value(value, units)
    else
      {:ok, value}
    end
  end

  def carried(%Tempo{form: {:span, from, to}} = span) do
    with {:ok, from} <- carried(from),
         {:ok, to} <- carried(to) do
      {:ok, %{span | form: {:span, from, to}}}
    end
  end

  def carried(%Tempo{form: {:every, first, bound, rule}} = recurrence) do
    with {:ok, first} <- carried(first),
         {:ok, bound} <- carried(bound) do
      {:ok, %{recurrence | form: {:every, first, bound, rule}}}
    end
  end

  def carried(%Tempo{form: {kind, members}} = set)
      when kind in [:all, :one] and is_list(members) do
    with {:ok, members} <- carried_members(members) do
      {:ok, %{set | form: {kind, members}}}
    end
  end

  def carried(other) do
    {:ok, other}
  end

  defp carried_members(members) do
    results = Enum.map(members, &carried_member/1)
    error = Enum.find(results, &match?({:error, _}, &1))

    if is_nil(error) do
      {:ok, Enum.map(results, &elem(&1, 1))}
    else
      error
    end
  end

  defp carried_member({:except, member}) do
    with {:ok, member} <- carried(member) do
      {:ok, {:except, member}}
    end
  end

  defp carried_member(member) do
    carried(member)
  end

  defp carriable?(value, [{:year, year} | [_ | _] = parts]) when is_integer(year) do
    Enum.all?(parts, &carriable_part?/1) and no_date?(value)
  end

  defp carriable?(_value, _units) do
    false
  end

  defp carriable_part?({:microsecond, {part, _precision}}) do
    is_integer(part)
  end

  defp carriable_part?({unit, n}) when is_integer(n) do
    Keyword.has_key?(@carried_from, unit) and n >= 0
  end

  defp carriable_part?(_part) do
    false
  end

  defp no_date?(value) do
    match?({:error, %InvalidDateError{}}, Validate.run(value))
  end

  # The value at the least of each unit, moved by the offsets of its parts
  # from their least, on the clock as it reads (a zone or a shift is put
  # back after).
  defp carried_value(%Tempo{zone: zone, shift: offset} = value, [year | parts]) do
    least = %{value | form: {:value, [year | Enum.map(parts, &least/1)]}, zone: nil, shift: nil}

    with {:ok, by} <- Duration.new(offsets(parts)),
         {:ok, carried} <- shift(least, by) do
      {:ok, %{carried | zone: zone, shift: offset}}
    end
  end

  defp least({:microsecond, _} = part) do
    part
  end

  defp least({unit, _n}) do
    {unit, Keyword.fetch!(@carried_from, unit)}
  end

  defp offsets(parts) do
    for {unit, n} <- parts,
        unit != :microsecond,
        n != Keyword.fetch!(@carried_from, unit) do
      {Keyword.fetch!(@carried_by, unit), n - Keyword.fetch!(@carried_from, unit)}
    end
  end

  defp shift_bound(%Tempo{} = until, by, mode, starts_in) do
    moved_through(until, &shift(&1, by, mode), {:recurrence, starts_in})
  end

  defp shift_bound(count_or_infinity, _by, _mode, _starts_in) do
    {:ok, count_or_infinity}
  end

  # The finest unit an occurrence of a recurrence may start in: of its first,
  # its period and its rule.
  defp starts_in(%Tempo{form: {:span, from, to}}, rule) do
    selected =
      rule
      |> List.wrap()
      |> Keyword.get(:selection, [])
      |> written_in()

    [from, to]
    |> Enum.flat_map(&written_in/1)
    |> Enum.concat(selected)
    |> Enum.max_by(&Unit.rank/1, fn -> :day end)
  end

  # A first span that names several, shifted, may be a set of them.
  defp starts_in(%Tempo{form: {:all, [first | _]}}, rule) do
    starts_in(first, rule)
  end

  defp starts_in(%Tempo{}, _rule) do
    :day
  end

  defp written_in(%Tempo{form: {:value, units}}) do
    [Unit.resolution(units)]
  end

  defp written_in(%Duration{units: units}) do
    Keyword.keys(units)
  end

  defp written_in(selection) when is_list(selection) do
    selection
    |> Keyword.keys()
    |> Enum.filter(&Unit.clock?/1)
  end

  defp written_in(_open) do
    []
  end

  defp shift_ends(span, from, to, by, mode) do
    case shift_span(span, from, to, by, mode) do
      {:ok, %Tempo{form: {:span, %Tempo{form: {kind, _}}, _}}} when kind != :value ->
        shift_spans(span, by, mode)

      {:ok, %Tempo{form: {:span, _, %Tempo{form: {kind, _}}}}} when kind != :value ->
        shift_spans(span, by, mode)

      result ->
        result
    end
  end

  # A span between two values, one of them several, is several lengths, and a
  # step with a month in it keeps each.
  defp several_lengths?(%Tempo{form: {:value, from}}, %Tempo{form: {:value, to}}) do
    not (Unit.concrete?(from) and Unit.concrete?(to))
  end

  defp several_lengths?(_from, _to) do
    false
  end

  # A span whose ends shift to no one value is each span it names shifted.
  defp shift_spans(span, by, mode) do
    with {:ok, spans} <- Spans.spans(span),
         do: shift_members(span, Enum.to_list(spans), by, mode)
  end

  # ── One value with a year ─────────────────────────────────────────────

  # The value extended to the duration's finest unit, its start moved, and
  # the result written back on the value's own axis at that resolution.
  defp shift_one(%Tempo{form: {:value, units}} = value, %Duration{units: by_units} = by, mode) do
    case {Keyword.has_key?(units, :week), Keyword.pop(by_units, :year)} do
      {true, {years, rest}} when is_integer(years) ->
        with {:ok, value} <- week_years_on(value, years),
             do: shift_rest(value, %Duration{units: rest}, mode)

      _ ->
        shift_at(value, by, mode)
    end
  end

  defp shift_rest(value, %Duration{units: []}, _mode) do
    {:ok, value}
  end

  defp shift_rest(value, by, mode) do
    shift_one(value, by, mode)
  end

  # A week date a year on keeps its week and weekday, the week clamped to the year's last.
  defp week_years_on(%Tempo{form: {:value, units}, calendar: calendar} = value, years) do
    [year: year, week: week] = Keyword.take(plain(units), [:year, :week])
    moved_year = year + years

    case Calendar.weeks_in_year(calendar, moved_year) do
      weeks when is_integer(weeks) ->
        moved = [year: moved_year, week: min(week, weeks)] ++ Keyword.drop(units, [:year, :week])
        {:ok, %{value | form: {:value, annotated(moved, units)}}}

      {:error, reason} ->
        {:error, conversion(value, reason)}
    end
  end

  defp shift_at(%Tempo{form: {:value, units}} = value, by, mode) do
    frame = Spans.frame_of(value)
    extended = extended(units, by, value.calendar)

    with {:ok, {start, _stop}} <- extent(plain(extended), frame, value),
         {:ok, moved} <- Spans.shifted(start, by, frame, value, mode) do
      extended = begun_at(moved, extended, by, frame)
      {:ok, rezoned(%{value | form: {:value, rewritten(moved, extended, frame)}}, value, moved)}
    end
  end

  # A quarter moved by months is a quarter only where one begins: a month on
  # from January to March is no quarter, and is written as the month it
  # begins in, as a year a month on is a month.
  defp begun_at(moved, [year: _, quarter: _] = extended, %Duration{units: by}, frame) do
    [year: year, quarter: quarter] = rewritten(moved, extended, frame)
    begins = Expand.extent([year: year, quarter: quarter], frame)

    if Keyword.has_key?(by, :month) and not match?({:ok, {^moved, _stop}}, begins) do
      [year: 1, month: 1]
    else
      extended
    end
  end

  defp begun_at(_moved, extended, _by, _frame) do
    extended
  end

  # Annotated units as their stated values: `2018±2Y` is shifted as 2018. A
  # group's size is no annotation.
  defp plain(units) do
    Enum.map(units, fn
      {:group, held} -> {:group, held}
      {unit, {n, :leap}} when is_integer(n) -> {unit, {n, :leap}}
      {unit, {n, _annotation}} when is_integer(n) -> {unit, n}
      other -> other
    end)
  end

  defp extent(units, frame, value) do
    case Expand.extent(units, frame) do
      {:ok, extent} -> {:ok, extent}
      {:error, reason} -> {:error, conversion(value, reason)}
    end
  end

  # A duration's finest unit, as the unit of a value: a week on a date is a day's step.
  defp extended(units, %Duration{units: by}, calendar) do
    {finest_unit, _amount} = List.last(by)

    case finest_unit do
      :week ->
        if Keyword.has_key?(units, :week) do
          units
        else
          extended_to(units, :day, calendar)
        end

      finest ->
        units
        |> extended_to(finest, calendar)
        |> finer_fraction(by)
    end
  end

  @doc false
  # A part of a second written to the finer of the value's precision and the
  # duration's: a tenth of a second on by `PT0.25S` is in hundredths.
  @spec finer_fraction(Unit.units(), Unit.units()) :: Unit.units()
  def finer_fraction(units, by) do
    case {Keyword.get(units, :microsecond), Keyword.get(by, :microsecond)} do
      {{microseconds, precision}, {_, finer}} when finer > precision ->
        Keyword.replace!(units, :microsecond, {microseconds, finer})

      _same_or_none ->
        units
    end
  end

  # Units extended to a finer unit with first values: a year to its first day.
  # A week date reaches a day as its first weekday, which is the day's unit; a
  # century or a decade is first written as its first year.
  @doc false
  @spec extended_to(Unit.units(), Unit.t(), module()) :: Unit.units()
  def extended_to(units, unit, calendar) do
    if Unit.compare(unit, Unit.grain(Unit.resolution(units))) == :gt do
      units
      |> as_years(calendar)
      |> as_months(calendar)
      |> filled_down_to(unit)
    else
      units
    end
  end

  # A year's first weekday is that of its first week.
  defp filled_down_to([year: _year] = units, :day_of_week) do
    units ++ [week: 1, day_of_week: 1]
  end

  # A century's first decade is that of its first year.
  defp filled_down_to([year: year], :decade) do
    [decade: Integer.floor_div(year, 10)]
  end

  # A century or a decade written as its first year is already at the year.
  defp filled_down_to(units, unit) do
    if written_to?(units, unit) do
      units
    else
      with_first(Expand.filled_to(units, unit), unit)
    end
  end

  defp with_first(filled, unit) do
    if written_to?(filled, unit) do
      filled
    else
      filled ++ [{unit, Unit.minimum(unit)}]
    end
  end

  defp written_to?(units, unit) do
    units
    |> List.last()
    |> elem(0)
    |> Unit.grain() == unit
  end

  defp as_years([{unit, _} | _] = units, calendar) when unit in [:century, :decade] do
    case Expand.day_span(calendar, plain(units)) do
      {:ok, {first, _}} -> Walk.at_day(first, :year, calendar)
      {:error, _} -> units
    end
  end

  defp as_years(units, _calendar) do
    units
  end

  # A quarter as the month it begins in: an hour written after a quarter is
  # that hour of each of its days, not of its first.
  defp as_months([year: year, quarter: quarter] = units, calendar)
       when is_integer(year) and is_integer(quarter) do
    case Expand.day_span(calendar, units) do
      {:ok, {first, _}} -> Walk.at_day(first, :month, calendar)
      {:error, _} -> units
    end
  end

  defp as_months(units, _calendar) do
    units
  end

  # The units at a position, on the axis and at the resolution of a model's
  # units, with the model's annotations carried onto the same units.
  @doc false
  @spec rewritten(Scale.position(), Unit.units(), Spans.frame()) :: Unit.units()
  def rewritten(position, model, frame) do
    wall = Walk.wall(position, frame)
    day = Integer.floor_div(wall, @day)
    clock = Integer.mod(wall, @day)
    date = date_units(day, Unit.date_units(model), frame.calendar)
    clock = clock_units(clock, Unit.clock_units(model))
    annotated(date ++ clock, model)
  end

  defp date_units(_day, [], _calendar) do
    []
  end

  defp date_units(day, model, calendar) do
    {y, m, d} = Calendar.date(calendar, day)

    cond do
      Keyword.has_key?(model, :week) ->
        {:ok, {week_year, week}} = Calendar.week_of_year(calendar, y, m, d)

        # A day of a numbered week is counted from the day the week
        # begins on, whichever day of the week that is.
        weekday =
          if Keyword.has_key?(model, :day_of_week) do
            [day_of_week: day_of(calendar, week_year, week, day)]
          else
            []
          end

        [year: week_year, week: week] ++ weekday

      Keyword.has_key?(model, :day_of_year) ->
        {:ok, day_of_year} = Calendar.day_of_year(calendar, y, m, d)
        [year: y, day_of_year: day_of_year]

      true ->
        Walk.at_day(day, day_unit(Unit.resolution(model), model), calendar)
    end
  end

  defp day_of(calendar, week_year, week, day) do
    {:ok, {first, _after_last}} = Calendar.period(calendar, :week, week_year, week)
    day - first + 1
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

  defp clock_units(_ticks, []) do
    []
  end

  defp clock_units(ticks, model) do
    case List.last(model) do
      {:microsecond, {_, precision}} -> Scale.clock_at(ticks, {:microsecond, precision})
      {unit, _} -> Scale.clock_at(ticks, unit)
    end
  end

  defp annotated(units, model) do
    Enum.map(units, fn {unit, value} ->
      case Keyword.get(model, unit) do
        {n, annotation} when is_integer(n) and (is_list(annotation) or annotation == :leap) ->
          {unit, {value, annotation}}

        _plain ->
          {unit, value}
      end
    end)
  end

  # ── A value with no year ──────────────────────────────────────────────

  # Placed in each of a run of years and shifted there; the answer the years
  # agree on, with the placed units stripped, or an error where they differ.
  defp shift_unanchored(%Tempo{form: {:value, units}} = value, by) do
    cyclic = Unit.cyclic(units)

    coarsest =
      case cyclic do
        [] -> :year
        [_ | _] -> Unit.coarsest(cyclic)
      end

    answers =
      value.calendar
      |> sample_years()
      |> Enum.map(fn year ->
        prefix =
          case cyclic do
            [] -> [year: year]
            [_ | _] -> Expand.filled_to(placing(year, coarsest), coarsest)
          end

        placed_units = prefix ++ cyclic
        placed = %{value | form: {:value, placed_units}}
        added = Keyword.keys(placed_units) -- Keyword.keys(cyclic)

        with {:ok, shifted} <- shift(placed, by), do: {:ok, stripped(shifted, added)}
      end)
      |> Enum.uniq()

    any_year = Enum.filter(units, &match?({:year, :any}, &1))

    case answers do
      [{:ok, agreed}] -> {:ok, prefixed(agreed, any_year)}
      [{:error, _} = error] -> error
      _several -> {:error, conversion(value, :needs_a_year)}
    end
  end

  # The units a placement added, taken off every value of a result.
  defp stripped(%Tempo{form: {:value, units}} = value, added) do
    %{value | form: {:value, Enum.reject(units, fn {unit, _} -> unit in added end)}}
  end

  defp stripped(%Tempo{form: {kind, members}} = set, added) when kind in [:all, :one] do
    %{set | form: {kind, Enum.map(members, &stripped(&1, added))}}
  end

  defp prefixed(%Tempo{form: {:value, units}} = value, prefix) do
    %{value | form: {:value, prefix ++ units}}
  end

  defp prefixed(%Tempo{form: {kind, members}} = set, prefix) when kind in [:all, :one] do
    %{set | form: {kind, Enum.map(members, &prefixed(&1, prefix))}}
  end

  # A year and, for a day of the week alone, a week to hang it on.
  defp placing(year, :day_of_week) do
    [year: year, week: 1]
  end

  defp placing(year, _coarsest) do
    [year: year]
  end

  defp sample_years(calendar) do
    {year, _, _} = Calendar.date(calendar, Calendar.iso_days(Calendar.default(), 2000, 1, 1))
    half = div(@sample_years, 2)
    Enum.to_list((year - half)..(year + half))
  end

  # ── Several values ────────────────────────────────────────────────────

  # Each value a plural value names shifted, gathered into one value where its
  # units can hold them all: the held units kept where the shift passes them
  # by, one unit of a list where only one differs, else a set of the values.
  defp shift_each(%Tempo{form: {:value, units}} = value, by, mode) do
    with {:ok, members} <- Spans.members(%{value | form: {:value, plain(units)}}),
         members = Enum.map(members, &plain_member/1),
         {:ok, shifted} <- each(members, &shift(&1, by, mode)) do
      {:ok, gathered(value, units, members, Enum.map(shifted, &reannotated(&1, units)))}
    end
  end

  defp plain_member(%Tempo{form: {:value, units}} = member) do
    %{member | form: {:value, plain(units)}}
  end

  defp reannotated(%Tempo{form: {:value, shifted}} = member, model) do
    %{member | form: {:value, annotated(shifted, model)}}
  end

  defp gathered(value, units, members, shifted) do
    plural = for {unit, held} <- units, not Unit.singular?(held), do: unit

    cond do
      Enum.sort(shifted) == Enum.sort(members) ->
        value

      passed_by?(plural, members, shifted) ->
        [%Tempo{form: {:value, first}} | _] = shifted
        %{value | form: {:value, Enum.map(first, &kept(&1, units, plural))}}

      as_written?(value, units, shifted) ->
        %{value | form: {:value, as_written(units, shifted)}}

      mask?(units) ->
        one_of(value, one_unit_differs(value, Enum.uniq(shifted)))

      true ->
        one_unit_differs(value, Enum.uniq(shifted))
    end
  end

  # The units a value was written with, holding what the first shifted value
  # holds: a time on each day of June moved a month is that time on each day
  # of July, where July's days are the shifted values and no others.
  defp as_written(units, [%Tempo{form: {:value, first}} | _]) do
    Enum.map(units, fn {unit, held} -> {unit, Keyword.get(first, unit, held)} end)
  end

  defp as_written?(value, units, shifted) do
    candidate = %{value | form: {:value, as_written(plain(units), shifted)}}

    case Spans.members(candidate) do
      {:ok, members} -> Enum.map(members, &plain_member/1) == Enum.map(shifted, &plain_member/1)
      {:error, _} -> false
    end
  end

  # A mask names one of its values, so its values shifted are one of them too.
  defp one_of(value, %Tempo{form: {:all, members}}) do
    %{value | form: {:one, members}}
  end

  defp one_of(value, %Tempo{form: {:value, _}} = one) do
    %{value | form: {:one, [one]}}
  end

  # The shift left every plural unit as it was, and the rest the same in all.
  defp passed_by?(plural, members, shifted) do
    plural_kept? =
      members
      |> Enum.zip(shifted)
      |> Enum.all?(fn {%Tempo{form: {:value, m}}, %Tempo{form: {:value, s}}} ->
        Enum.all?(plural, &(Keyword.get(m, &1) == Keyword.get(s, &1)))
      end)

    rests =
      shifted
      |> Enum.map(fn %Tempo{form: {:value, s}} -> Keyword.drop(s, plural) end)
      |> Enum.uniq()

    plural_kept? and match?([_], rests)
  end

  defp kept({unit, value}, units, plural) do
    if unit in plural do
      {unit, Keyword.fetch!(units, unit)}
    else
      {unit, value}
    end
  end

  defp mask?(units) do
    Enum.any?(units, &(match?({_, {:mask, _}}, &1) or match?({_, :any}, &1)))
  end

  defp one_unit_differs(_value, [one]) do
    one
  end

  # The values as one value where they are every combination of the values
  # each unit takes, each varying unit written as its list; else a set.
  defp one_unit_differs(%Tempo{form: {:value, original}} = value, shifted) do
    keys =
      shifted
      |> Enum.map(fn %Tempo{form: {:value, s}} -> Keyword.keys(s) end)
      |> Enum.uniq()

    case keys do
      [keys] ->
        taken =
          Enum.map(keys, fn k ->
            {k,
             shifted
             |> Enum.map(&held(&1, k))
             |> Enum.uniq()
             |> Enum.sort()}
          end)

        as_one_or_set(value, original, shifted, taken)

      _several_shapes ->
        %{value | form: {:all, shifted}}
    end
  end

  defp as_one_or_set(value, original, shifted, taken) do
    product = Enum.reduce(taken, 1, fn {_, v}, n -> n * length(v) end)

    if product == length(shifted) and every_combination?(taken, shifted) do
      %Tempo{form: {:value, first}} = hd(shifted)
      %{value | form: {:value, Enum.map(first, &varied(&1, taken, original))}}
    else
      %{value | form: {:all, shifted}}
    end
  end

  defp varied({unit, value}, taken, original) do
    case Keyword.fetch!(taken, unit) do
      [_one] -> {unit, value}
      values -> {unit, shaped(values, Keyword.get(original, unit))}
    end
  end

  defp every_combination?(taken, shifted) do
    combinations =
      Enum.reduce(taken, [[]], fn {unit, values}, acc ->
        for units <- acc, v <- values, do: units ++ [{unit, v}]
      end)

    Enum.sort(combinations) ==
      shifted
      |> Enum.map(fn %Tempo{form: {:value, s}} -> s end)
      |> Enum.sort()
  end

  defp held(%Tempo{form: {:value, units}}, unit) do
    Keyword.get(units, unit)
  end

  # A list of values keeps the shape the unit was written in: a list stays a list of values, else runs are ranges.
  defp shaped(values, original) when is_list(original) do
    if Enum.any?(original, &is_struct(&1, Range)) do
      listed(values)
    else
      values
    end
  end

  defp shaped(values, _original) do
    listed(values)
  end

  # Consecutive whole numbers as a range, as the writer writes them.
  defp listed(values) do
    values
    |> Enum.chunk_while([], &run/2, &{:cont, Enum.reverse(&1), []})
    |> Enum.map(fn
      [one] -> one
      [first | _] = run when is_integer(first) -> first..List.last(run)
      run -> run
    end)
    |> List.flatten()
  end

  defp run(value, []) do
    {:cont, [value]}
  end

  defp run(value, [last | _] = acc)
       when is_integer(value) and is_integer(last) and value == last + 1 do
    {:cont, [value | acc]}
  end

  defp run(value, acc) do
    {:cont, Enum.reverse(acc), [value]}
  end

  defp shift_members(expression, members, by, mode) do
    with {:ok, shifted} <- each(members, &shift(&1, by, mode)),
         do: {:ok, %{expression | form: {:all, shifted}}}
  end

  defp shifted_entry({:except, member}, by, mode) do
    with {:ok, shifted} <- shift(member, by, mode), do: {:ok, {:except, shifted}}
  end

  defp shifted_entry(member, by, mode) do
    shift(member, by, mode)
  end

  # A rewrite of a set's members leaves its exclusions as they are written
  # (decision 106): June less the 15th truncated to the month is still that.
  defp rewritten_entry({:except, _member} = excluded, _fun) do
    {:ok, excluded}
  end

  defp rewritten_entry(member, fun) do
    fun.(member)
  end

  defp each(members, fun) do
    Enum.reduce_while(members, {:ok, []}, fn member, {:ok, acc} ->
      case fun.(member) do
        {:ok, shifted} -> {:cont, {:ok, acc ++ [shifted]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  # ── Spans ─────────────────────────────────────────────────────────────

  # Each written end moved; a duration end and an open end stay. With a month
  # or a year in the duration the span keeps its length, its end moved by it.
  defp shift_span(span, from, to, by, mode) do
    with {:ok, from_moved} <- shift_end(from, by, mode),
         {:ok, to_moved} <- shift_close(to, by, mode),
         {:ok, to_moved} <- kept_length(span, from, to, from_moved, to_moved, by) do
      {:ok, %{span | form: {:span, from_moved, to_moved}}}
    end
  end

  defp shift_end(%Tempo{} = value, by, mode) do
    shift(value, by, mode)
  end

  defp shift_end(other, _by, _mode) do
    {:ok, other}
  end

  defp shift_close(%Tempo{} = to, by, mode) do
    moved_through(to, &shift(&1, by, mode), :span)
  end

  defp shift_close(other, _by, _mode) do
    {:ok, other}
  end

  # An end written to a calendar unit is read through it (law 9), so an end
  # a shift writes to a finer unit is found from its close: the period after
  # it is shifted, and the end is the one that closes where that begins. The
  # 17th an hour on is 01:00 on the 18th, and August a day on is the 1st of
  # September.
  defp moved_through(%Tempo{form: {:value, units}} = to, operation, of) do
    resolution = Unit.resolution(units)

    with {:ok, moved} <- operation.(to) do
      if Unit.clock?(resolution) or not finer_value?(moved, resolution) do
        {:ok, moved}
      else
        closed(to, resolution, operation, of)
      end
    end
  end

  defp moved_through(%Tempo{} = to, operation, _of) do
    operation.(to)
  end

  defp finer_value?(%Tempo{form: {:value, units}}, resolution) do
    Unit.compare(Unit.resolution(units), resolution) == :gt
  end

  defp finer_value?(%Tempo{}, _resolution) do
    false
  end

  defp closed(to, resolution, operation, of) do
    with {:ok, next} <- period_after(to, resolution),
         {:ok, %Tempo{form: {:value, units}} = close} <- operation.(next) do
      ended(close, Unit.resolution(units), of)
    end
  end

  # The period a value's own ends at the start of. A quarter of a leap year
  # may hold four months, so it is found where the value ends, not by a count.
  defp period_after(%Tempo{form: {:value, units}} = value, resolution) do
    if Unit.anchored?(units) and Unit.concrete?(units) do
      with {:ok, {_start, stop}} <- Spans.extent(value),
           do: {:ok, Spans.value_at(stop, value, :start, value)}
    else
      shift(value, one(resolution))
    end
  end

  # A span's end on the clock is the moment it closes at, and one on a date
  # the last day, week or month before it. A recurrence's end holds what
  # starts by it, on the clock as on a date, so on the clock it is the last
  # hour, minute or second an occurrence may start in before the close.
  defp ended(close, unit, of) do
    case {Unit.clock?(unit), of} do
      {false, _of} -> last_before(close, unit)
      {true, :span} -> {:ok, close}
      {true, {:recurrence, starts_in}} -> last_start(close, unit, starts_in)
    end
  end

  defp last_start(close, unit, starts_in) do
    if Unit.compare(starts_in, unit) == :gt do
      with {:ok, close} <- at_resolution(close, starts_in),
           do: last_before(close, starts_in)
    else
      last_before(close, unit)
    end
  end

  defp last_before(close, unit) do
    shift(close, Duration.negate(one(unit)))
  end

  defp kept_length(span, %Tempo{} = from, %Tempo{} = to, from_moved, to_moved, by) do
    if Duration.exact?(by) or Unit.compare(finer_resolution(from, to), :week) == :lt do
      {:ok, to_moved}
    else
      frame = Spans.frame_of(span)

      with {:ok, {start, stop}} <- Spans.extent(span),
           {:ok, {moved_start, _}} <- Spans.extent(%{span | form: {:span, from_moved, to}}) do
        length = Walk.wall(stop, frame) - Walk.wall(start, frame)
        stop = utc_of_wall(Walk.wall(moved_start, frame) + length, frame)
        model = finer_written(to, to_moved)
        {:ok, rezoned(Spans.at_position(stop, model, :end, span.calendar, span.zone), to, stop)}
      end
    end
  end

  defp kept_length(_span, _from, _to, _from_moved, to_moved, _by) do
    {:ok, to_moved}
  end

  defp finer_written(%Tempo{form: {:value, units}} = to, to_moved) do
    if finer_value?(to_moved, Unit.resolution(units)) do
      to_moved
    else
      to
    end
  end

  # ── Shifting through free time ────────────────────────────────────────

  @doc """
  A value moved by an exact duration of free time: the busy set's spans cost
  nothing to cross, and an origin inside one first moves to its edge. A date
  moved by days or weeks steps from free day to free day; a time moves tick
  by tick through the free gaps.
  """
  @spec skipping(expression(), Duration.t(), expression()) ::
          {:ok, expression()} | {:error, Exception.t()}
  def skipping(expression, by, busy)

  def skipping(%Tempo{} = expression, %Duration{units: []}, %Tempo{}) do
    {:ok, expression}
  end

  # A busy set with no end is read only as far as the shift can reach.
  def skipping(
        %Tempo{form: {:value, units}} = value,
        %Duration{} = by,
        %Tempo{form: {:all, members}} = busy
      )
      when not is_list(members) do
    extended = extended(units, by, value.calendar)
    frame = Spans.frame_of(value)

    with {:ok, total} <- exact_ticks(by, value),
         :ok <- forward(total, busy),
         {:ok, {start, _}} <- extent(plain(units), frame, value),
         {:ok, spans} <- Spans.spans(busy) do
      busy_extents = reached(spans, start, total)
      landed = landed(start, total, busy_extents, extended, by, frame)
      {:ok, %{value | form: {:value, rewritten(landed, extended, frame)}}}
    end
  end

  def skipping(%Tempo{form: {:value, units}} = value, %Duration{} = by, %Tempo{} = busy) do
    extended = extended(units, by, value.calendar)

    with {:ok, total} <- exact_ticks(by, value),
         {:ok, frame, origin, positioned} <- Algebra.aligned(value, busy, []),
         {:ok, {start, _}} <- Algebra.single(origin, value, busy) do
      free_from = covered(positioned, frame)
      frame = Spans.frame_of(value)
      landed = landed(start, total, free_from, extended, by, frame)
      moved = %{value | form: {:value, rewritten(landed, extended, frame)}}
      {:ok, rezoned(moved, value, landed)}
    end
  end

  def skipping(%Tempo{} = expression, _by, _busy) do
    {:error, conversion(expression, :several)}
  end

  def skipping(%Duration{} = duration, _by, _busy) do
    {:error, conversion(duration, :bare_duration)}
  end

  defp forward(total, _busy) when total >= 0 do
    :ok
  end

  defp forward(_total, busy) do
    {:error, conversion(busy, :unbounded)}
  end

  # The busy spans a walk of free time can reach: each one met puts the landing further on.
  defp reached(spans, start, total) do
    spans
    |> Stream.map(&Spans.extent/1)
    |> Enum.reduce_while({[], 0}, fn
      {:ok, {s, e}}, {acc, busy} when is_integer(s) and is_integer(e) ->
        if s > start + total + busy do
          {:halt, {acc, busy}}
        else
          {:cont, {[{s, e} | acc], busy + max(e - max(s, start), 0)}}
        end

      _open_or_error, acc ->
        {:halt, acc}
    end)
    |> elem(0)
    |> Enum.sort()
  end

  defp exact_ticks(%Duration{} = by, value) do
    case Duration.to_microseconds(by) do
      {:ok, ticks} -> {:ok, ticks}
      {:error, _} -> {:error, conversion(value, {:inexact, inexact_unit(by)})}
    end
  end

  defp inexact_unit(%Duration{units: units}) do
    units
    |> Enum.find(fn {unit, _} -> unit in [:year, :month] end)
    |> elem(0)
  end

  defp covered(positioned, frame) do
    positioned
    |> Algebra.covered(1, frame)
    |> Enum.map(&{&1.start, &1.stop})
    |> Enum.sort()
  end

  # Days or weeks on a date step a day at a time; anything else is a walk in ticks.
  defp landed(start, total, busy, extended, %Duration{units: by}, frame) do
    by_days? = Enum.all?(by, fn {unit, _} -> unit in [:week, :day] end)

    if by_days? and Enum.empty?(Unit.clock_units(extended)) do
      stepped_days(start, div(total, @day), busy, frame)
    else
      walked(start, total, busy)
    end
  end

  defp walked(start, total, busy) when total >= 0 do
    cursor =
      Enum.find_value(busy, start, fn {s, e} ->
        if s <= start and start < e do
          e
        end
      end)

    busy
    |> Enum.filter(fn {s, _} -> s >= cursor end)
    |> Enum.reduce_while({cursor, total}, fn {s, e}, {c, remaining} ->
      if s - c >= remaining do
        {:halt, {c + remaining, 0}}
      else
        {:cont, {e, remaining - (s - c)}}
      end
    end)
    |> then(fn {c, remaining} -> c + remaining end)
  end

  defp walked(start, total, busy) do
    cursor =
      Enum.find_value(busy, start, fn {s, e} ->
        if s < start and start < e do
          s
        end
      end)

    busy
    |> Enum.filter(fn {_, e} -> e <= cursor end)
    |> Enum.reverse()
    |> Enum.reduce_while({cursor, -total}, fn {s, e}, {c, remaining} ->
      if c - e >= remaining do
        {:halt, {c - remaining, 0}}
      else
        {:cont, {s, remaining - (c - e)}}
      end
    end)
    |> then(fn {c, remaining} -> c - remaining end)
  end

  # From a day to the nth free day on, a calendar day at a time, on the frame's wall clock.
  defp stepped_days(start, days, busy, frame) do
    wall_busy = Enum.map(busy, fn {s, e} -> {Walk.wall(s, frame), Walk.wall(e, frame)} end)

    direction =
      if days < 0 do
        -1
      else
        1
      end

    day =
      start
      |> Walk.wall(frame)
      |> Integer.floor_div(@day)
      |> origin_day(direction, wall_busy)

    landed_day =
      Enum.reduce(1..abs(days)//1, day, fn _, d ->
        next_free_day(d + direction, direction, wall_busy)
      end)

    utc_of_wall(landed_day * @day + Integer.mod(Walk.wall(start, frame), @day), frame)
  end

  # An origin on a busy day first moves to the edge of its busy stretch, as
  # a time does: forward, to the first free day after it; back, to the day
  # after the last free day before it, so a day back is that free day.
  defp origin_day(day, 1, busy) do
    next_free_day(day, 1, busy)
  end

  defp origin_day(day, -1, busy) do
    case next_free_day(day, -1, busy) do
      ^day -> day
      free -> free + 1
    end
  end

  defp next_free_day(day, direction, busy) do
    if Enum.any?(busy, fn {s, e} -> s < (day + 1) * @day and day * @day < e end) do
      next_free_day(day + direction, direction, busy)
    else
      day
    end
  end

  defp utc_of_wall(wall, %{zone: nil, shift: nil}) do
    wall
  end

  defp utc_of_wall(wall, %{zone: zone, shift: shift}) do
    Zone.utc_of_wall(zone, shift, wall)
  end

  # ── Truncating, rounding, extending ───────────────────────────────────

  @doc """
  An expression written to a coarser unit: its units through that one, or
  the period of it the value starts in. Given `{unit, increment}`, the
  period is a multiple of the unit counted from the start of the next
  coarser one: every fifteen minutes from the hour, every three months from
  January, every five years from year 0.
  """
  @spec trunc(expression(), Unit.t() | {Unit.t(), pos_integer()}) ::
          {:ok, expression()} | {:error, Exception.t()}
  def trunc(%Tempo{} = value, {unit, 1}) do
    trunc(value, unit)
  end

  def trunc(%Tempo{form: {:value, _units}} = value, {unit, increment}) do
    with {:ok, floor} <- trunc(value, unit) do
      to_multiple(floor, unit, increment, value)
    end
  end

  def trunc(%Tempo{form: {:value, units}} = value, unit) do
    cond do
      Keyword.has_key?(units, unit) ->
        {:ok,
         %{value | form: {:value, through(units, unit)}}
         |> requalified()}

      Unit.compare(unit, Unit.grain(Unit.resolution(units))) != :lt ->
        {:ok, value}

      # A season or a traditional month is named only by a value written in one.
      unit in [:season, :traditional_month] ->
        {:error, conversion(value, {:not_written_in, unit})}

      not Unit.concrete?(units) ->
        {:error, conversion(value, :several)}

      not Unit.anchored?(units) ->
        {:error, conversion(value, :needs_a_year)}

      true ->
        frame = Spans.frame_of(value)

        with {:ok, {start, _}} <- extent(plain(units), frame, value) do
          {:ok,
           %{value | form: {:value, period_units(start, unit, frame)}}
           |> requalified()}
        end
    end
  end

  def trunc(%Tempo{} = expression, unit) do
    each_part(expression, &trunc(&1, unit))
  end

  def trunc(%Duration{} = duration, _unit) do
    {:error, conversion(duration, :bare_duration)}
  end

  defp to_multiple(%Tempo{form: {:value, units}} = floor, unit, increment, original) do
    case List.last(units) do
      {^unit, count} when is_integer(count) ->
        floored = List.replace_at(units, -1, {unit, multiple(unit, count, increment)})
        on_the_clock(%{floor | form: {:value, floored}})

      _other ->
        {:error, conversion(original, {:no_increment_of, unit})}
    end
  end

  defp multiple(:month, month, increment) do
    month - rem(month - 1, increment)
  end

  defp multiple(:year, year, increment) do
    year - Integer.mod(year, increment)
  end

  defp multiple(_unit, count, increment) do
    count - rem(count, increment)
  end

  # A reading moved on a named zone's clock is read there afresh, at its
  # first showing, and after a change of the clock that skips it, as a shift
  # lands (decision 97).
  defp on_the_clock(%Tempo{zone: %Zone{name: name}} = value) when is_binary(name) do
    Disambiguation.resolved(%{value | shift: nil}, :compatible)
  end

  defp on_the_clock(value) do
    {:ok, value}
  end

  defp through(units, unit) do
    {before, [at | _]} = Enum.split_while(units, fn {u, _} -> u != unit end)
    before ++ [at]
  end

  # The qualifications of the units a value still has.
  defp requalified(%Tempo{qualifications: nil} = value) do
    value
  end

  defp requalified(%Tempo{form: {:value, units}, qualifications: q} = value) do
    kept = Map.take(q, Keyword.keys(units))

    %{
      value
      | qualifications:
          if kept == %{} do
            nil
          else
            kept
          end
    }
  end

  # The period of a unit a position is in, written on that unit's axis.
  @doc false
  @spec period_units(Scale.position(), Unit.t(), Spans.frame()) :: Unit.units()
  def period_units(position, unit, frame) do
    wall = Walk.wall(position, frame)
    day = Integer.floor_div(wall, @day)

    cond do
      unit in [:week, :day_of_week] -> date_units(day, [week: 1] ++ weekday(unit), frame.calendar)
      unit == :day_of_year -> date_units(day, [day_of_year: 1], frame.calendar)
      Unit.clock?(unit) -> Walk.at_tick(wall, unit, frame.calendar)
      true -> Walk.at_day(day, day_unit(unit), frame.calendar)
    end
  end

  defp weekday(:day_of_week) do
    [day_of_week: 1]
  end

  defp weekday(_week) do
    []
  end

  @doc """
  A value rounded to a period of a unit, or of `{unit, increment}` as
  `trunc/2` counts one: the period it starts in or the next. `:nearest`
  takes the next when its start is at or past the midpoint, measured in
  elapsed time; `:later` takes the next unless it starts where its period
  does; `:earlier` takes the period it starts in.
  """
  @spec round(expression(), Unit.t() | {Unit.t(), pos_integer()}, :nearest | :later | :earlier) ::
          {:ok, expression()} | {:error, Exception.t()}
  def round(expression, period, rounding \\ :nearest)

  def round(%Tempo{} = value, {unit, 1}, rounding) do
    round(value, unit, rounding)
  end

  def round(%Tempo{form: {:value, units}} = value, period, rounding) do
    unit = unit_of(period)

    cond do
      not Unit.concrete?(units) ->
        {:error, conversion(value, :several)}

      Unit.compare(unit, Unit.grain(Unit.resolution(units))) == :gt ->
        {:error, conversion(value, {:finer_than_written, unit})}

      true ->
        rounded(value, units, period, rounding)
    end
  end

  def round(%Tempo{} = expression, period, rounding) do
    each_part(expression, &round(&1, period, rounding))
  end

  def round(%Duration{} = duration, _period, _rounding) do
    {:error, conversion(duration, :bare_duration)}
  end

  defp unit_of({unit, _increment}) do
    unit
  end

  defp unit_of(unit) do
    unit
  end

  defp rounded(value, units, period, rounding) do
    frame = Spans.frame_of(value)

    with {:ok, floor} <- trunc(value, period),
         {:ok, {start, _}} <- extent(plain(units), frame, value) do
      rounded_from(floor, start, period, rounding)
    end
  end

  defp rounded_from(floor, _start, _period, :earlier) do
    {:ok, floor}
  end

  defp rounded_from(%Tempo{form: {:value, floor_units}} = floor, start, period, rounding) do
    with {:ok, {first, last}} <- extent(plain(floor_units), Spans.frame_of(floor), floor),
         {:ok, next} <- next_period(floor, period),
         {:ok, boundary} <- boundary(next, period, last) do
      {:ok, chosen(floor, next, {start, first, boundary}, rounding)}
    end
  end

  defp chosen(floor, next, {start, first, boundary}, :nearest) do
    if 2 * start >= first + boundary do
      next
    else
      floor
    end
  end

  defp chosen(floor, next, {start, first, _boundary}, :later) do
    if start == first do
      floor
    else
      next
    end
  end

  # The period after: one unit on, or the next multiple of an increment on
  # the clock of a named zone, read there as `trunc/2` reads one.
  defp next_period(%Tempo{zone: %Zone{name: name}} = floor, {unit, increment})
       when is_binary(name) do
    floating = %{floor | zone: nil, shift: nil}

    with {:ok, moved} <- shift(floating, %Duration{units: [{unit, increment}]}) do
      on_the_clock(%{moved | zone: floor.zone})
    end
  end

  defp next_period(floor, {unit, increment}) do
    shift(floor, %Duration{units: [{unit, increment}]})
  end

  defp next_period(floor, unit) do
    shift(floor, one(unit))
  end

  # Where the period after begins: the end of a unit's period, or the start
  # of the next multiple of an increment.
  defp boundary(%Tempo{form: {:value, next_units}} = next, {_unit, _increment}, _last) do
    with {:ok, {boundary, _}} <- extent(plain(next_units), Spans.frame_of(next), next) do
      {:ok, boundary}
    end
  end

  defp boundary(_next, _unit, last) do
    {:ok, last}
  end

  # One unit, as a duration.
  @doc false
  @spec one(Unit.t()) :: Duration.t()
  def one(:quarter) do
    %Duration{units: [month: 3]}
  end

  def one(:decade) do
    %Duration{units: [year: 10]}
  end

  def one(:century) do
    %Duration{units: [year: 100]}
  end

  def one(:microsecond) do
    %Duration{units: [microsecond: {1, 6}]}
  end

  def one(unit) do
    %Duration{units: [{Unit.grain(unit), 1}]}
  end

  @doc "A value with the next finer unit written as the values it takes, down to a unit when one is given."
  @spec extend(expression(), Unit.t() | nil) :: {:ok, expression()} | {:error, Exception.t()}
  def extend(%Tempo{form: {:value, units}} = value, unit) do
    if not is_nil(unit) and Unit.compare(unit, Unit.grain(Unit.resolution(units))) != :gt do
      {:ok, value}
    else
      with {:ok, extended} <- extend_once(value, units), do: extend_on(extended, unit)
    end
  end

  def extend(%Tempo{} = expression, unit) do
    each_part(expression, &extend(&1, unit))
  end

  def extend(%Duration{} = duration, _unit) do
    {:error, conversion(duration, :bare_duration)}
  end

  defp extend_on(extended, nil) do
    {:ok, extended}
  end

  defp extend_on(extended, unit) do
    extend(extended, unit)
  end

  defp extend_once(value, units) do
    case List.last(units) do
      {:group, {nth, [{unit, size}]}} ->
        group_values(value, Enum.drop(units, -1), nth, unit, size)

      {:second, _} ->
        {:error, conversion(value, :no_finer_unit)}

      {:microsecond, _} ->
        {:error, conversion(value, :no_finer_unit)}

      {last, _} when last in [:century, :decade] ->
        child_values(value, [], :year)

      {last, _} ->
        child_values(value, units, child_of(last))
    end
  end

  defp child_of(:week) do
    :day_of_week
  end

  defp child_of(unit) do
    Unit.child(Unit.grain(unit))
  end

  defp child_values(value, _units, nil) do
    {:error, conversion(value, :no_finer_unit)}
  end

  defp child_values(%Tempo{form: {:value, original}} = value, [], :year) do
    with {:ok, children} <- children(plain(original), :year, Spans.frame_of(value), value),
         do: {:ok, %{value | form: {:value, [year: listed(Enum.map(children, &elem(&1, 0)))]}}}
  end

  defp child_values(%Tempo{} = value, units, child) do
    if Unit.concrete?(units) and Unit.anchored?(units) do
      frame = Spans.frame_of(value)

      case Expand.children(plain(units), child, frame) do
        {:ok, children} ->
          {:ok,
           %{value | form: {:value, units ++ [{child, listed(Enum.map(children, &elem(&1, 0)))}]}}}

        {:error, reason} ->
          {:error, conversion(value, reason)}
      end
    else
      {:ok, %{value | form: {:value, units ++ [{child, every(child)}]}}}
    end
  end

  # Every value of a unit under values that may differ in how many they hold.
  defp every(:hour) do
    [0..23]
  end

  defp every(unit) when unit in [:minute, :second] do
    [0..59]
  end

  defp every(:day_of_week) do
    [1..7]
  end

  defp every(_calendar) do
    [1..-1//1]
  end

  # Several groups are several values: each is extended, and they are a set.
  defp group_values(%Tempo{} = value, _prefix, nth, _unit, _size) when not is_integer(nth) do
    with {:ok, members} <- Spans.members(value),
         {:ok, extended} <- each(Enum.take(members, Limit.values()), &extend(&1, nil)),
         do: {:ok, %{value | form: {:all, extended}}}
  end

  defp group_values(%Tempo{} = value, prefix, nth, unit, size) do
    if Unit.concrete?(prefix) and Unit.anchored?(prefix) do
      with {:ok, children} <- children(plain(prefix), unit, Spans.frame_of(value), value) do
        groups =
          children
          |> Enum.map(&elem(&1, 0))
          |> Enum.chunk_every(size)

        grouped(value, prefix, unit, Enum.at(groups, group_index(nth, length(groups))))
      end
    else
      {:error, conversion(value, :several)}
    end
  end

  defp group_index(nth, _count) when nth > 0 do
    nth - 1
  end

  defp group_index(nth, count) do
    count + nth
  end

  defp grouped(value, _prefix, _unit, nil) do
    {:error, conversion(value, :no_such_value)}
  end

  defp grouped(value, prefix, unit, values) do
    {:ok, %{value | form: {:value, prefix ++ [{unit, listed(values)}]}}}
  end

  defp children(prefix, unit, frame, value) do
    case Expand.children(prefix, unit, frame) do
      {:ok, children} -> {:ok, children}
      {:error, reason} -> {:error, conversion(value, reason)}
    end
  end

  @doc "A value written at a unit: truncated to a coarser one, extended with first values to a finer one."
  @spec at_resolution(expression(), Unit.t()) :: {:ok, expression()} | {:error, Exception.t()}
  def at_resolution(%Tempo{form: {:value, units}} = value, unit) do
    cond do
      Unit.compare(unit, Unit.grain(Unit.resolution(units))) != :gt ->
        trunc(value, unit)

      # A year begins in no season, and in no traditional month all calendars share.
      unit in [:season, :traditional_month] ->
        {:error, conversion(value, {:not_written_in, unit})}

      true ->
        extended_on_axis(value, units, unit)
    end
  end

  def at_resolution(%Tempo{form: {:span, from, to}} = span, unit) do
    with {:ok, from} <- end_part(from, &at_resolution(&1, unit)),
         {:ok, to} <- end_part(to, &end_at_resolution(&1, unit, :span)) do
      {:ok, %{span | form: {:span, from, to}}}
    end
  end

  def at_resolution(%Tempo{form: {:every, first, bound, rule}} = recurrence, unit) do
    with {:ok, first} <- at_resolution(first, unit),
         {:ok, bound} <-
           end_part(bound, &end_at_resolution(&1, unit, {:recurrence, starts_in(first, rule)})) do
      {:ok, %{recurrence | form: {:every, first, bound, rule}}}
    end
  end

  def at_resolution(%Tempo{} = expression, unit) do
    each_part(expression, &at_resolution(&1, unit))
  end

  def at_resolution(%Duration{} = duration, _unit) do
    {:error, conversion(duration, :bare_duration)}
  end

  # A span's end at a finer unit is the last of that unit in it, and on the
  # clock the moment it closes at; a recurrence's is the last on both.
  defp end_at_resolution(%Tempo{form: {:value, units}} = to, unit, of) do
    if Unit.clock?(Unit.resolution(units)) or Unit.clock?(unit) do
      moved_through(to, &at_resolution(&1, unit), of)
    else
      with {:ok, moved} <- at_resolution(to, unit),
           do: last_at_resolution(to, moved, unit, Unit.resolution(units))
    end
  end

  defp end_at_resolution(%Tempo{} = to, unit, _of) do
    at_resolution(to, unit)
  end

  # June to August in weeks ends in the week the 31st of August is in.
  defp last_at_resolution(to, moved, unit, resolution) do
    if finer_value?(moved, resolution) do
      with {:ok, last_day} <- moved_through(to, &at_resolution(&1, :day), :span),
           do: at_resolution(last_day, unit)
    else
      {:ok, moved}
    end
  end

  # Units extended on their own axis with first values; a unit on another
  # axis (a week of a month, a day of a quarter) is the period of it the
  # value starts in, as `trunc/2` names one.
  defp extended_on_axis(value, units, unit) do
    extended = extended_to(units, unit, value.calendar)

    if on_axis?(units, extended) do
      {:ok, %{value | form: {:value, extended}}}
    else
      starting_period(value, units, unit)
    end
  end

  defp on_axis?(units, extended) do
    from = max(length(units) - 1, 0)

    extended
    |> Enum.drop(from)
    |> Enum.map(&elem(&1, 0))
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.all?(fn [previous, next] -> next_on_axis?(previous, next) end)
  end

  defp next_on_axis?(previous, next) when previous in [:century, :decade, :year] do
    next in [:decade, :year, :month, :week, :day_of_year, :quarter]
  end

  defp next_on_axis?(:week, next) do
    next == :day_of_week
  end

  defp next_on_axis?(previous, :hour) do
    previous in [:day, :day_of_week, :day_of_year]
  end

  defp next_on_axis?(previous, next) do
    Unit.child(previous) == next
  end

  defp starting_period(value, units, unit) do
    cond do
      not Unit.concrete?(units) ->
        {:error, conversion(value, :several)}

      not Unit.anchored?(units) ->
        {:error, conversion(value, :needs_a_year)}

      true ->
        frame = Spans.frame_of(value)

        with {:ok, {start, _}} <- extent(plain(units), frame, value) do
          {:ok,
           %{value | form: {:value, period_units(start, unit, frame)}}
           |> requalified()}
        end
    end
  end

  @doc "A value split into its date and its time of day, either nil when the value has none."
  @spec split(expression()) :: {Tempo.t() | nil, Tempo.t() | nil} | {:error, Exception.t()}
  def split(%Tempo{form: {:value, units}} = value) do
    {part(value, Unit.date_units(units)), part(value, Unit.clock_units(units))}
  end

  def split(%Tempo{} = expression) do
    {:error, conversion(expression, :several)}
  end

  def split(%Duration{} = duration) do
    {:error, conversion(duration, :bare_duration)}
  end

  defp part(_value, []) do
    nil
  end

  defp part(value, units) do
    requalified(%{value | form: {:value, units}})
  end

  # An operation on each written end of a span, each member of a set, and a
  # recurrence's first span and end.
  defp each_part(%Tempo{form: {:span, from, to}} = span, fun) do
    with {:ok, from} <- end_part(from, fun),
         {:ok, to} <- end_part(to, fun) do
      {:ok, %{span | form: {:span, from, to}}}
    end
  end

  defp each_part(%Tempo{form: {:every, first, bound, rule}} = recurrence, fun) do
    with {:ok, first} <- each_part(first, fun),
         {:ok, bound} <- end_part(bound, fun) do
      {:ok, %{recurrence | form: {:every, first, bound, rule}}}
    end
  end

  defp each_part(%Tempo{form: {kind, members}} = set, fun) when kind in [:all, :one] do
    with :ok <- Spans.whole(set),
         {:ok, members} <- each(members, &rewritten_entry(&1, fun)),
         do: {:ok, %{set | form: {kind, members}}}
  end

  defp each_part(%Tempo{} = expression, _fun) do
    {:error, conversion(expression, :conditions)}
  end

  defp end_part(%Tempo{} = value, fun) do
    fun.(value)
  end

  defp end_part(other, _fun) do
    {:ok, other}
  end

  defp finer_resolution(%Tempo{form: {:value, a}}, %Tempo{form: {:value, b}}) do
    [a, b]
    |> Enum.map(&Unit.grain(Unit.resolution(&1)))
    |> Enum.max_by(fn unit -> Unit.rank(unit) end)
  end

  # A value in a named zone written with a time shift takes the zone's shift
  # where it lands. One written with none that lands on the second showing of
  # a reading the clock shows twice takes the shift of that showing, as a
  # reading with no shift is read at its first.
  defp rezoned(%Tempo{zone: %Zone{} = zone} = moved, %Tempo{shift: shift}, position)
       when not is_nil(shift) do
    offset = Zone.offset_at_utc(zone, position)
    hours = div(offset, 3_600_000_000)
    minutes = div(rem(offset, 3_600_000_000), 60_000_000)
    %{moved | shift: [hour: hours, minute: minutes]}
  end

  defp rezoned(%Tempo{zone: %Zone{} = zone, form: {:value, units}} = moved, _original, position) do
    if clock_resolution?(units) do
      Zone.at_showing(moved, zone, position)
    else
      moved
    end
  end

  defp rezoned(moved, _original, _position) do
    moved
  end

  defp clock_resolution?(units) do
    {unit, _value} = List.last(units)
    Unit.clock?(unit)
  end

  defp conversion(expression, reason) do
    ConversionError.exception(value: expression, reason: reason)
  end
end
