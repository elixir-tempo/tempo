defmodule Tempo.Workdays do
  @moduledoc false

  # The engine of the workday functions: a working week and the days off a
  # caller gives with it, held together while a function steps or counts.
  # The API answers a working week as a day-of-week selector
  # (`Tempo.workdays/1`) and takes the days off as an option where they are
  # used, so this struct is never handed back (decision 125).

  alias Tempo.Children
  alias Tempo.{ConversionError, Duration, Select, Shift, Spans, Territory}

  @conventions [
    :following,
    :preceding,
    :modified_following,
    :modified_preceding,
    :nearest,
    :modified_nearest
  ]

  # The ISO week a day-of-week selector is asked its days in: 2024-W01 runs
  # Monday 1 to Sunday 7 January 2024.
  @monday_week %Tempo{form: {:value, [year: 2024, week: 1]}}

  @typedoc "ISO days of the week, Monday 1 to Sunday 7."
  @type day_of_week :: 1..7

  @type t :: %__MODULE__{
          territory: atom() | nil,
          weekdays: [day_of_week()],
          weekend: [day_of_week()],
          except: Tempo.t() | nil
        }

  defstruct territory: nil, weekdays: [], weekend: [], except: nil

  # A working week and its days off. The working week is a territory (as
  # `Tempo.Territory.resolve/1` takes it, `nil` for the one in force), a
  # day-of-week selector, or what `Tempo.workdays/1` answers; the days off
  # are a `Tempo.t()` with spans, or nil.
  @doc false
  @spec new(term(), Tempo.t() | nil) :: {:ok, t()} | {:error, Exception.t()}
  def new(working_week, except \\ nil)

  def new(%__MODULE__{} = workdays, except) do
    with {:ok, except} <- days_off(except) do
      {:ok, %{workdays | except: except || workdays.except}}
    end
  end

  def new({:ok, working_week}, except) do
    new(working_week, except)
  end

  def new({:error, _} = error, _except) do
    error
  end

  def new(%Tempo{} = selector, except) do
    with {:ok, except} <- days_off(except),
         {:ok, weekdays} <- days_of_week(selector) do
      {:ok,
       struct!(__MODULE__, weekdays: weekdays, weekend: weekend_of(weekdays), except: except)}
    end
  end

  def new(territory, except) do
    with {:ok, except} <- days_off(except),
         {:ok, territory} <- Territory.resolve(territory),
         {:ok, weekdays} <- Localize.Calendar.weekdays(territory),
         {:ok, weekend} <- Localize.Calendar.weekend(territory) do
      {:ok,
       struct!(__MODULE__,
         territory: territory,
         weekdays: weekdays,
         weekend: weekend,
         except: except
       )}
    end
  end

  # A territory's working week or weekend as a day-of-week selector, a run
  # of three days or more written as a range: `~o"{1..5}K"`, `~o"{1..4,7}K"`.
  # `Tempo.workdays/1` and `Tempo.weekends/1` are the API.
  @doc false
  @spec selector(term(), :weekdays | :weekend) :: {:ok, Tempo.t()} | {:error, Exception.t()}
  def selector(territory, which) do
    with {:ok, workdays} <- new(territory) do
      days =
        workdays
        |> Map.fetch!(which)
        |> Enum.sort()
        |> runs()

      {:ok, %Tempo{form: {:value, [day_of_week: days]}}}
    end
  end

  defp runs(days) do
    days
    |> Enum.chunk_while([], &run_on/2, &{:cont, Enum.reverse(&1), []})
    |> Enum.flat_map(&written_run/1)
  end

  defp run_on(day, [last | _] = run) when day == last + 1 do
    {:cont, [day | run]}
  end

  defp run_on(day, []) do
    {:cont, [day]}
  end

  defp run_on(day, run) do
    {:cont, Enum.reverse(run), [day]}
  end

  defp written_run([first, _, _ | _] = run) do
    [first..List.last(run)]
  end

  defp written_run(run) do
    run
  end

  # The days a selector of the days of the week names, numbered from Monday:
  # it is asked its days in a week that begins on a Monday, so it means what
  # it says in its own calendar and its own weeks, as a selector does.
  defp days_of_week(%Tempo{form: {:value, [day_of_week: _]}} = selector) do
    with {:ok, days} <- Select.select(@monday_week, selector, []) do
      weekdays =
        days
        |> Enum.map(&Tempo.day_of_week(&1, :monday))
        |> Enum.sort()

      {:ok, weekdays}
    end
  end

  defp days_of_week(other) do
    {:error,
     ArgumentError.exception(
       "the workdays are a territory or the days of the week (as ~o\"{1..5}K\"), " <>
         "not #{inspect(other)}"
     )}
  end

  defp weekend_of(weekdays) do
    Enum.to_list(1..7) -- weekdays
  end

  # The days off are an expression with spans, or none.
  defp days_off(nil) do
    {:ok, nil}
  end

  defp days_off(%Tempo{} = except) do
    {:ok, except}
  end

  defp days_off(other) do
    {:error,
     ArgumentError.exception("the days off (:except) are a Tempo value, not #{inspect(other)}")}
  end

  # Whether a value, a day or finer, falls on a workday: a weekday that is
  # not a day off. CLDR numbers the weekdays and the weekend from Monday, so
  # the value is asked its day so numbered. `Tempo.workday?/2` is the API.
  @doc false
  @spec workday?(Tempo.t(), t()) :: boolean() | {:error, Exception.t()}
  def workday?(%Tempo{} = value, %__MODULE__{} = workdays) do
    case Tempo.day_of_week(value, :monday) do
      day when is_integer(day) -> day in workdays.weekdays and not day_off?(value, workdays)
      nil -> {:error, ConversionError.exception(value: value, reason: :several)}
    end
  end

  # Whether a value, a day or finer, falls on the weekend. `Tempo.weekend?/2`
  # is the API.
  @doc false
  @spec weekend?(Tempo.t(), t()) :: boolean() | {:error, Exception.t()}
  def weekend?(%Tempo{} = value, %__MODULE__{weekend: weekend}) do
    case Tempo.day_of_week(value, :monday) do
      day when is_integer(day) -> day in weekend
      nil -> {:error, ConversionError.exception(value: value, reason: :several)}
    end
  end

  defp day_off?(_value, %__MODULE__{except: nil}) do
    false
  end

  defp day_off?(value, %__MODULE__{except: except}) do
    # An error from the relation is no day off.
    Tempo.overlaps?(value, except, within: value) == true
  end

  # The value moved by a number of workdays: forward for a positive count,
  # back for a negative one. `Tempo.add_workdays/3` is the API.
  @doc false
  @spec add(Tempo.t(), integer(), t()) :: {:ok, Tempo.t()} | {:error, Exception.t()}
  def add(%Tempo{} = value, 0, %__MODULE__{}) do
    {:ok, value}
  end

  def add(%Tempo{}, count, %__MODULE__{}) when not is_integer(count) do
    {:error, ArgumentError.exception("a count of workdays is an integer, not #{inspect(count)}")}
  end

  def add(%Tempo{} = value, count, %__MODULE__{} = workdays) do
    direction =
      if count > 0 do
        1
      else
        -1
      end

    Enum.reduce_while(1..abs(count)//1, {:ok, value}, fn _, {:ok, current} ->
      case step(current, direction, workdays) do
        {:ok, moved} -> {:cont, {:ok, moved}}
        error -> {:halt, error}
      end
    end)
  end

  # Whether a value is a workday, or the error for a set with no end.
  defp whole_workday?(value, workdays) do
    with :ok <- Spans.whole(value), do: workday?(value, workdays)
  end

  # The next workday on from a value, a day at a time in one direction.
  @doc false
  @spec step(Tempo.t(), 1 | -1, t()) :: {:ok, Tempo.t()} | {:error, Exception.t()}
  def step(value, direction, workdays) do
    with :ok <- Spans.whole(value),
         {:ok, moved} <- Shift.shift(value, Duration.new!(day: direction)) do
      case workday?(moved, workdays) do
        true -> {:ok, moved}
        false -> step_past(moved, direction, workdays)
        {:error, _} = error -> error
      end
    end
  end

  # A day off within days off that never end in this direction has no
  # workday beyond it, which is an error rather than a walk with no end.
  defp step_past(day, direction, workdays) do
    if off_for_good?(day, direction, workdays) do
      {:error, ConversionError.exception(value: workdays.except, reason: :open)}
    else
      step(day, direction, workdays)
    end
  end

  defp off_for_good?(_day, _direction, %__MODULE__{except: nil}) do
    false
  end

  defp off_for_good?(day, direction, %__MODULE__{except: except}) do
    with {:ok, extent} <- Spans.extent(day) do
      except
      |> endless(direction)
      |> Enum.any?(&within_endless?(extent, &1))
    end
  end

  # A day lies in days off open at their end when it begins at or after
  # they do, and in days off open at their start when it ends at or before.
  defp within_endless?({start, _stop}, {from, nil}) do
    start >= from
  end

  defp within_endless?({_start, stop}, {nil, to}) do
    stop <= to
  end

  @doc false
  # Where the days off leave no workday after them, or nil: the earliest
  # start of days off with no end. A selection by the workdays the
  # deprecated `Tempo.workdays/2` makes ends there (decision 127).
  @spec off_from(t()) :: integer() | nil
  def off_from(%__MODULE__{except: nil}) do
    nil
  end

  def off_from(%__MODULE__{except: except}) do
    except
    |> endless(1)
    |> Enum.map(&elem(&1, 0))
    |> Enum.min(fn -> nil end)
  end

  # The extents of the days off that never end in a direction: a span
  # written with an open end; a recurrence with no rule and no end, whose
  # repetitions follow one another (ISO 8601-1 §3.1.1.11) and so leave no
  # day from its start; or a member of a set that takes nothing out.
  defp endless(%Tempo{form: {:span, _from, :open}} = span, 1) do
    extents_of(span)
  end

  defp endless(%Tempo{form: {:span, :open, _to}} = span, -1) do
    extents_of(span)
  end

  defp endless(%Tempo{form: {:every, %Tempo{} = first, :infinity, nil}}, 1) do
    case Spans.extent(first) do
      {:ok, {start, _stop}} when is_integer(start) -> [{start, nil}]
      _none -> []
    end
  end

  defp endless(%Tempo{form: {:all, members}} = set, direction) when is_list(members) do
    if Enum.any?(members, &match?({:except, _}, &1)) do
      []
    else
      Enum.flat_map(members, &endless(%{set | form: &1.form}, direction))
    end
  end

  defp endless(_expression, _direction) do
    []
  end

  defp extents_of(span) do
    case Spans.extent(span) do
      {:ok, extent} -> [extent]
      {:error, _} -> []
    end
  end

  # The nearest workday: the value when it is one, else the closer of the
  # next and the previous, the next on a tie. `Tempo.nearest_workday/2` is
  # the API.
  @doc false
  @spec nearest(Tempo.t(), t()) :: {:ok, Tempo.t()} | {:error, Exception.t()}
  def nearest(%Tempo{} = value, %__MODULE__{} = workdays) do
    case whole_workday?(value, workdays) do
      true -> {:ok, value}
      false -> nearest_off(value, workdays)
      {:error, _} = error -> error
    end
  end

  # A day off within days off that never end either way has no workday near it.
  defp nearest_off(value, workdays) do
    off_both_ways? = off_for_good?(value, 1, workdays) and off_for_good?(value, -1, workdays)

    if off_both_ways? do
      {:error, ConversionError.exception(value: workdays.except, reason: :open)}
    else
      nearest_from(value, workdays, 1)
    end
  end

  defp nearest_from(value, workdays, distance) do
    with {:ok, after_} <- Shift.shift(value, Duration.new!(day: distance)),
         {:ok, before} <- Shift.shift(value, Duration.new!(day: -distance)) do
      cond do
        workday?(after_, workdays) == true -> {:ok, after_}
        workday?(before, workdays) == true -> {:ok, before}
        true -> nearest_from(value, workdays, distance + 1)
      end
    end
  end

  @doc false
  @spec conventions() :: [
          :following
          | :preceding
          | :modified_following
          | :modified_preceding
          | :nearest
          | :modified_nearest,
          ...
        ]
  def conventions do
    @conventions
  end

  # The closer workday of the value's own month: the one after on a tie.
  defp nearest_in_month(value, workdays, distance) do
    with {:ok, after_} <- Shift.shift(value, Duration.new!(day: distance)),
         {:ok, before} <- Shift.shift(value, Duration.new!(day: -distance)) do
      cond do
        workday_of_month?(after_, value, workdays) -> {:ok, after_}
        workday_of_month?(before, value, workdays) -> {:ok, before}
        true -> nearest_in_month(value, workdays, distance + 1)
      end
    end
  end

  defp workday_of_month?(moved, value, workdays) do
    Tempo.month(moved) == Tempo.month(value) and workday?(moved, workdays) == true
  end

  # A day moved to a workday by a convention. `Tempo.roll_to_workday/3` is
  # the API.
  @doc false
  @spec roll(Tempo.t(), t(), atom()) :: {:ok, Tempo.t()} | {:error, Exception.t()}
  def roll(%Tempo{} = value, %__MODULE__{} = workdays, convention)
      when convention in @conventions do
    case whole_workday?(value, workdays) do
      true -> {:ok, value}
      false -> rolled(value, workdays, convention)
      {:error, _} = error -> error
    end
  end

  def roll(_value, _workdays, convention) do
    {:error,
     ArgumentError.exception(
       "the :roll convention is one of #{inspect(@conventions)}, not #{inspect(convention)}"
     )}
  end

  defp rolled(value, workdays, :following) do
    step(value, 1, workdays)
  end

  defp rolled(value, workdays, :preceding) do
    step(value, -1, workdays)
  end

  defp rolled(value, workdays, :nearest) do
    nearest_off(value, workdays)
  end

  defp rolled(value, workdays, :modified_nearest) do
    nearest_in_month(value, workdays, 1)
  end

  defp rolled(value, workdays, :modified_following) do
    with {:ok, moved} <- step(value, 1, workdays) do
      if Tempo.month(moved) == Tempo.month(value) do
        {:ok, moved}
      else
        step(value, -1, workdays)
      end
    end
  end

  defp rolled(value, workdays, :modified_preceding) do
    with {:ok, moved} <- step(value, -1, workdays) do
      if Tempo.month(moved) == Tempo.month(value) do
        {:ok, moved}
      else
        step(value, 1, workdays)
      end
    end
  end

  # How many workdays an expression's days hold. `Tempo.count_workdays/2` is
  # the API.
  @doc false
  @spec count(Tempo.t(), t()) :: {:ok, non_neg_integer()} | {:error, Exception.t()}
  def count(%Tempo{} = expression, %__MODULE__{} = workdays) do
    with :ok <- ended(expression),
         {:ok, days} <- Children.walk(expression, :day, []) do
      {:ok, Enum.count(days, &(workday?(&1, workdays) == true))}
    end
  end

  # Days are counted as they are walked, so any number of them is counted;
  # an expression with no end has no count.
  defp ended(expression) do
    if Tempo.bounded?(expression) do
      :ok
    else
      {:error, ConversionError.exception(value: expression, reason: :unbounded)}
    end
  end
end
