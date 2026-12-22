defmodule Tempo.DayByDay do
  @moduledoc false

  # A rule of many times of day, picked a day of its period at a time. A
  # yearly rule at the start of every minute names 525,600 values in a year,
  # and the engine (`Tempo.Select`) makes every one before it hands back the
  # first. A time of day is picked in its day and in no other, so the days
  # the rule's dates name are picked first and the times of each day as they
  # are asked for: six occurrences cost one day.
  #
  # The engine is the meaning of the rule here too, asked of a day where it
  # was asked of the period. A rule of other parts than dates and times, or
  # of few times in its period, is the engine's or the matcher's as it was.

  alias Tempo.{Children, Duration, Placed, Select, Spans, Unit}

  @enforce_keys [:dates, :times, :instances, :window]
  defstruct [:dates, :times, :instances, :window]

  @type t :: %__MODULE__{
          dates: Unit.selection(),
          times: Unit.selection(),
          instances: [integer(), ...] | nil,
          window: Duration.t() | nil
        }

  @days_in %{year: 365, month: 30, week: 7}
  @date_units [:month, :day, :day_of_week]
  @clock_units [:hour, :minute, :second]
  @in_a_day %{hour: 24, minute: 60, second: 60}

  # The times a period has to hold before it is worth asking each of its
  # days. Asking costs a day's setting up, and the engine makes a month of
  # hours in a few milliseconds.
  @many 2_000

  @doc """
  How a rule of a cadence's unit is picked day by day, or nil for one that
  is not: one with other parts than dates and times, or few times.
  """
  @spec compile(Unit.selection(), Unit.t() | nil) :: t() | nil
  def compile([selection: [_ | _] = parts, window: %Duration{} = window], unit) do
    with %__MODULE__{} = plan <- compile(parts, unit), do: %{plan | window: window}
  end

  def compile(parts, unit) when is_map_key(@days_in, unit) do
    {dates, others} = Enum.split_with(parts, fn {key, _held} -> key in @date_units end)
    {times, others} = Enum.split_with(others, fn {key, _held} -> key in @clock_units end)

    if times_a_day(times) * @days_in[unit] >= @many do
      with {:ok, instances} <- instances(others),
           do: planned(unit, dates, times, instances)
    else
      nil
    end
  end

  def compile(_parts, _unit) do
    nil
  end

  # A month may run on past the week it is named in, so each day of a week is
  # asked for the rule's dates and its times together.
  defp planned(:week, dates, times, instances) do
    %__MODULE__{dates: [], times: dates ++ times, instances: instances, window: nil}
  end

  defp planned(_month_or_year, dates, times, instances) do
    %__MODULE__{dates: dates, times: times, instances: instances, window: nil}
  end

  # The times a rule names in a day: as many as it names of each unit, and
  # every one of a unit it leaves out between the day and its finest.
  defp times_a_day([]) do
    0
  end

  defp times_a_day(times) do
    finest = Unit.resolution(times)

    @clock_units
    |> Enum.filter(&(Unit.compare(&1, finest) != :gt))
    |> Enum.reduce(1, fn unit, count -> count * named(times[unit], @in_a_day[unit]) end)
  end

  defp named(nil, all) do
    all
  end

  defp named(held, _all) do
    held
    |> List.wrap()
    |> Enum.reduce(0, fn
      %Range{} = range, count -> count + Range.size(range)
      _one, count -> count + 1
    end)
  end

  # The positions a rule counts among a period's times, as whole numbers:
  # those from the start are found from its first days, and those from the
  # end from its last. A range from one to the other needs every time.
  defp instances([]) do
    {:ok, nil}
  end

  defp instances(instance: held) do
    positions = held |> List.wrap() |> Enum.map(&position/1)

    if Enum.all?(positions, &is_list/1) do
      {:ok, Enum.concat(positions)}
    else
      nil
    end
  end

  defp instances(_other_parts) do
    nil
  end

  defp position(n) when is_integer(n) and n != 0 do
    [n]
  end

  defp position(%Range{first: first, last: last, step: 1} = range)
       when first > 0 or (first < 0 and last < 0) do
    if last >= first do
      Enum.to_list(range)
    else
      nil
    end
  end

  defp position(_other) do
    nil
  end

  @doc """
  What a rule picks in a period, from a position on: a list, empty where it
  picks nothing, or a stream that holds one occurrence at least. `place`
  gives a value picked its place, and occurrences that end by `:unseen`,
  where the options have it, may be left out.
  """
  @spec picked(t(), Tempo.t(), integer(), (Tempo.t() -> [Placed.t()]), keyword()) ::
          Enumerable.t()
  def picked(%__MODULE__{instances: nil} = plan, period, begins, place, options) do
    {unseen, options} = Keyword.pop(options, :unseen)

    plan
    |> days(period, options)
    |> Enum.reject(&passed?(&1, begins, unseen, plan))
    |> from_first(fn day ->
      day
      |> times(plan, options)
      |> occurrences(plan, begins, place, options)
    end)
  end

  def picked(%__MODULE__{instances: positions} = plan, period, begins, place, options) do
    options = Keyword.delete(options, :unseen)
    days = plan |> days(period, options) |> Enum.to_list()

    days
    |> ends_of_times(positions, &times(&1, plan, options))
    |> Select.positioned(positions)
    |> occurrences(plan, begins, place, options)
  end

  # The days the rule's dates name in the period, or all of its days.
  defp days(%__MODULE__{dates: dates}, period, options) do
    case dated(dates, period, options) do
      {:ok, values} -> Stream.flat_map(values, &days_of/1)
      {:error, _} -> []
    end
  end

  defp dated([], period, _options) do
    {:ok, [period]}
  end

  defp dated(dates, period, options) do
    Select.in_period(period, dates, options)
  end

  defp days_of(value) do
    case Children.walk(value, :day, []) do
      {:ok, days} -> days
      {:error, _} -> []
    end
  end

  defp times(day, %__MODULE__{times: times}, options) do
    case Select.in_period(day, times, options) do
      {:ok, picked} -> picked
      {:error, _} -> []
    end
  end

  # A day before the rule begins has none of its occurrences, and one whose
  # occurrences end by where a window begins has none the window keeps.
  defp passed?(day, begins, unseen, plan) do
    case Spans.extent(day) do
      {:ok, {_start, stop}} when is_integer(stop) ->
        stop <= begins or (is_integer(unseen) and last_end(stop, day, plan) <= unseen)

      _none ->
        false
    end
  end

  # The last a time of a day may run on to: the day's end, or as far on as a
  # window opened from it goes.
  defp last_end(stop, _day, %__MODULE__{window: nil}) do
    stop
  end

  defp last_end(stop, day, %__MODULE__{window: window}) do
    case Spans.shifted(stop, window, Spans.frame_of(day), day) do
      {:ok, moved} -> max(stop, moved)
      {:error, _} -> stop
    end
  end

  # The occurrences the values picked make, each opened to its window where
  # the rule has one, from where the rule begins.
  defp occurrences(values, plan, begins, place, options) do
    values
    |> Enum.flat_map(&opened(&1, plan, options))
    |> Enum.flat_map(place)
    |> Enum.filter(fn %Placed{start: start} -> start >= begins end)
  end

  defp opened(value, %__MODULE__{window: nil}, _options) do
    [value]
  end

  defp opened(value, %__MODULE__{window: window}, options) do
    case Select.in_period(value, [selection: [], window: window], options) do
      {:ok, windows} -> windows
      {:error, _} -> []
    end
  end

  # What the first day with an occurrence picks, and what the days after it
  # do as they are asked for; nothing where no day has one.
  defp from_first([], _picked_on) do
    []
  end

  defp from_first([day | days], picked_on) do
    case picked_on.(day) do
      [] -> from_first(days, picked_on)
      picked -> Stream.concat(picked, Stream.flat_map(days, picked_on))
    end
  end

  # As many times from the period's first days and from its last as the
  # positions reach, in order: where the two meet, every time it has.
  defp ends_of_times(days, positions, times) do
    first = Stream.flat_map(days, times) |> Enum.take(reach(positions, & &1))
    count = reach(positions, &(-&1))

    last =
      days
      |> Enum.reverse()
      |> Stream.flat_map(&Enum.reverse(times.(&1)))
      |> Enum.take(count)
      |> Enum.reverse()

    Enum.uniq(first ++ last)
  end

  defp reach(positions, of) do
    positions
    |> Enum.map(of)
    |> Enum.max()
    |> max(0)
  end
end
