defmodule Tempo.RecurrenceSet do
  @moduledoc """
  A collection of rules whose occurrences form one set: a territory's
  public holidays, a calendar's events.

  A recurrence set is a `t:Tempo.t/0` of the `:all` form, so it goes where
  any expression goes: `Tempo.to_interval/2` gives its occurrences within a
  window, and the set operations take it as an operand. Its members are
  recurrences (`~o"R/../P1Y/FL12M25DN"`), intervals and values, each with
  the metadata its occurrences carry (a holiday's name), and other sets.

  A member may depend on the others. `keep_when/2` keeps a member's
  occurrences only where the days around them fall on other members'
  occurrences (a bridge day), `move_when/2` moves an occurrence that
  falls on one (to the next Monday, say), and `drop_when/2` drops an
  occurrence where another member's starts when it does (a holiday two
  rules give on the same day).

  """

  alias Tempo.ConversionError
  alias Tempo.IntervalSet
  alias Tempo.Options

  @doc """
  Builds a recurrence set from its members.

  ### Arguments

  * `members` is a list of `t:Tempo.t/0`: recurrences, intervals, values,
    sets, and the conditional members `keep_when/2`, `move_when/2` and
    `drop_when/2` build.

  * `options` is a keyword list of options.

  ### Options

  * `:metadata` is a map the set carries.

  ### Returns

  * `{:ok, set}`, a `t:Tempo.t/0` of the `:all` form.

  * `{:error, exception}` when the members are of several calendars, and
    `{:error, %Tempo.FrameError{}}` when a floating member is beside one in
    a zone or at a time shift.

  ### Examples

      iex> {:ok, holidays} = Tempo.RecurrenceSet.new([~o"R/2026-01-01/P1Y/FL12M25DN", ~o"R/2026-01-01/P1Y/FL1M1DN"])
      iex> {:ok, days} = Tempo.to_interval(holidays, within: ~o"2026")
      iex> Tempo.IntervalSet.map(days, &Tempo.month/1)
      [1, 12]

  """
  @spec new([Tempo.t()], keyword()) :: {:ok, Tempo.t()} | {:error, Exception.t()}
  def new(members, options \\ []) do
    IntervalSet.new(members, options)
  end

  @doc """
  `new/2`, returning the set or raising.

  ### Arguments

  * `members` and `options` are as for `new/2`.

  ### Options

  * The options of `new/2`.

  ### Returns

  * The set, a `t:Tempo.t/0`, or raises the error `new/2` returns.

  ### Examples

      iex> Tempo.RecurrenceSet.new!([~o"2026-12-25"])
      ...> |> Tempo.RecurrenceSet.members()
      ...> |> length()
      1

  """
  @spec new!([Tempo.t()], keyword()) :: Tempo.t()
  def new!(members, options \\ []) do
    IntervalSet.new!(members, options)
  end

  @doc """
  The members of a recurrence set, as they were given.

  ### Arguments

  * `set` is a recurrence set, or a rule on its own, a `t:Tempo.t/0`.

  ### Returns

  * The list of its members, each a `t:Tempo.t/0`; a rule on its own is
    its one member. A value that is no expression raises a
    `Tempo.ConversionError`.

  ### Examples

      iex> Tempo.RecurrenceSet.members(Tempo.RecurrenceSet.new!([~o"2026-12-25", ~o"2026-01-01"]))
      [~o"2026-12-25", ~o"2026-01-01"]

  """
  @spec members(Tempo.t()) :: [Tempo.t()]
  def members(%Tempo{form: {:all, _members}} = set) do
    IntervalSet.members(set)
  end

  # A rule on its own is a set of one rule.
  def members(%Tempo{} = rule) do
    [rule]
  end

  def members(other) do
    raise(ConversionError.exception(value: other, reason: :not_an_expression))
  end

  @doc """
  The set with the members a function is truthy for.

  ### Arguments

  * `set` is a recurrence set, a `t:Tempo.t/0`.

  * `fun` is given each member.

  ### Returns

  * The set of the members `fun` is truthy for, as `Tempo.IntervalSet.filter/2`
    gives it.

  ### Examples

      iex> set = Tempo.RecurrenceSet.new!([Tempo.put_metadata(~o"2026-12-25", %{type: :public}), ~o"2026-01-01"])
      iex> set
      ...> |> Tempo.RecurrenceSet.filter(&(Tempo.metadata(&1)[:type] == :public))
      ...> |> Tempo.RecurrenceSet.members()
      ...> |> length()
      1

  """
  @spec filter(Tempo.t(), (Tempo.t() -> as_boolean(term()))) :: Tempo.t()
  def filter(set, fun) do
    IntervalSet.filter(set, fun)
  end

  @doc """
  A member whose occurrences are kept only when the spans at given offsets
  from each fall on other members' occurrences: a bridge day between two
  holidays.

  ### Arguments

  * `member` is a `t:Tempo.t/0`: a recurrence, an interval or a value.

  * `options` is a keyword list of options.

  ### Options

  * `:at` is a list of `t:Tempo.Duration.t/0` offsets from an occurrence's
    start (`~o"-P1D"` is the day before); every one must fall on an
    occurrence. Required.

  * `:falls_on` is a map another member's occurrence must hold in its
    metadata (`%{type: :public}`), or a `t:Tempo.t/0` whose spans are read
    instead. Required.

  * `:metadata` is a map every occurrence of the member carries.

  ### Returns

  * A `t:Tempo.t/0` of the `:when` form, for a set to hold.

  ### Examples

      iex> bridge = Tempo.RecurrenceSet.keep_when(~o"2026-09-22", at: [~o"-P1D", ~o"P1D"], falls_on: %{type: :public})
      iex> {:ok, holidays} =
      ...>   Tempo.RecurrenceSet.new([
      ...>     Tempo.put_metadata(~o"2026-09-21", %{type: :public}),
      ...>     Tempo.put_metadata(~o"2026-09-23", %{type: :public}),
      ...>     bridge
      ...>   ])
      iex> {:ok, days} = Tempo.to_interval(holidays)
      iex> Tempo.IntervalSet.map(days, &Tempo.day/1)
      [21, 22, 23]

  """
  @spec keep_when(Tempo.t(), keyword()) :: Tempo.t()
  def keep_when(%Tempo{} = member, options) when is_list(options) do
    Options.check!(options, [:at, :falls_on, :metadata], "Tempo.RecurrenceSet.keep_when/2")
    conditional(member, [keep: Keyword.take(options, [:at, :falls_on])], options)
  end

  def keep_when(member, options) do
    refused!(member, options)
  end

  @doc """
  A member whose occurrence is moved when it falls on another member's
  occurrence: a holiday that gives way to another and is observed on the
  next Thursday.

  ### Arguments

  * `member` is a `t:Tempo.t/0`: a recurrence, an interval or a value.

  * `options` is a keyword list of options.

  ### Options

  * `:falls_on` is as for `keep_when/2`. Required.

  * `:to_next` is a selector for `Tempo.select/3` (`~o"1K"`, Monday): the
    occurrence moves to the first span it gives after the occurrence.
    Required.

  * `:metadata` is a map every occurrence of the member carries.

  ### Returns

  * A `t:Tempo.t/0` of the `:when` form, for a set to hold.

  ### Examples

      iex> moved = Tempo.RecurrenceSet.move_when(~o"2026-04-09", falls_on: %{type: :observance}, to_next: ~o"4K")
      iex> {:ok, holidays} = Tempo.RecurrenceSet.new([Tempo.put_metadata(~o"2026-04-09", %{type: :observance}), moved])
      iex> {:ok, days} = Tempo.to_interval(holidays)
      iex> Tempo.IntervalSet.map(days, &Tempo.day/1)
      [9, 16]

  """
  @spec move_when(Tempo.t(), keyword()) :: Tempo.t()
  def move_when(%Tempo{} = member, options) when is_list(options) do
    Options.check!(options, [:falls_on, :to_next, :metadata], "Tempo.RecurrenceSet.move_when/2")
    conditional(member, [move: Keyword.take(options, [:falls_on, :to_next])], options)
  end

  def move_when(member, options) do
    refused!(member, options)
  end

  @doc """
  A member whose occurrence is dropped where another member's occurrence
  starts when it does: a holiday given by two rules, kept once.

  With `:matching`, only an occurrence that holds the same values under
  the keys given is the same occurrence: a substitute day falls on a
  holiday's own day of its name and is kept, where `matching:
  [:substitute]` tells them apart.

  ### Arguments

  * `member` is a `t:Tempo.t/0`: a recurrence, an interval, a value or a set.

  * `options` is a keyword list of options.

  ### Options

  * `:falls_on` is as for `keep_when/2`, a map another member's occurrence
    must hold in its metadata or a `t:Tempo.t/0` whose spans are read
    instead. An occurrence of the member is dropped where one of these starts
    at its start, and every other occurrence is given as the member gives
    it. Required.

  * `:matching` is a list of metadata keys. An occurrence is dropped only
    where the one that starts at its start holds the same value under each
    key, a key that neither holds being the same in both. The member's
    occurrences hold its own metadata and the `:metadata` given here. The
    default, `[]`, drops wherever one starts.

  * `:metadata` is a map every occurrence of the member carries.

  ### Returns

  * A `t:Tempo.t/0` of the `:when` form, for a set to hold.

  ### Examples

      iex> anzac_day = Tempo.put_metadata(~o"2026-04-25", %{name: "Anzac Day"})
      iex> observed = Tempo.RecurrenceSet.drop_when(~o"{2026-04-25,2026-04-27}", falls_on: anzac_day)
      iex> {:ok, holidays} = Tempo.RecurrenceSet.new([anzac_day, observed])
      iex> {:ok, days} = Tempo.to_interval(holidays)
      iex> Tempo.IntervalSet.map(days, &Tempo.day/1)
      [25, 27]

      iex> second_day = Tempo.put_metadata(~o"2023-01-23", %{name: "Chinese New Year"})
      iex> substitute = Tempo.put_metadata(~o"2023-01-23", %{name: "Chinese New Year", substitute: true})
      iex> kept = Tempo.RecurrenceSet.drop_when(substitute, falls_on: second_day, matching: [:substitute])
      iex> {:ok, holidays} = Tempo.RecurrenceSet.new([second_day, kept])
      iex> {:ok, days} = Tempo.to_interval(holidays)
      iex> Tempo.IntervalSet.map(days, &Tempo.metadata/1)
      [%{name: "Chinese New Year"}, %{name: "Chinese New Year", substitute: true}]

  """
  @spec drop_when(Tempo.t(), keyword()) :: Tempo.t()
  def drop_when(%Tempo{} = member, options) when is_list(options) do
    Options.check!(options, [:falls_on, :matching, :metadata], "Tempo.RecurrenceSet.drop_when/2")
    matching!(Keyword.get(options, :matching, []))
    conditional(member, [drop: Keyword.take(options, [:falls_on, :matching])], options)
  end

  def drop_when(member, options) do
    refused!(member, options)
  end

  # The keys of `:matching` are a list, of any terms a metadata map is keyed by.
  defp matching!(keys) when is_list(keys) do
    :ok
  end

  defp matching!(keys) do
    raise(ArgumentError, ":matching is a list of metadata keys, not #{inspect(keys)}")
  end

  # A member and its options, wrongly given, raise what is wrong, as the
  # functions that answer a bare value do (decision 39).
  @spec refused!(term(), term()) :: no_return()
  defp refused!(%Tempo{}, options) do
    raise(ArgumentError, "options are a keyword list, not #{inspect(options)}")
  end

  defp refused!(member, _options) do
    raise(ConversionError.exception(value: member, reason: :not_an_expression))
  end

  # A condition on a member that is itself conditional reads the other
  # members of a set only through an expression: a metadata map in the inner
  # condition would see none of them (decision 114).
  defp conditional(member, conditions, options) do
    if reads_by_metadata?(member) do
      raise(
        ArgumentError,
        "a condition on a conditional member needs the inner condition's :falls_on " <>
          "to be an expression, not a metadata map"
      )
    end

    %Tempo{
      form: {:when, member, conditions},
      calendar: member.calendar,
      zone: member.zone,
      metadata: Keyword.get(options, :metadata, %{})
    }
  end

  defp reads_by_metadata?(%Tempo{form: {:when, member, [{kind, conditions}]}})
       when kind in [:keep, :move, :drop] do
    by_metadata?(conditions[:falls_on]) or reads_by_metadata?(member)
  end

  defp reads_by_metadata?(%Tempo{form: {:when, member, _conditions}}) do
    reads_by_metadata?(member)
  end

  defp reads_by_metadata?(_member) do
    false
  end

  defp by_metadata?(%Tempo{}) do
    false
  end

  defp by_metadata?(falls_on) do
    is_map(falls_on)
  end
end
