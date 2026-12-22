defmodule Tempo.Parts do
  @moduledoc false
  # Reading a part of an expression: the number a unit holds, or the one the
  # calendar gives a concrete value when it is written on another axis (the
  # day of the month of a week date, the week of a date), and nil where the
  # expression names several or none.

  alias Tempo.{Calendar, ConversionError, Duration, Expand, Scale, Shift, Spans, Unit, Walk}

  @day 86_400_000_000

  # The units of a date that a quarter or a group numbers from its start.
  @counted [:month, :week, :day]

  # The days a week may be counted from, in ISO 8601's order, Monday first.
  @named_days [:monday, :tuesday, :wednesday, :thursday, :friday, :saturday, :sunday]

  @doc "The number a unit holds in an expression, nil when it holds none or several."
  @spec part(Tempo.t(), Unit.t()) :: integer() | nil
  # A day of the week is counted from the day the expression's weeks begin
  # on (decision 80): a value with a year is asked its day, and one that
  # holds the unit has it as written.
  def part(%Tempo{form: {:value, units}} = value, :day_of_week) do
    if Unit.anchored?(units) and Unit.concrete?(units) do
      weekday_on(value, units)
    else
      held(value, units, :day_of_week)
    end
  end

  def part(%Tempo{form: {:value, units}} = value, unit) do
    held(value, units, unit)
  end

  def part(%Tempo{form: {:span, from, to}}, unit) do
    [from, to]
    |> Enum.filter(&match?(%Tempo{}, &1))
    |> agreed(unit)
  end

  def part(%Tempo{form: {:every, first, _, _}}, unit) do
    part(first, unit)
  end

  # A set read from a stream has no part its members are known to share.
  def part(%Tempo{form: {kind, members}}, _unit)
      when kind in [:all, :one] and not is_list(members) do
    nil
  end

  def part(%Tempo{form: {kind, members}}, unit) when kind in [:all, :one] do
    agreed(members, unit)
  end

  def part(_expression, _unit) do
    nil
  end

  defp weekday_on(value, units) do
    frame = Spans.frame_of(value)

    case Expand.extent(plain(units), frame) do
      {:ok, {start, stop}} when is_integer(start) and is_integer(stop) and stop - start <= @day ->
        {year, month, day} =
          Calendar.date(frame.calendar, Integer.floor_div(Walk.wall(start, frame), @day))

        Calendar.day_of_week(frame.calendar, year, month, day)

      _several_days_or_none ->
        nil
    end
  end

  # A month, a week or a day counted in a quarter or a group, and an hour, a
  # minute or a second in a group of the clock's, is numbered from the start
  # of it (`2026Y34M1M` is April): its number is the calendar's or the
  # clock's, read from the units down to it alone, so a week that runs into
  # the next month leaves its month one.
  defp held(value, units, unit) do
    case counted(units, unit, []) do
      {:ok, prefix} -> computed(value, prefix, unit)
      :written -> written(value, units, unit)
    end
  end

  defp counted([container, {unit, _held} = part | _finer], unit, before) do
    if counts?(container, unit) do
      {:ok, Enum.reverse([part, container | before])}
    else
      :written
    end
  end

  defp counted([part | rest], unit, before) do
    counted(rest, unit, [part | before])
  end

  defp counted([], _unit, _before) do
    :written
  end

  defp counts?({:quarter, _nth}, unit) do
    unit in @counted
  end

  defp counts?({:group, {_nth, [{grouped, _size} | _]}}, unit) do
    unit in @counted or (Unit.clock?(grouped) and Unit.clock?(unit))
  end

  defp counts?(_container, _unit) do
    false
  end

  defp written(value, units, unit) do
    case Keyword.get(units, unit) do
      n when is_integer(n) and n >= 0 -> n
      {n, _annotation} when is_integer(n) -> n
      n when is_integer(n) or is_nil(n) -> computed(value, units, unit)
      _several -> nil
    end
  end

  defp agreed([], _unit) do
    nil
  end

  defp agreed(expressions, unit) do
    parts =
      expressions
      |> Enum.map(&part(&1, unit))
      |> Enum.uniq()

    case parts do
      [one] -> one
      _several -> nil
    end
  end

  # A date unit the value is not written in, read through the calendar when
  # the value lies within one period of it: the week of a day, the day of a week date.
  defp computed(value, units, unit) do
    cond do
      not Unit.concrete?(units) -> nil
      Unit.clock?(unit) -> computed_clock(value, units, unit)
      Unit.anchored?(units) and date_unit?(unit) -> computed_date(value, units, unit)
      true -> nil
    end
  end

  defp computed_date(value, units, unit) do
    frame = Spans.frame_of(value)

    case Expand.extent(plain(units), frame) do
      {:ok, {start, stop}} when is_integer(start) and is_integer(stop) ->
        period = Shift.period_units(start, unit, frame)

        if within_period?(Expand.extent(period, frame), stop) do
          Keyword.get(period, unit)
        end

      _ ->
        nil
    end
  end

  defp within_period?({:ok, {_, period_stop}}, stop) do
    stop <= period_stop
  end

  defp within_period?(_error, _stop) do
    false
  end

  # A clock unit counted from the end (`T-1H`) is read at the value's position on its clock.
  defp computed_clock(value, units, unit) do
    frame = Spans.frame_of(value)

    case Keyword.has_key?(units, unit) and Expand.extent(plain(units), frame) do
      {:ok, {start, _stop}} when is_integer(start) ->
        wall = Integer.mod(Walk.wall(start, frame), @day)
        Keyword.get(Scale.clock_at(wall, unit), unit)

      _ ->
        nil
    end
  end

  defp date_unit?(unit) do
    unit in [:year, :month, :day, :week, :day_of_week, :day_of_year, :quarter]
  end

  defp plain(units) do
    Enum.map(units, fn
      {:group, held} -> {:group, held}
      {unit, {n, :leap}} when is_integer(n) -> {unit, {n, :leap}}
      {unit, {n, _annotation}} when is_integer(n) -> {unit, n}
      other -> other
    end)
  end

  @doc """
  A day of the week as the calendar numbers it, renumbered from a starting
  day: `:default` keeps the calendar's numbering, from the day its weeks
  begin on, and a day named counts from that day.
  """
  @spec weekday(integer() | nil, atom(), module()) :: integer() | nil
  def weekday(nil, _starting_on, _calendar) do
    nil
  end

  def weekday(day, :default, _calendar) do
    day
  end

  def weekday(day, starting_on, calendar) do
    iso_weekday = Calendar.iso_weekday_from_day_of_week(calendar, day)
    index = Enum.find_index(@named_days, &(&1 == starting_on))
    Integer.mod(iso_weekday - 1 - index, length(@named_days)) + 1
  end

  @doc "The unit an expression is written to: its finest end or member."
  @spec resolution(Tempo.t() | Tempo.Duration.t()) :: Unit.t() | nil
  def resolution(%Tempo{form: {:value, units}}) do
    Unit.resolution(units)
  end

  def resolution(%Tempo{form: {:span, from, to}}) do
    [from, to]
    |> Enum.filter(&match?(%Tempo{}, &1))
    |> Enum.map(&resolution/1)
    |> finest()
  end

  def resolution(%Tempo{form: {:every, first, _, _}}) do
    resolution(first)
  end

  def resolution(%Tempo{form: {:when, member, _conditions}}) do
    resolution(member)
  end

  def resolution(%Tempo{form: {_kind, members}}) when not is_list(members) do
    nil
  end

  # A set is written to its members' finest unit; what it leaves out is not
  # among them.
  def resolution(%Tempo{form: {_kind, members}}) do
    members
    |> Enum.reject(&match?({:except, _}, &1))
    |> Enum.map(&resolution/1)
    |> finest()
  end

  def resolution(%Tempo.Duration{units: units}) do
    units
    |> List.last()
    |> elem(0)
  end

  # An interval open at both ends is written to no unit.
  defp finest(units) do
    Enum.max_by(units, &index/1, fn -> nil end)
  end

  defp index(unit) do
    Unit.rank(Unit.grain(unit)) || 0
  end

  @doc "Whether an expression has a year, so a place on the time line."
  @spec anchored?(Tempo.t()) :: boolean()
  def anchored?(%Tempo{} = expression) do
    not match?({:cycle, _}, Spans.frame(expression))
  end

  @doc "Whether an expression carries a zone or a time shift, its own or its ends' or members'."
  @spec zoned?(Tempo.t()) :: boolean()
  def zoned?(%Tempo{} = expression) do
    {zone, shift} = clock(expression)
    not is_nil(zone) or not is_nil(shift)
  end

  @doc """
  The zone and the time shift an expression is read on: its own, written
  after it, or else those of its ends, its first value or its members.
  A set's members lie on one line (law 4), so the first that carries one
  carries the set's.
  """
  @spec clock(Tempo.t()) :: {Tempo.zone() | nil, Tempo.shift() | nil}
  def clock(%Tempo{zone: nil, shift: nil} = expression) do
    inner_clock(expression)
  end

  def clock(%Tempo{zone: zone, shift: shift}) do
    {zone, shift}
  end

  defp inner_clock(%Tempo{form: {:span, from, to}}) do
    first_clock([from, to])
  end

  defp inner_clock(%Tempo{form: {:every, first, _bound, _rule}}) do
    clock(first)
  end

  defp inner_clock(%Tempo{form: {:when, member, _conditions}}) do
    clock(member)
  end

  defp inner_clock(%Tempo{form: {kind, members}})
       when kind in [:all, :one] and is_list(members) do
    members
    |> Enum.map(&member_value/1)
    |> first_clock()
  end

  defp inner_clock(%Tempo{form: {:all, members}}) do
    members
    |> Enum.take(1)
    |> first_clock()
  end

  defp inner_clock(%Tempo{}) do
    {nil, nil}
  end

  defp first_clock(parts) do
    Enum.find_value(parts, {nil, nil}, &carried_clock/1)
  end

  # The clock a part carries, or nil for one with none: an open end or a
  # duration, or a value read on no clock.
  defp carried_clock(%Tempo{} = part) do
    clock = clock(part)

    if clock == {nil, nil} do
      nil
    else
      clock
    end
  end

  defp carried_clock(_open_or_duration) do
    nil
  end

  defp member_value({:except, member}) do
    member
  end

  defp member_value(member) do
    member
  end

  @doc """
  Whether every end an expression has is written: no open end, no sequence
  without one. A recurrence over a domain of years ends with them, and a
  conditional member is as bounded as what it holds.
  """
  @spec bounded?(Tempo.t() | Duration.t()) :: boolean()
  def bounded?(%Tempo{form: {:span, from, to}}) do
    from != :open and to != :open
  end

  def bounded?(%Tempo{form: {:every, first, :infinity, _rule}}) do
    bounded_domain?(first)
  end

  def bounded?(%Tempo{form: {:every, _first, _bound, _rule}}) do
    true
  end

  # What a set leaves out has no bearing on whether its members end.
  def bounded?(%Tempo{form: {kind, members}}) when kind in [:all, :one] and is_list(members) do
    Enum.all?(members, &(match?({:except, _}, &1) or bounded?(&1)))
  end

  # A set whose members are a stream has no end that is written.
  def bounded?(%Tempo{form: {kind, _stream}}) when kind in [:all, :one] do
    false
  end

  def bounded?(%Tempo{form: {:when, member, _conditions}}) do
    bounded?(member)
  end

  def bounded?(%Tempo{}) do
    true
  end

  # A duration, as a member of a set of them, has no end to leave open.
  def bounded?(%Duration{}) do
    true
  end

  @doc """
  Whether the start of a recurrence is a domain whose years all end
  (`R/{2020Y..2024Y}/…`): one with a range that runs on (`{1973Y/..}`), or no
  domain at all, does not bound it.
  """
  @spec bounded_domain?(Tempo.t() | :open) :: boolean()
  def bounded_domain?(%Tempo{form: {:span, %Tempo{form: form} = domain, _cadence}})
      when elem(form, 0) in [:all, :when] do
    not open_domain?(domain)
  end

  def bounded_domain?(_first) do
    false
  end

  defp open_domain?(%Tempo{form: {:all, members}}) do
    Enum.any?(members, &open_range?/1)
  end

  defp open_domain?(%Tempo{form: {:when, member, _conditions}}) do
    open_domain?(member)
  end

  defp open_domain?(_domain) do
    false
  end

  defp open_range?(%Tempo{form: {:span, from, to}}) do
    :open in [from, to]
  end

  defp open_range?(_member) do
    false
  end

  @doc "Whether an expression covers no time: a set with no members, a span of no length."
  @spec empty?(Tempo.t()) :: boolean()
  def empty?(%Tempo{form: {:all, []}}) do
    true
  end

  def empty?(%Tempo{form: {:span, _, _}} = span) do
    case Spans.extent(span) do
      {:ok, {start, stop}} when is_integer(start) and is_integer(stop) -> start == stop
      _ -> false
    end
  end

  def empty?(%Tempo{}) do
    false
  end

  @doc "The number of days in the month a value is in, through its calendar."
  @spec days_in_month(Tempo.t()) :: {:ok, pos_integer()} | {:error, Exception.t()}
  def days_in_month(%Tempo{calendar: calendar} = value) do
    case {part(value, :year), part(value, :month)} do
      {year, month} when is_integer(year) and is_integer(month) ->
        {:ok, Calendar.days_in_month(calendar, year, month)}

      _ ->
        {:error, ConversionError.exception(value: value, reason: :needs_a_month)}
    end
  end

  @doc "Whether the year a value is in is a leap year of its calendar."
  @spec leap_year?(Tempo.t()) :: boolean() | {:error, Exception.t()}
  def leap_year?(%Tempo{calendar: calendar} = value) do
    case part(value, :year) do
      year when is_integer(year) -> Calendar.leap_year?(calendar, year)
      nil -> {:error, ConversionError.exception(value: value, reason: :needs_a_year)}
    end
  end
end
