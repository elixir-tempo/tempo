defmodule Tempo.Reached do
  @moduledoc false

  # Whether an interval of months, of days or of a unit of the clock ever
  # comes to a month or a reading a rule names. Every second minute from midnight is at an even
  # minute for ever, so a rule of a quarter past the hour selects nothing in
  # any of them, and a walk that looked for one would look through every year
  # of its horizon.
  #
  # A cadence of n units moves round the day (the week, where the rule names
  # a weekday) by n units at a time, so the places it comes to are its start
  # and each step on, the step being the greatest common divisor of the
  # cadence and the turn. A reading is reached where a period begins or ends
  # in it at one of those places. In a named zone a period of the clock is an
  # elapsed length, so its places are asked for at each offset the zone has
  # from the start on. Months move round the year alike, in a calendar whose
  # years all have as many.
  #
  # The answer `false` is a proof, and `true` says only that nothing here
  # rules the cadence out: a part this cannot count (one from the end, a
  # roll, a selection within the rule) is taken to be reached.

  alias Tempo.{Calendar, Duration, Scale, Spans, Unit, Walk, Zone}

  @day Scale.ticks_per_day()
  @days_in_week 7

  @clock_units [:hour, :minute, :second]
  @readings %{hour: 0..23, minute: 0..59, second: 0..59}

  @plain_keys [
    :year,
    :month,
    :traditional_month,
    :week,
    :day,
    :day_of_week,
    :day_of_year,
    :instance | @clock_units
  ]

  @doc """
  Whether the periods of a cadence, stepped from a first one, may come to a
  reading a rule's parts name; `false` where they never do.
  """
  @spec any?(Unit.selection(), Duration.t() | term(), (-> Tempo.t())) :: boolean()
  def any?(parts, %Duration{units: [{unit, n}]}, first_period)
      when unit in [:day | @clock_units] and is_integer(n) and n > 1 do
    tests = tests(parts, unit)

    if Enum.empty?(tests) or not plain?(parts) do
      true
    else
      reached?(tests, unit, n, first_period.())
    end
  end

  def any?(parts, %Duration{units: [month: n]}, first_period) when is_integer(n) and n > 1 do
    named = numbers(parts[:month])

    if is_nil(named) or not plain?(parts) do
      true
    else
      month_reached?(named, n, first_period.())
    end
  end

  def any?(_parts, _cadence, _first_period) do
    true
  end

  # Every n-th month comes to the months a step apart from its first, where
  # the step divides the year.
  defp month_reached?(named, n, %Tempo{form: {:value, units}, calendar: calendar}) do
    case {units[:month], Calendar.months_in_year_bounds(calendar)} do
      {first, {months, months}} when is_integer(first) ->
        Enum.any?(named, &(Integer.mod(&1 - first, Integer.gcd(n, months)) == 0))

      _uncounted ->
        true
    end
  end

  defp month_reached?(_named, _n, _period) do
    true
  end

  defp plain?(parts) do
    Enum.all?(parts, fn {key, _held} -> key in @plain_keys end)
  end

  # What the parts ask of a period's place in the week and the day: the
  # weekday, and the readings no finer than the period.
  defp tests(parts, unit) do
    asked = [:day_of_week | Enum.filter(@clock_units, &(Unit.compare(&1, unit) != :gt))]

    for test <- asked, {^test, held} <- parts, numbers = numbers(held), do: {test, numbers}
  end

  # What a part holds as whole numbers counted from the start, or nil.
  defp numbers(nil) do
    nil
  end

  defp numbers(held) do
    members = held |> List.wrap() |> Enum.map(&member/1)

    if Enum.all?(members, &is_list/1) do
      Enum.concat(members)
    else
      nil
    end
  end

  defp member(n) when is_integer(n) and n >= 0 do
    [n]
  end

  defp member(%Range{first: first, last: last, step: step} = range)
       when first >= 0 and last >= first and step > 0 do
    Enum.to_list(range)
  end

  defp member(_other) do
    nil
  end

  defp reached?(tests, unit, n, period) do
    start = Spans.start_position(period)
    frame = Spans.frame_of(period)
    length = length_of(unit)

    if Keyword.has_key?(tests, :day_of_week) and
         Calendar.days_in_week(frame.calendar) != @days_in_week do
      true
    else
      cadence = %{
        length: length,
        step: Integer.gcd(n * length, turn(tests)),
        places: start |> walls(unit, frame) |> in_the_week(frame.calendar)
      }

      tests
      |> levels(unit)
      |> touched?(0, cadence)
    end
  end

  defp length_of(:day) do
    @day
  end

  defp length_of(unit) do
    Unit.ticks(unit)
  end

  defp turn(tests) do
    if Keyword.has_key?(tests, :day_of_week) do
      @days_in_week * @day
    else
      @day
    end
  end

  # Where the clock stands as the first period begins: at each offset the
  # zone has from then on for a period of the clock, and as the day is read
  # for a period of days.
  defp walls(start, unit, %{zone: %Zone{name: name} = zone})
       when is_binary(name) and unit != :day do
    zone
    |> Zone.offsets_from(start)
    |> Enum.map(&(start + &1))
  end

  defp walls(start, _unit, frame) do
    [Walk.wall(start, frame)]
  end

  # Each place counted from the start of the week its first is in.
  defp in_the_week([first | _] = walls, calendar) do
    day = Integer.floor_div(first, @day)
    {year, month, day_of_month} = Calendar.date(calendar, day)
    weekday = Calendar.day_of_week(calendar, year, month, day_of_month)

    Enum.map(walls, &(&1 - (day - weekday + 1) * @day))
  end

  # The weekdays and the readings to look at, coarsest first, each in ticks
  # into the one before: those the rule names, and every one of a unit it
  # leaves out.
  defp levels(tests, unit) do
    days = Enum.map(Keyword.get(tests, :day_of_week, [1]), &((&1 - 1) * @day))

    clock =
      for reading <- @clock_units, Unit.compare(reading, unit) != :gt do
        tests
        |> Keyword.get(reading, @readings[reading])
        |> Enum.map(&(&1 * Unit.ticks(reading)))
      end

    [days | clock]
  end

  defp touched?([], reading, %{length: length, step: step, places: places}) do
    Enum.any?(places, fn place ->
      Integer.mod(place - reading, step) < length or Integer.mod(reading - place, step) < length
    end)
  end

  defp touched?([values | finer], reading, cadence) do
    Enum.any?(values, &touched?(finer, reading + &1, cadence))
  end
end
