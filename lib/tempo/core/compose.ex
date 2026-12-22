defmodule Tempo.Compose do
  @moduledoc false

  # One value made of two: the engine of `Tempo.at/2` (decision 160). The
  # coarser value is the one the other is placed on, whichever is given
  # first, so that either order gives one answer, and every unit either
  # names is in it. A unit both name is written once where they agree on it,
  # and is an error where they do not.

  alias Tempo.ConversionError
  alias Tempo.Expand
  alias Tempo.FrameError
  alias Tempo.Select
  alias Tempo.Unit
  alias Tempo.Validate

  @doc "Two values, at most one of them with a year, as one."
  @spec composed(Tempo.t(), Tempo.t()) :: {:ok, Tempo.t()} | {:error, Exception.t()}
  def composed(value, value) do
    {:ok, value}
  end

  def composed(%Tempo{form: {:value, a}} = value, %Tempo{form: {:value, b}} = other) do
    {place, other_place} = {first_place(a), first_place(b)}

    cond do
      other_place < place -> placed_on(other, value)
      two_calendars?(value, other) and place == other_place -> both_name(value, other, :calendar)
      true -> placed_on(value, other)
    end
  end

  # Any year is no year beside one that is given.
  defp first_place([{:year, :any} = year | _]) do
    {Unit.place(year), 1}
  end

  defp first_place([part | _]) do
    {Unit.place(part), 0}
  end

  # Neither of two values that begin with one unit of a date is placed on the
  # other's calendar.
  defp two_calendars?(%Tempo{form: {:value, [{unit, _held} | _]}} = value, other) do
    value.calendar != other.calendar and unit != :day_of_week and not Unit.clock?(unit)
  end

  # A value of any year (`X*Y6M`) adds nothing by its year to the other. A
  # day of the week the finer names is the same day in the coarser's
  # calendar, numbered as that calendar numbers it (decision 80), as in
  # `select/3` and `to_calendar/2`; its other units are the coarser's
  # calendar's units, as written.
  defp placed_on(%Tempo{form: {:value, units}} = value, %Tempo{form: {:value, finer}} = other) do
    finer =
      finer
      |> Unit.cyclic()
      |> Select.weekdays_in(other.calendar, value.calendar)

    {shared, added} = Enum.split_with(finer, &named_in?(&1, units))

    with :ok <- agree(value, other, units, shared),
         {:ok, zone} <- one_of(value, other, :zone),
         {:ok, shift} <- one_of(value, other, :shift),
         {:ok, units} <- joined(value, other, units, finer, added) do
      Validate.run(%{
        value
        | form: {:value, units},
          zone: zone,
          shift: shift,
          qualifications: qualified(value.qualifications, other.qualifications)
      })
    end
  end

  defp named_in?(part, units) do
    name = name(part)
    Enum.any?(units, &(name(&1) == name))
  end

  # Two groups are one unit where they group the same one.
  defp name({:group, _held} = part) do
    {:group, Unit.place(part)}
  end

  defp name({unit, _held}) do
    unit
  end

  # ── What both name ────────────────────────────────────────────────────

  defp agree(value, other, units, shared) do
    cond do
      Enum.any?(shared, &second_selection?(&1, units)) ->
        {:error, ConversionError.exception(value: other, reason: :selection)}

      differing = Enum.find(shared, &(&1 not in units)) ->
        both_name(value, other, elem(differing, 0))

      true ->
        :ok
    end
  end

  defp second_selection?({unit, _held} = part, units) do
    unit == :selection and part not in units
  end

  defp one_of(value, other, field) do
    case {Map.fetch!(value, field), Map.fetch!(other, field)} do
      {same, same} -> {:ok, same}
      {nil, given} -> {:ok, given}
      {given, nil} -> {:ok, given}
      _two -> both_name(value, other, field)
    end
  end

  defp both_name(value, other, named) do
    {:error, FrameError.exception(a: value, b: other, reason: {:both_name, named})}
  end

  defp qualified(nil, marks) do
    marks
  end

  defp qualified(marks, nil) do
    marks
  end

  defp qualified(marks, others) do
    Map.merge(others, marks)
  end

  # ── What one adds ─────────────────────────────────────────────────────

  # The units of both, coarsest first, where each still means what it did.
  defp joined(_value, _other, units, _finer, []) do
    {:ok, units}
  end

  defp joined(value, other, units, finer, [first | _] = added) do
    joined = Enum.reduce(added, units, &written_in/2)

    cond do
      two_ways?(units, first) or
          not (counted_alike?(units, joined) and counted_alike?(finer, joined)) ->
        {:error, FrameError.exception(a: value, b: other, reason: :two_ways)}

      several?(first, joined) ->
        {:error, ConversionError.exception(value: other, reason: :selection)}

      joined == units ++ finer ->
        filled(other, units, finer)

      true ->
        {:ok, joined}
    end
  end

  defp written_in(part, units) do
    place = Unit.place(part)
    {before, rest} = Enum.split_while(units, &(Unit.place(&1) < place))
    before ++ [part | rest]
  end

  # Where one value follows the whole of the other, the chain between them is
  # filled with its first values. A selection selects within the units before
  # it, so nothing is filled beside one.
  defp filled(other, units, [first | _] = finer) do
    cond do
      selects?(units) or selects?([first]) ->
        {:ok, units ++ finer}

      ends_in_a_decade?(units) ->
        {:error, ConversionError.exception(value: other, reason: :needs_a_year)}

      true ->
        {:ok, Expand.filled_to(units, Unit.coarsest(finer)) ++ finer}
    end
  end

  # A unit written after another is counted in it, so one that comes between
  # them from the other value may change what it says: the 5th is the 5th of
  # an October that comes before it, but the second month of a quarter is not
  # February, nor the first Monday of a week the first of its month. The
  # first unit of a value is counted in nothing yet.
  defp counted_alike?(units, joined) do
    before = Enum.zip(tl(joined), joined)

    units
    |> tl()
    |> Enum.all?(fn part ->
      {_part, container} = List.keyfind(before, part, 0)
      container in units or means_the_same?(container, part)
    end)
  end

  defp means_the_same?({month, _}, {:day, _}) when month in [:month, :traditional_month] do
    true
  end

  defp means_the_same?({:week, _}, {:day_of_week, _}) do
    true
  end

  defp means_the_same?(container, {unit, _held}) do
    Unit.clock?(unit) and not Unit.clock?(Unit.coarsest([container]))
  end

  # A date is named one way: a day of the month is not a day of a week.
  defp two_ways?(units, first) do
    {last, _held} = List.last(units)
    last in [:week, :day_of_week, :day_of_year] and Unit.coarsest([first]) == :day
  end

  # A label beneath units it is not one of: a Monday of a month is several.
  defp several?({unit, _held}, units) do
    Unit.label?(unit) and not selects?(units) and not Expand.one_span?(units)
  end

  defp selects?(units) do
    Keyword.has_key?(units, :selection)
  end

  defp ends_in_a_decade?(units) do
    {unit, _held} = List.last(units)
    unit in [:century, :decade]
  end
end
