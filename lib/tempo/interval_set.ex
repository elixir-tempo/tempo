defmodule Tempo.IntervalSet do
  @moduledoc """
  Interval sets: all of several expressions, `{2026-06,2026-08}`.

  An interval set is the `{:all, members}` form of a `%Tempo{}`. Its
  members are in one calendar (law 5), and enumerating the set yields them
  (law 6). The set operations of `Tempo` return one.

  `new/2` builds one from its members and `members/1` gives them back.
  `count/1`, `first/1` and `last/1` read it; `filter/2` and `map/2` work
  member by member, and `coalesce/2` joins the members that touch.
  `walk/1` gives the spans the set covers, `covered?/2` asks whether a
  value lies within them, and `slots/3` cuts free time into lengths.
  `from_stream/2` makes one from a stream of expressions.

  ## As a table

  When the `table` package is present (Livebook's Kino brings it), a set is
  tabular data through `Table.Reader`, so `Kino.DataTable.new/1` shows a
  year of holidays with their names. Each member as `Tempo.members/2` gives
  it is a row: its `from` and its `to`, the ends of its interval as the
  reader reads them (an end written to a day is read through it), then a
  column for each metadata key the members carry, in the order they first
  appear, `nil` where a member has none. A key named `:from` or `:to` is
  left out. A one-of set, a recurrence with an end and a value with a list
  are tables of their members too; a single value or span, and an
  expression with no end, are not.

      iex> ~o"{2026-06,2026-07,^2026-06-15}"
      ...> |> Table.to_rows()
      ...> |> Enum.map(&{&1.from, &1.to})
      [
        {~o"2026Y6M1D", ~o"2026Y6M14D"},
        {~o"2026Y6M16D", ~o"2026Y6M30D"},
        {~o"2026Y7M", ~o"2026Y7M"}
      ]

  """

  alias Tempo.Algebra
  alias Tempo.Allen
  alias Tempo.ConversionError
  alias Tempo.Duration
  alias Tempo.Limit
  alias Tempo.Operand
  alias Tempo.Options
  alias Tempo.Shift
  alias Tempo.Spans

  @doc """
  Builds a set from its members.

  ### Arguments

  * `members` is a list of expressions, each a `t:Tempo.t/0`.

  * `options` is a keyword list of options.

  ### Options

  * `:metadata` is a map the caller keeps on the set. The default is `%{}`.

  * `:except` is a list of `t:Tempo.t/0` the set leaves out of its members,
    as `^` writes them: `{2017Y..,^2020Y}` is every year from 2017 but 2020.
    A member an exclusion falls inside is cut into the pieces either side
    of it. The default is `[]`.

  ### Returns

  * `{:ok, set}`, a `t:Tempo.t/0` of the `:all` form. A set is one
    expression, in one calendar and one zone: a member of another calendar
    than the first's is converted to it, and where a member is in a named
    zone every zoned member is moved to the first such zone.

  * `{:error, %Tempo.FrameError{}}` when one member is in a zone or at a
    time shift and another, with a year, has neither: a set lies on one
    line. Place the floating member with `Tempo.in_zone/2`.

  * `{:error, %Tempo.ConversionError{reason: :not_an_expression}}` for a
    member that is no `t:Tempo.t/0`, and `{:error, %ArgumentError{}}` for
    members that are no list.

  ### Examples

      iex> Tempo.IntervalSet.new([~o"2026-06", ~o"2026-08"])
      {:ok, ~o"{2026-06,2026-08}"}

      iex> {:ok, from_2017} = Tempo.Interval.new(from: Tempo.new!(year: 2017), to: :open)
      iex> Tempo.IntervalSet.new([from_2017], except: [Tempo.new!(year: 2020)])
      {:ok, ~o"{2017Y..,^2020Y}"}

      iex> {:ok, set} = Tempo.IntervalSet.new([~o"2026-06-01/2026-06-15", ~o"2026-07"])
      iex> Tempo.IntervalSet.count(set)
      2

      iex> Tempo.IntervalSet.new([~o"2026-06-01T09/2026-06-01T10[Europe/London]", ~o"2026-06-01T09/2026-06-01T10[America/New_York]"])
      {:ok, ~o"{2026-06-01T09/2026-06-01T10,2026-06-01T14/2026-06-01T15}[Europe/London]"}

      iex> {:error, %Tempo.FrameError{reason: :floating_and_zoned}} =
      ...>   Tempo.IntervalSet.new([~o"2026-06-15", ~o"2026-06-16T10Z"])

  """
  @spec new([Tempo.t()], keyword()) :: {:ok, Tempo.t()} | {:error, Exception.t()}
  def new(members, options \\ [])

  def new(members, options) when is_list(members) do
    with :ok <- Options.check(options, [:metadata, :except], "Tempo.IntervalSet.new/2"),
         {:ok, members} <- expressions(members),
         {:ok, excluded} <- excluded(Keyword.get(options, :except, [])),
         {:ok, set} <-
           Algebra.gathered(members ++ excluded, metadata: Keyword.get(options, :metadata, %{})) do
      {kept, out} = Enum.split(elem(set.form, 1), length(members))
      {:ok, %{set | form: {:all, kept ++ Enum.map(out, &{:except, &1})}}}
    end
  end

  def new(other, _options) do
    {:error, ArgumentError.exception("a set has a list of members, not #{inspect(other)}")}
  end

  # Each member as an expression: a value that implements
  # `Tempo.Intervallic` as the one it stands for (decision 102).
  defp expressions(members) do
    read = Enum.map(members, &member_expression/1)

    case Enum.find(read, &match?({:error, _}, &1)) do
      nil -> {:ok, Enum.map(read, fn {:ok, expression} -> expression end)}
      error -> error
    end
  end

  defp member_expression(member) do
    case Operand.expression(member) do
      {:ok, %Tempo{}} = read ->
        read

      {:ok, other} ->
        {:error, ConversionError.exception(value: other, reason: :not_an_expression)}

      {:error, _exception} = error ->
        error
    end
  end

  defp excluded(excluded) when is_list(excluded) do
    if Enum.all?(excluded, &is_struct(&1, Tempo)) do
      {:ok, excluded}
    else
      {:error,
       ArgumentError.exception(":except is a list of Tempo values, not #{inspect(excluded)}")}
    end
  end

  defp excluded(other) do
    {:error, ArgumentError.exception(":except is a list of Tempo values, not #{inspect(other)}")}
  end

  @doc """
  Builds a set as `new/2` does, returning it or raising.

  ### Arguments

  * `members` and `options` are as for `new/2`.

  ### Options

  * The options of `new/2`.

  ### Returns

  * The set, a `t:Tempo.t/0`, or raises the error `new/2` returns.

  ### Examples

      iex> Tempo.IntervalSet.new!([~o"2026-01", ~o"2026-03"])
      ~o"{2026-01,2026-03}"

  """
  @spec new!([Tempo.t()], keyword()) :: Tempo.t()
  def new!(members, options \\ []) do
    case new(members, options) do
      {:ok, set} -> set
      {:error, exception} -> raise exception
    end
  end

  @doc """
  Cuts each span an expression has into consecutive slots of a fixed length:
  the bookable windows in a region of free time.

  Within each span, slots of the duration are laid from its start, each
  starting one `:every` after the last, and kept when they fit inside the
  span. Each slot carries its span's metadata. The spans stay distinct: the
  result is not coalesced.

  ### Arguments

  * `expression` is a `t:Tempo.t/0` that has spans: an interval, a set, a
    bounded recurrence or a value.

  * `duration` is the slot length, an exact `t:Tempo.Duration.t/0`.

  * `options` is a keyword list of options.

  ### Options

  * `:every` is the spacing between slot starts, an exact
    `t:Tempo.Duration.t/0`. The default is the slot length, so slots are
    adjacent; a smaller spacing overlaps them, a larger leaves gaps.

  ### Returns

  * `{:ok, set}`, a `t:Tempo.t/0` of the `:all` form holding the slots in
    order.

  * `{:error, %ArgumentError{}}` when a duration has a month or a year, which
    has no fixed length, `{:error, %Tempo.ConversionError{reason: :unbounded}}`
    for an expression with no end, whose slots cannot all be listed, and
    `{:error, exception}` when the expression has no spans.

  ### Examples

      iex> work = ~o"2026-06-15T09:00/2026-06-15T12:00"
      iex> {:ok, slots} = Tempo.IntervalSet.slots(work, ~o"PT1H")
      iex> Tempo.IntervalSet.count(slots)
      3

      iex> work = ~o"2026-06-15T09:00/2026-06-15T12:00"
      iex> {:ok, slots} = Tempo.IntervalSet.slots(work, ~o"PT1H", every: ~o"PT30M")
      iex> Tempo.IntervalSet.count(slots)
      5

  """
  @spec slots(Tempo.t(), Duration.t(), keyword()) ::
          {:ok, Tempo.t()} | {:error, Exception.t()}
  def slots(expression, duration, options \\ [])

  def slots(expression, _duration, _options) when not is_struct(expression, Tempo) do
    {:error, ConversionError.exception(value: expression, reason: :not_an_expression)}
  end

  def slots(_expression, duration, _options) when not is_struct(duration, Duration) do
    {:error, ConversionError.exception(value: duration, reason: :not_a_duration)}
  end

  def slots(%Tempo{} = expression, %Duration{} = duration, options) do
    with :ok <- Options.check(options, [:every], "Tempo.IntervalSet.slots/3"),
         {:ok, length} <- Duration.to_microseconds(duration),
         {:ok, step} <- Duration.to_microseconds(Keyword.get(options, :every, duration)),
         :ok <- positive(step, duration),
         :ok <- ended(expression),
         {:ok, spans} <- Spans.spans(expression),
         {:ok, slots} <-
           spans
           |> Stream.flat_map(&cut(&1, length, step, duration))
           |> Limit.take(expression) do
      {:ok, %Tempo{form: {:all, slots}, calendar: expression.calendar, zone: expression.zone}}
    end
  end

  @doc """
  `slots/3`, returning its answer or raising the error.

  ### Arguments

  * The arguments are those of `slots/3`.

  ### Options

  * The options of `slots/3`.

  ### Returns

  * What `slots/3` returns as `{:ok, answer}`, the answer alone.
    The error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> ~o"2026-06-15T09:00/2026-06-15T12:00"
      ...> |> Tempo.IntervalSet.slots!(~o"PT1H")
      ...> |> Tempo.IntervalSet.count()
      3

  """
  @spec slots!(Tempo.t(), Duration.t(), keyword()) :: Tempo.t()
  def slots!(expression, duration, options \\ []) do
    case slots(expression, duration, options) do
      {:ok, answer} -> answer
      {:error, exception} -> raise exception
    end
  end

  # Every slot of what has no end cannot be listed.
  defp ended(expression) do
    if Tempo.bounded?(expression) do
      :ok
    else
      {:error, ConversionError.exception(value: expression, reason: :unbounded)}
    end
  end

  defp positive(step, _duration) when step > 0 do
    :ok
  end

  defp positive(_step, duration) do
    {:error,
     ArgumentError.exception("the spacing of slots must be positive, not #{inspect(duration)}")}
  end

  defp cut(%Tempo{form: {:span, from, _to}} = span, length, step, duration) do
    case Spans.extent(span) do
      {:ok, {start, stop}} when is_integer(stop) ->
        model = %{
          from
          | form: {:value, Shift.extended_to(elem(from.form, 1), finest(duration), from.calendar)}
        }

        start
        |> Stream.iterate(&(&1 + step))
        |> Stream.take_while(&(&1 + length <= stop))
        |> Enum.map(fn at -> slot(at, at + length, model, span) end)

      _open_or_error ->
        []
    end
  end

  defp finest(%Duration{units: units}) do
    case List.last(units) do
      {:week, _} -> :day
      {unit, _} -> unit
    end
  end

  defp slot(start, stop, model, %Tempo{calendar: calendar, zone: zone} = span) do
    %{
      span
      | form:
          {:span, Spans.at_position(start, model, :start, calendar, zone),
           Spans.at_position(stop, model, :end, calendar, zone)}
    }
  end

  @doc """
  The members of a set merged into the time they cover: touching and
  overlapping members become one span, in order; a result is in canonical
  form, sorted and disjoint with no two members meeting.

  ### Arguments

  * `set` is a `t:Tempo.t/0` that has spans.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:Tempo.t/0`, the window an expression with no end of its
    own (a recurrence with no count) or no year is placed in.

  ### Returns

  * `{:ok, set}`, a `t:Tempo.t/0` of the `:all` form.

  * `{:error, exception}` as for `Tempo.union/3`.

  ### Examples

      iex> {:ok, both} = Tempo.union(~o"2026-01", ~o"2026-02")
      iex> Tempo.IntervalSet.coalesce(both)
      {:ok, ~o"{2026-01/2026-02}"}

  """
  @spec coalesce(Tempo.t(), keyword()) :: {:ok, Tempo.t()} | {:error, Exception.t()}
  def coalesce(set, options \\ [])

  def coalesce(set, options) when is_list(options) do
    covered(set, Keyword.put_new(options, :at_least, 1))
  end

  def coalesce(_set, options) do
    {:error, ArgumentError.exception("options are a keyword list, not #{inspect(options)}")}
  end

  @doc """
  `coalesce/2`, returning its answer or raising the error.

  ### Arguments

  * The arguments are those of `coalesce/2`.

  ### Options

  * The options of `coalesce/2`.

  ### Returns

  * What `coalesce/2` returns as `{:ok, answer}`, the answer alone.
    The error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> Tempo.union!(~o"2026-01", ~o"2026-02")
      ...> |> Tempo.IntervalSet.coalesce!()
      ~o"{2026-01/2026-02}"

  """
  @spec coalesce!(Tempo.t(), keyword()) :: Tempo.t()
  def coalesce!(set, options \\ []) do
    case coalesce(set, options) do
      {:ok, answer} -> answer
      {:error, exception} -> raise exception
    end
  end

  @doc """
  The time covered by at least so many members of a set at once, as spans.

  ### Arguments

  * `set` is a `t:Tempo.t/0` that has spans.

  * `options` is a keyword list of options.

  ### Options

  * `:at_least` is how many members must cover a time for it to be kept. The
    default is 1.

  * `:within` is a `t:Tempo.t/0`, the window an expression with no end of its
    own (a recurrence with no count) or no year is placed in.

  ### Returns

  * `{:ok, set}`, a `t:Tempo.t/0` of the `:all` form.

  ### Examples

      iex> {:ok, busy} = Tempo.IntervalSet.new([~o"T09/T12", ~o"T11/T14", ~o"T13/T17"])
      iex> Tempo.IntervalSet.covered(busy, at_least: 2)
      {:ok, ~o"{T11/T12,T13/T14}"}

  """
  @spec covered(Tempo.t(), keyword()) :: {:ok, Tempo.t()} | {:error, Exception.t()}
  def covered(set, options \\ []) do
    with :ok <-
           Options.check(options, [:at_least, :within, :metadata], "Tempo.IntervalSet.covered/2"),
         {:ok, frame, positioned} <- Algebra.positioned(set, options) do
      spans =
        positioned
        |> Algebra.covered(Keyword.get(options, :at_least, 1), frame)
        |> Enum.map(&Algebra.written(&1, frame, options))

      {:ok,
       %Tempo{
         form: {:all, spans},
         calendar: frame.calendar,
         zone: frame.zone,
         metadata: set.metadata
       }}
    end
  end

  @doc """
  `covered/2`, returning its answer or raising the error.

  ### Arguments

  * The arguments are those of `covered/2`.

  ### Options

  * The options of `covered/2`.

  ### Returns

  * What `covered/2` returns as `{:ok, answer}`, the answer alone.
    The error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> busy = Tempo.IntervalSet.new!([~o"T09/T12", ~o"T11/T14", ~o"T13/T17"])
      iex> Tempo.IntervalSet.covered!(busy, at_least: 2)
      ~o"{T11/T12,T13/T14}"

  """
  @spec covered!(Tempo.t(), keyword()) :: Tempo.t()
  def covered!(set, options \\ []) do
    case covered(set, options) do
      {:ok, answer} -> answer
      {:error, exception} -> raise exception
    end
  end

  @doc """
  Whether a set covers every instant of a value.

  ### Arguments

  * `set` is a `t:Tempo.t/0` that has spans.

  * `value` is a `t:Tempo.t/0`.

  ### Returns

  * `true` when every instant of `value` is in a member of `set`, as
    `Tempo.within?/2` answers, and `false` when one is not.

  ### Examples

      iex> {:ok, set} = Tempo.IntervalSet.new([~o"2026-01", ~o"2026-03"])
      iex> Tempo.IntervalSet.covered?(set, ~o"2026-01-15")
      true
      iex> Tempo.IntervalSet.covered?(set, ~o"2026-02-15")
      false

  """
  @spec covered?(Tempo.t(), Tempo.t()) :: boolean()
  def covered?(set, value) do
    Tempo.within?(value, set)
  end

  @doc """
  Allen's relation of every member of one set to every member of another.

  ### Arguments

  * `a` and `b` are each a `t:Tempo.t/0` that has spans.

  ### Returns

  * `{:ok, rows}`, one row per member of `a`, each a list of the relations to
    the members of `b` in order.

  * `{:error, exception}` as for `Tempo.union/3`.

  ### Examples

      iex> Tempo.IntervalSet.relation_matrix(~o"{2026-01,2026-03}", ~o"{2026-02,2026-03}")
      {:ok, [[:meets, :precedes], [:met_by, :equals]]}

  """
  @spec relation_matrix(Tempo.t(), Tempo.t()) ::
          {:ok, [[Allen.relation()]]} | {:error, Exception.t()}
  def relation_matrix(a, b) do
    with {:ok, a, b} <- Operand.expressions(a, b),
         {:ok, _frame, pa, pb} <- Algebra.aligned(a, b, []) do
      {:ok,
       for(
         x <- pa,
         do: for(y <- pb, do: Allen.relation({x.start, x.stop}, {y.start, y.stop}))
       )}
    end
  end

  @doc """
  The members a function keeps.

  ### Arguments

  * `set` is a `t:Tempo.t/0`.

  * `fun` is given each member and answers whether to keep it.

  ### Returns

  * A `t:Tempo.t/0` of the `:all` form. A set whose members are read as
    they are asked for (a selection over a span with no end) is filtered as
    they are read, and has no last member either.

  ### Examples

      iex> {:ok, set} = Tempo.IntervalSet.new([~o"2026-01", ~o"2026-03"])
      iex> Tempo.IntervalSet.filter(set, &Tempo.before?(&1, ~o"2026-02"))
      ~o"{2026-01}"

      iex> {:ok, fifteenths} = Tempo.select(~o"2026-06-01/..", ~o"15D")
      iex> fifteenths
      ...> |> Tempo.IntervalSet.filter(&(Tempo.month(&1) == 12))
      ...> |> Enum.take(2)
      [~o"2026-12-15", ~o"2027-12-15"]

  """
  @spec filter(Tempo.t(), (Tempo.t() -> as_boolean(term()))) :: Tempo.t()
  def filter(%Tempo{form: {:all, members}} = set, fun)
      when is_function(fun, 1) and not is_list(members) do
    %{set | form: {:all, Stream.filter(members, fun)}}
  end

  def filter(%Tempo{} = set, fun) when is_function(fun, 1) do
    %{set | form: {:all, Enum.filter(members(set), fun)}}
  end

  def filter(set, fun) do
    refused!(set, fun)
  end

  @doc """
  A function applied to each member, giving its answers.

  ### Arguments

  * `set` is a `t:Tempo.t/0`.

  * `fun` is given each member.

  ### Returns

  * The list of the function's answers, in the members' order.

  * A stream of them for a set whose members are read as they are asked
    for, which may have no last member.

  ### Examples

      iex> {:ok, set} = Tempo.IntervalSet.new([~o"2026-01", ~o"2026-03"])
      iex> Tempo.IntervalSet.map(set, &Tempo.to_iso8601!/1)
      ["2026Y1M", "2026Y3M"]

      iex> {:ok, fifteenths} = Tempo.select(~o"2026-06-01/..", ~o"15D")
      iex> fifteenths
      ...> |> Tempo.IntervalSet.map(&Tempo.month/1)
      ...> |> Enum.take(3)
      [6, 7, 8]

  """
  @spec map(Tempo.t(), (Tempo.t() -> term())) :: [term()] | Enumerable.t()
  def map(%Tempo{form: {:all, members}}, fun) when is_function(fun, 1) and not is_list(members) do
    Stream.map(members, fun)
  end

  def map(%Tempo{} = set, fun) when is_function(fun, 1) do
    Enum.map(members(set), fun)
  end

  def map(set, fun) do
    refused!(set, fun)
  end

  # A function that answers a bare value raises what it is given wrongly.
  @spec refused!(term(), term()) :: no_return()
  defp refused!(%Tempo{}, fun) do
    raise(ArgumentError, "a function of one member is given, not #{inspect(fun)}")
  end

  defp refused!(other, _fun) do
    not_an_expression!(other)
  end

  @spec not_an_expression!(term()) :: no_return()
  defp not_an_expression!(other) do
    raise(ConversionError.exception(value: other, reason: :not_an_expression))
  end

  @doc """
  The spans of a set's members, lazily and in order: what the set covers,
  member by member.

  ### Arguments

  * `set` is a `t:Tempo.t/0`.

  ### Returns

  * An `Enumerable` of `t:Tempo.t/0` spans. An expression with no spans,
    or that is no expression, raises its error.

  ### Examples

      iex> {:ok, set} = Tempo.IntervalSet.new([~o"2026-01", ~o"2026-03"])
      iex> set
      ...> |> Tempo.IntervalSet.walk()
      ...> |> Enum.map(&Tempo.to_iso8601!/1)
      ["2026Y1M/2026Y1M", "2026Y3M/2026Y3M"]

  """
  @spec walk(Tempo.t()) :: Enumerable.t()
  def walk(%Tempo{} = set) do
    case Spans.spans(set) do
      {:ok, spans} -> spans
      {:error, exception} -> raise exception
    end
  end

  def walk(other) do
    not_an_expression!(other)
  end

  @doc """
  A set whose members are read from an enumerable as they are asked for, so
  a long or endless source is a set.

  ### Arguments

  * `enumerable` is an `Enumerable` of `t:Tempo.t/0`, in order of start.

  * `options` is a keyword list of options.

  ### Options

  * `:metadata` is the set's own metadata. The default is `%{}`.

  ### Returns

  * A `t:Tempo.t/0` of the `:all` form, whose members are read as they are
    asked for. A value that is no enumerable raises an `ArgumentError`.

  ### Examples

      iex> set = Tempo.IntervalSet.from_stream(Stream.map([~o"2026-01", ~o"2026-03"], & &1))
      iex> Enum.count(set)
      2

  """
  @spec from_stream(Enumerable.t(), keyword()) :: Tempo.t()
  def from_stream(enumerable, options \\ []) do
    Options.check!(options, [:metadata], "Tempo.IntervalSet.from_stream/2")

    if is_nil(Enumerable.impl_for(enumerable)) do
      raise ArgumentError, "a set is read from an enumerable, not #{inspect(enumerable)}"
    end

    %Tempo{form: {:all, enumerable}, metadata: Keyword.get(options, :metadata, %{})}
  end

  @doc """
  The members of a set, or of any expression: a singular expression is its
  own one member, and a plural one has the members `Enum` gives of it (a
  recurrence its occurrences; a set its members with what its exclusions
  cover taken out). One with no end, or with more members than the
  application's `:max_values_at_once`, raises a `Tempo.ConversionError`.

  ### Arguments

  * `expression` is a `t:Tempo.t/0`.

  ### Returns

  * The list of its members, each a `t:Tempo.t/0`. An expression with no
    end, one of too many members, or a value that is no expression raises a
    `Tempo.ConversionError`.

  ### Examples

      iex> Tempo.IntervalSet.members(~o"{2026-06,2026-08}")
      [~o"2026-06", ~o"2026-08"]

      iex> Tempo.IntervalSet.members(~o"2026-06")
      [~o"2026-06"]

      iex> Tempo.IntervalSet.members(~o"R2/2026-06-01/P1W")
      [~o"2026-06-01/2026-06-07", ~o"2026-06-08/2026-06-14"]

  """
  @spec members(Tempo.t()) :: [Tempo.t()]
  # A set with exclusions has its members with what they cover taken out (decision 105).
  def members(%Tempo{form: {:all, members}} = set) when is_list(members) do
    if Enum.any?(members, &match?({:except, _}, &1)) do
      plural_members(set)
    else
      members
    end
  end

  def members(%Tempo{form: {:all, members}} = set) do
    case Limit.take(members, set) do
      {:ok, taken} -> taken
      {:error, exception} -> raise exception
    end
  end

  def members(%Tempo{} = expression) do
    if Spans.singular?(expression) do
      [expression]
    else
      plural_members(expression)
    end
  end

  def members(other) do
    not_an_expression!(other)
  end

  defp plural_members(expression) do
    case taken_members(expression) do
      {:ok, taken} -> taken
      {:error, exception} -> raise exception
    end
  end

  defp taken_members(expression) do
    with {:ok, members} <- Spans.members(expression, []),
         do: Limit.take(members, expression)
  end

  @doc """
  How many members a set has.

  ### Arguments

  * `expression` is a `t:Tempo.t/0`.

  ### Returns

  * The number of its members, as `members/1` gives them, raising as it
    raises.

  ### Examples

      iex> Tempo.IntervalSet.count(~o"{2026-06,2026-08}")
      2

  """
  @spec count(Tempo.t()) :: non_neg_integer()
  def count(expression) do
    expression
    |> members()
    |> length()
  end

  @doc """
  The first member of a set. A recurrence with no end has a first
  occurrence, which is its first member.

  ### Arguments

  * `expression` is a `t:Tempo.t/0`.

  ### Returns

  * Its first member, a `t:Tempo.t/0`, or `nil` for an empty set. A
    recurrence counted back with no start, or a value that is no
    expression, raises a `Tempo.ConversionError`.

  ### Examples

      iex> Tempo.IntervalSet.first(~o"{2026-06,2026-08}")
      ~o"2026-06"

      iex> Tempo.IntervalSet.first(~o"R/2026-06-01/P1W")
      ~o"2026-06-01/2026-06-07"

  """
  @spec first(Tempo.t()) :: Tempo.t() | nil
  def first(%Tempo{form: {:all, members}} = set) when is_list(members) do
    set
    |> members()
    |> List.first()
  end

  def first(%Tempo{form: {:all, members}}) do
    members
    |> Enum.take(1)
    |> List.first()
  end

  def first(%Tempo{} = expression) do
    if Spans.singular?(expression) do
      expression
    else
      first_member(expression)
    end
  end

  def first(other) do
    not_an_expression!(other)
  end

  defp first_member(expression) do
    case Spans.members(expression, []) do
      {:ok, members} ->
        members
        |> Enum.take(1)
        |> List.first()

      {:error, exception} ->
        raise exception
    end
  end

  @doc """
  The last member of a set.

  ### Arguments

  * `expression` is a `t:Tempo.t/0`.

  ### Returns

  * Its last member, a `t:Tempo.t/0`, or `nil` for an empty set, raising
    as `members/1` raises.

  ### Examples

      iex> Tempo.IntervalSet.last(~o"{2026-06,2026-08}")
      ~o"2026-08"

  """
  @spec last(Tempo.t()) :: Tempo.t() | nil
  def last(expression) do
    expression
    |> members()
    |> List.last()
  end
end
