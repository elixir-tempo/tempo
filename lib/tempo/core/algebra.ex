defmodule Tempo.Algebra do
  @moduledoc false

  # The set operations as one sweep over positions (section 7.2 of the plan).
  #
  # An operand is read as its spans (`Tempo.Spans`), each placed on the frame
  # as two positions; two operands must lie on one frame (law 4), a value with
  # no year being placed on each period of the `:within` window first and a
  # recurrence with no end bounded by it. Every instant-level operation is the
  # one sweep over the operands' edges with a different question of how many
  # members of each cover a point; a result begins where the answer turns true
  # and ends where it turns false, so a result's ends are always operands'
  # ends and are written as those operands wrote them, in the first operand's
  # calendar and zone. The member-preserving companions ask of each member of
  # the first whether any point of it is covered by the second. A span on a
  # cycle that runs through the cycle's end is cut into two for the sweep and
  # joined after it.

  alias Tempo.ConversionError
  alias Tempo.FrameError
  alias Tempo.Limit
  alias Tempo.Placed
  alias Tempo.Scale
  alias Tempo.Spans
  alias Tempo.Unit

  @typedoc """
  A span placed on a frame: its two positions, the written span they came
  from, and the value it is the whole of as written, or nil (decision 126).
  """
  @type positioned :: %{
          start: integer(),
          stop: integer(),
          span: Tempo.t(),
          written: Tempo.t() | nil,
          side: :a | :b
        }

  @typedoc "A result of the sweep: its positions, the operand ends it opened and closed at, and the members covering it."
  @type result :: %{
          start: integer(),
          stop: integer(),
          opened: {Tempo.t(), :from | :to, Tempo.t() | nil},
          closed: {Tempo.t(), :from | :to, Tempo.t() | nil},
          a: Tempo.t() | nil,
          b: Tempo.t() | nil
        }

  @type frame :: %{
          frame: Scale.frame(),
          calendar: module(),
          zone: Tempo.Zone.t() | nil,
          length: integer() | nil
        }

  # ── Operands ──────────────────────────────────────────────────────────

  @doc """
  Two expressions as positioned spans on one frame, with the frame: the first
  operand's calendar and zone, and the cycle's length on a cycle. A value with
  no year beside one with a year is placed by the `:within` window, and a
  recurrence with no end is bounded by it or by the other operand.
  """
  @spec aligned(Tempo.t(), Tempo.t(), keyword()) ::
          {:ok, frame(), [positioned()], [positioned()]} | {:error, Exception.t()}
  def aligned(a, b, options) do
    with :ok <- operable(a, b),
         {:ok, pa} <- operand(a, b, :a, options),
         {:ok, pb} <- operand(b, a, :b, options),
         {:ok, frame} <- one_frame(a, b, pa, pb, options) do
      {:ok, frame, cut(pa, frame), cut(pb, frame)}
    end
  end

  @doc "One expression as positioned spans, with its frame."
  @spec positioned(Tempo.t(), keyword()) ::
          {:ok, frame(), [positioned()]} | {:error, Exception.t()}
  def positioned(a, options) do
    with :ok <- operable(a, a),
         {:ok, pa} <- operand(a, nil, :a, options),
         {:ok, frame} <- frame_of(placed(a, options[:within]), a) do
      {:ok, frame, cut(pa, frame)}
    end
  end

  defp operable(a, b) do
    Enum.find_value([a, b], :ok, fn
      %Tempo.Duration{} = duration ->
        {:error, ConversionError.exception(value: duration, reason: :bare_duration)}

      %Tempo{form: {:one, _}} = one ->
        {:error, ConversionError.exception(value: one, reason: :one_of)}

      %Tempo{} ->
        nil

      other ->
        {:error, ConversionError.exception(value: other, reason: :not_an_expression)}
    end)
  end

  # The spans of an operand, each with its positions. A value with no year is
  # placed by the window; a recurrence with no end is bounded by the window or
  # by the other operand's whole stretch.
  defp operand(expression, other, side, options) do
    expression
    |> window_for(other, options)
    |> spans_within(expression, side)
  end

  # An empty window, or the stretch of an operand with no spans, holds none:
  # a recurrence with no end beside an empty set is cut to nothing.
  defp spans_within(%Tempo{form: {:all, []}}, _expression, _side) do
    {:ok, []}
  end

  defp spans_within(window, expression, side) do
    with {:ok, spans} <-
           Spans.placed(
             expression,
             if window do
               [within: window]
             else
               []
             end
           ),
         {:ok, spans} <- bounded(spans, expression),
         {:ok, positioned} <- placed_spans(spans, side) do
      {:ok, Enum.sort_by(positioned, &{&1.start, &1.stop})}
    end
  end

  # The spans as the sweep takes them, at the places they came with; a
  # span with an open end has no place in a sweep.
  defp placed_spans(spans, side) do
    spans
    |> Enum.reduce_while({:ok, []}, fn placed, {:ok, acc} ->
      if Placed.bounded?(placed) do
        {:cont, {:ok, [positioned_at(placed, side) | acc]}}
      else
        {:halt, {:error, ConversionError.exception(value: placed.span, reason: :open)}}
      end
    end)
    |> in_order()
  end

  defp positioned_at(%Placed{start: start, stop: stop, span: span, written: written}, side) do
    %{start: start, stop: stop, span: span, written: written, side: side}
  end

  defp in_order({:ok, reversed}) do
    {:ok, Enum.reverse(reversed)}
  end

  defp in_order(error) do
    error
  end

  # An operand with no end, a recurrence or a set read from a stream, is
  # bounded by the window or by the other operand's whole stretch.
  defp window_for(expression, other, options) do
    if endless?(expression) do
      options[:within] || stretch_of(other)
    else
      options[:within]
    end
  end

  # The stretch an operand covers, from its first span's start to its last
  # span's end: a set of appointments bounds a set of holidays by the days
  # from the first appointment to the last.
  defp stretch_of(%Tempo{form: {:all, members}} = set) when is_list(members) do
    case Spans.spans(set, []) do
      {:ok, spans} -> stretch_between(Enum.to_list(spans), set)
      {:error, _} -> set
    end
  end

  defp stretch_of(other) do
    other
  end

  defp stretch_between([%Tempo{form: {:span, from, _}} | _] = spans, set) do
    %Tempo{form: {:span, _, to}} = List.last(spans)
    %{set | form: {:span, from, to}}
  end

  defp stretch_between(_none, set) do
    set
  end

  defp bounded(spans, expression) do
    Limit.take(spans, expression)
  end

  defp anchored?(%Tempo{} = expression) do
    not match?({:cycle, _}, Spans.frame(expression))
  end

  # What an expression is once placed by a window, if it is: under the
  # window's one value, or else on each of the window's periods, as its spans
  # are (`Spans.placed/2`), which puts it on the window's line.
  defp placed(%Tempo{} = expression, %Tempo{} = window) do
    expression =
      expression
      |> dated_members()
      |> Spans.beside(window)

    if anchored?(expression) do
      expression
    else
      expression
      |> Spans.placed_in(window)
      |> on_the_line_of(window)
    end
  end

  defp placed(expression, _window) do
    expression
  end

  # A set of times of day and dates is on the line its dates are on: the
  # window places the times, and the dates have their own place.
  defp dated_members(%Tempo{form: {:all, [_ | _] = members}} = set) do
    case Enum.filter(members, &dated_member?/1) do
      [] -> set
      dated -> %{set | form: {:all, dated}}
    end
  end

  defp dated_members(expression) do
    expression
  end

  defp dated_member?(%Tempo{} = member) do
    anchored?(member) and not placeless_member?(member)
  end

  defp dated_member?(_exclusion_or_duration) do
    false
  end

  defp on_the_line_of(placed, window) do
    if anchored?(placed) or not anchored?(window) do
      placed
    else
      window
    end
  end

  # An operand with no spans has no frame of its own, and takes the other's.
  defp one_frame(_a, b, [], [_ | _], options) do
    one_frame(b, b, [], [], options)
  end

  defp one_frame(a, _b, [_ | _], [], options) do
    one_frame(a, a, [], [], options)
  end

  defp one_frame(a, b, _pa, _pb, options) do
    frames_agree(a, b, options)
  end

  # Each operand is placed as its spans are: by the window, or one with no
  # end by the other operand's stretch.
  defp frames_agree(a, b, options) do
    a_placed = placed(a, window_for(a, b, options))
    b_placed = placed(b, window_for(b, a, options))
    agree(a, b, a_placed, b_placed)
  end

  # A rule with no start, or a set of such rules, has the frame of what it
  # is beside: the years of the other operand are its years.
  defp agree(a, b, a_placed, b_placed) do
    cond do
      placeless?(b_placed) and not placeless?(a_placed) -> frame_of(a_placed, a)
      placeless?(a_placed) and not placeless?(b_placed) -> frame_of(b_placed, b)
      true -> frames_of(a, b, framed(a_placed), framed(b_placed))
    end
  end

  # A set's frame is that of its members with a place of their own: those
  # with no start are placed by what they are beside.
  defp framed(%Tempo{form: {:all, [_ | _] = members}} = set) do
    case Enum.reject(members, &placeless_member?/1) do
      [] -> set
      placed -> %{set | form: {:all, placed}}
    end
  end

  defp framed(expression) do
    expression
  end

  # One written in a zone is on that zone's clock, and has its place there.
  defp placeless?(%Tempo{form: {:every, %Tempo{form: {:span, :open, _}}, _, _}} = rule) do
    Spans.frame(rule) != :utc
  end

  defp placeless?(%Tempo{form: {:all, [_ | _] = members}}) do
    Enum.all?(members, &placeless_member?/1)
  end

  defp placeless?(_expression) do
    false
  end

  defp placeless_member?(%Tempo{form: {:when, member, _conditions}}) do
    placeless?(member)
  end

  defp placeless_member?(member) do
    placeless?(member)
  end

  defp frames_of(a, b, a_placed, b_placed) do
    case {Spans.frame(a_placed), Spans.frame(b_placed)} do
      {{:cycle, u}, {:cycle, u}} -> frame_of(a_placed, a)
      {{:cycle, _}, {:cycle, _}} -> {:error, FrameError.exception(a: a, b: b, reason: :cycles)}
      {{:cycle, _}, _} -> {:error, FrameError.exception(a: a, b: b, reason: :needs_a_year)}
      {_, {:cycle, _}} -> {:error, FrameError.exception(a: a, b: b, reason: :needs_a_year)}
      {same, same} -> frame_of(a_placed, a)
      {_, _} -> {:error, FrameError.exception(a: a, b: b, reason: :floating_and_zoned)}
    end
  end

  # What a window places is in the window's zone where it has none of its own.
  defp frame_of(placed, original) do
    frame = Spans.frame(placed)

    length =
      case frame do
        {:cycle, coarsest} ->
          case Scale.cycle_length(coarsest, original.calendar) do
            {:ok, length} -> length
            {:error, _} -> nil
          end

        _ ->
          nil
      end

    {:ok,
     %{
       frame: frame,
       calendar: original.calendar,
       zone: original.zone || placed.zone,
       length: length
     }}
  end

  # On a cycle a span that runs through the cycle's end is two for the sweep,
  # and one of more than a turn is all of the cycle, once.
  defp cut(positioned, %{length: nil}) do
    positioned
  end

  defp cut(positioned, %{length: length}) do
    Enum.flat_map(positioned, fn
      %{start: start, stop: stop} = p when stop > length ->
        [
          Map.put(%{p | stop: length}, :half, :first),
          Map.put(%{p | start: 0, stop: min(stop - length, start)}, :half, :second)
        ]

      p ->
        [p]
    end)
    |> Enum.sort_by(&{&1.start, &1.stop})
  end

  # ── Operands with no end ──────────────────────────────────────────────

  @doc "Whether an expression has no last span: a recurrence with no end, or a set read from a stream."
  @spec endless?(term()) :: boolean()
  def endless?(%Tempo{form: {:every, first, :infinity, _rule}}) do
    not closed_domain?(first)
  end

  # A set with a member that has no end has none: a territory's holidays,
  # rules that recur for ever.
  def endless?(%Tempo{form: {:all, members}}) when is_list(members) do
    Enum.any?(members, &endless_member?/1)
  end

  # A member with conditions, or a rule read in another calendar, ends where
  # its member does.
  def endless?(%Tempo{form: {:when, member, _conditions}}) do
    endless?(member)
  end

  def endless?(%Tempo{} = expression) do
    Spans.lazy?(expression)
  end

  def endless?(_other) do
    false
  end

  # A rule whose domain is years with a last (`R/{2015Y}/P1Y/F…`,
  # `{2020Y..2024Y}`) ends with them.
  defp closed_domain?(%Tempo{form: {:span, %Tempo{} = domain, _cadence}}) do
    closed?(domain)
  end

  defp closed_domain?(_first) do
    false
  end

  defp closed?(%Tempo{form: {:all, [_ | _] = members}}) do
    Enum.all?(members, &closed_member?/1)
  end

  defp closed?(%Tempo{form: {:when, inner, years: _filter}}) do
    closed?(inner)
  end

  defp closed?(_domain) do
    false
  end

  defp closed_member?({:except, _member}) do
    true
  end

  defp closed_member?(%Tempo{form: {:value, _units}}) do
    true
  end

  defp closed_member?(%Tempo{form: {:span, %Tempo{}, %Tempo{}}}) do
    true
  end

  defp closed_member?(_open) do
    false
  end

  defp endless_member?(%Tempo{form: {:when, member, _conditions}}) do
    endless_member?(member)
  end

  defp endless_member?(%Tempo{} = member) do
    endless?(member)
  end

  defp endless_member?(_exclusion) do
    false
  end

  @doc """
  The options of an operation with the window an operand with no year is
  placed in when none is given: the other operand's stretch, for an
  intersection, and for a difference from an operand with a year, whose
  answers lie within that operand.
  """
  @spec with_placing_window(atom(), term(), term(), keyword()) :: keyword()
  def with_placing_window(operation, a, b, options) do
    if Keyword.has_key?(options, :within) do
      options
    else
      placing_window(operation, a, b, options)
    end
  end

  defp placing_window(:intersection, a, b, options) do
    cond do
      places?(a, b) -> Keyword.put(options, :within, stretch_of(a))
      places?(b, a) -> Keyword.put(options, :within, stretch_of(b))
      true -> options
    end
  end

  defp placing_window(:difference, a, b, options) do
    if places?(a, b) do
      Keyword.put(options, :within, stretch_of(a))
    else
      options
    end
  end

  defp placing_window(_operation, _a, _b, options) do
    options
  end

  # Whether one operand places the other: it has a year and an end, and the
  # other has no year and is no rule (a rule with no end is bounded by the
  # other operand's stretch already).
  defp places?(%Tempo{} = dated, %Tempo{} = undated) do
    anchored?(dated) and not endless?(dated) and not anchored?(undated) and not endless?(undated)
  end

  defp places?(_dated, _undated) do
    false
  end

  @doc """
  How an operation is answered where an operand has no end and no window is
  given. A result is as bounded as the operation makes it: where it lies
  within a bounded operand (an intersection, and a difference from a bounded
  first operand) it is `:bounded`, and the operand with no end is taken
  within the other by `aligned/3`. Where it does not (a union, a symmetric
  difference, a difference from an operand with no end) the two operands
  are given as streams of positioned spans in the order of time, with their
  frame, for a result that has no end either. Of two operands with no end
  only the union is answered so: any other operation on them is an error,
  since two that never meet, or one that covers the other from some day on,
  are searched for ever for a result that is not there.
  """
  @spec streamed(atom(), Tempo.t(), Tempo.t(), keyword()) ::
          :bounded
          | {:ok, frame(), Enumerable.t(), Enumerable.t()}
          | {:error, Exception.t()}
  def streamed(operation, a, b, options) do
    with :ok <- operable(a, b) do
      if options[:within] do
        :bounded
      else
        by_ends(operation, endless?(a), endless?(b), a, b)
      end
    end
  end

  defp by_ends(_operation, false, false, _a, _b) do
    :bounded
  end

  # Two operands with no end are searched for ever where no result is come
  # to: two that never meet, or one that covers the other from some day on.
  # Only their union has a next member whatever they are.
  defp by_ends(operation, true, true, a, _b) when operation != :union do
    {:error, ConversionError.exception(value: a, reason: :unbounded)}
  end

  defp by_ends(:intersection, _a_endless?, _b_endless?, _a, _b) do
    :bounded
  end

  defp by_ends(:difference, false, true, _a, _b) do
    :bounded
  end

  defp by_ends(_operation, _a_endless?, _b_endless?, a, b) do
    with {:ok, frame} <- frames_agree(a, b, []),
         {:ok, in_a} <- spans_in_order(a, :a),
         {:ok, in_b} <- spans_in_order(b, :b) do
      on_a_line(frame, in_a, in_b)
    end
  end

  # A cycle has an end to run through, and its operands are swept whole.
  defp on_a_line(%{length: nil} = frame, in_a, in_b) do
    {:ok, frame, in_a, in_b}
  end

  defp on_a_line(_cycle, _in_a, _in_b) do
    :bounded
  end

  # An operand's positioned spans in the order of time: a stream of them for
  # an operand with no end, whose spans come in that order, and the sorted
  # list for one that has an end.
  defp spans_in_order(expression, side) do
    if endless?(expression) do
      with {:ok, spans} <- Spans.placed(expression, []),
           do: {:ok, Stream.map(spans, &positioned!(&1, side))}
    else
      operand(expression, nil, side, [])
    end
  end

  defp positioned!(%Placed{span: span} = placed, side) do
    if Placed.bounded?(placed) do
      positioned_at(placed, side)
    else
      raise(ConversionError.exception(value: span, reason: :open))
    end
  end

  # ── One set ───────────────────────────────────────────────────────────

  @doc """
  Members gathered into one set (law 5: one expression, one calendar, one
  zone). Each is brought to the set's calendar, the first member's unless one
  is given. Where a member is in a named zone the set is in one, the first
  named unless one is given, and each zoned member is moved to it; members
  that carry only shifts keep them. A member with no zone beside a zoned one
  is an error, or with `floating: :place` is read on the set's clock, as an
  event with no zone is in a calendar that has one. With `sorted: true` the
  members are put in order once they are in one frame.
  """
  @spec gathered([Tempo.t()], keyword()) :: {:ok, Tempo.t()} | {:error, Exception.t()}
  def gathered(members, options)

  def gathered([], options) do
    {:ok,
     %Tempo{
       form: {:all, []},
       calendar: options[:calendar] || Tempo.Calendar.default(),
       zone: options[:zone],
       metadata: options[:metadata] || %{}
     }}
  end

  def gathered([first | _] = members, options) do
    calendar = options[:calendar] || first.calendar
    zone = options[:zone] || named_zone(members) || placing_zone(members, options[:floating])

    zoned = Enum.find(members, &(Spans.frame(&1) == :utc))
    floating = {options[:floating], zoned}

    with :ok <- one_line(members, zone),
         {:ok, members} <- each_member(members, &in_calendar(&1, calendar)),
         {:ok, members} <- each_member(members, &in_zone(&1, zone, floating)) do
      {:ok,
       %Tempo{
         form: {:all, in_order(members, options[:sorted])},
         calendar: calendar,
         zone: zone,
         metadata: options[:metadata] || %{}
       }}
    end
  end

  # Members brought to no zone keep their own: they must lie on one line.
  defp one_line(members, nil) do
    Spans.one_line(members)
  end

  defp one_line(_members, _zone) do
    :ok
  end

  # Members are sorted once they share a frame to be ordered on.
  defp in_order(members, true) do
    Enum.sort(members, Tempo)
  end

  defp in_order(members, _as_given) do
    members
  end

  defp named_zone(members) do
    Enum.find_value(members, fn
      %Tempo{zone: %Tempo.Zone{name: name} = zone} when is_binary(name) -> zone
      _ -> nil
    end)
  end

  # Members with shifts alone keep them, unless a member with no zone is to
  # be placed beside them: then all are read on UTC's clock.
  defp placing_zone(members, :place) do
    frames = Enum.map(members, &Spans.frame/1)

    if :utc in frames and :floating in frames do
      %Tempo.Zone{name: "Etc/UTC"}
    else
      nil
    end
  end

  defp placing_zone(_members, _floating) do
    nil
  end

  defp in_calendar(%Tempo{calendar: calendar} = member, calendar) do
    {:ok, member}
  end

  defp in_calendar(%Tempo{} = member, calendar) do
    Tempo.to_calendar(member, calendar)
  end

  defp in_zone(member, nil, _floating) do
    {:ok, member}
  end

  defp in_zone(%Tempo{zone: zone} = member, zone, _floating) do
    {:ok, member}
  end

  defp in_zone(%Tempo{} = member, %Tempo.Zone{name: name}, {floating, zoned}) do
    case {Spans.frame(member), floating} do
      {:utc, _} ->
        Tempo.shift_zone(member, name)

      {:floating, :place} ->
        Tempo.in_zone(member, name)

      {:floating, _} ->
        {:error, FrameError.exception(a: zoned, b: member, reason: :floating_and_zoned)}

      {_cycle, _} ->
        {:ok, member}
    end
  end

  @doc """
  A member brought to a frame's calendar and zone, for a set whose members
  are come to one at a time: what `gathered/2` does for each member of a
  list. A member that cannot be brought there raises its error.
  """
  @spec brought!(Tempo.t(), %{
          :calendar => module(),
          :zone => Tempo.Zone.t() | nil,
          optional(atom()) => term()
        }) :: Tempo.t()
  def brought!(%Tempo{} = member, %{calendar: calendar, zone: zone}) do
    with {:ok, member} <- in_calendar(member, calendar) do
      in_zone(member, zone, {nil, member})
    end
    |> brought_or_raise()
  end

  defp brought_or_raise({:ok, member}) do
    member
  end

  defp brought_or_raise({:error, exception}) do
    raise(exception)
  end

  defp each_member(members, fun) do
    members
    |> Enum.reduce_while({:ok, []}, fn member, {:ok, done} ->
      case fun.(member) do
        {:ok, member} -> {:cont, {:ok, [member | done]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> reversed()
  end

  defp reversed({:ok, members}) do
    {:ok, Enum.reverse(members)}
  end

  defp reversed(error) do
    error
  end

  @doc "Every point in both operands."
  @spec intersection([positioned()], [positioned()], frame()) :: [result()]
  def intersection(a, b, frame) do
    sweep(a, b, frame, fn da, db -> da > 0 and db > 0 end, :by_member)
  end

  @doc "Every point in the first operand and not the second."
  @spec difference([positioned()], [positioned()], frame()) :: [result()]
  def difference(a, b, frame) do
    sweep(a, b, frame, fn da, db -> da > 0 and db == 0 end, :by_member)
  end

  @doc "Every point in exactly one operand."
  @spec symmetric_difference([positioned()], [positioned()], frame()) :: [result()]
  def symmetric_difference(a, b, frame) do
    sweep(a, b, frame, fn da, db -> da > 0 != db > 0 end, :by_member)
  end

  @doc "Every point covered by at least so many members of one operand."
  @spec covered([positioned()], pos_integer(), frame()) :: [result()]
  def covered(a, at_least, frame) do
    sweep(a, [], frame, fn da, _db -> da >= at_least end, :joined)
  end

  @doc "Positioned spans with the second half of a cut cycle span left out: one entry per member."
  @spec whole([positioned()]) :: [positioned()]
  def whole(positioned) do
    Enum.reject(positioned, &(Map.get(&1, :half) == :second))
  end

  @doc """
  The spans of positioned members sorted by position, each once. Equal
  members lie at the same position, so only the members at one position are
  compared: `Enum.uniq/1` over them all hashes every member whole, which was
  a quarter of a union's time.
  """
  @spec distinct([positioned()]) :: [Tempo.t()]
  def distinct(sorted) do
    sorted
    |> Enum.chunk_by(&{&1.start, &1.stop})
    |> Enum.flat_map(&distinct_at_one_position/1)
  end

  defp distinct_at_one_position([only]) do
    [Placed.member(only)]
  end

  defp distinct_at_one_position(several) do
    several
    |> Enum.map(&Placed.member/1)
    |> Enum.uniq()
  end

  @doc """
  The members of the first operand some point of which is in the second. A
  member cut in two at a cycle's end is judged by both halves.
  """
  @spec members_overlapping([positioned()], [positioned()]) :: [positioned()]
  def members_overlapping(a, b) do
    overlapping = spans_where(a, fn m -> Enum.any?(b, &overlapping?(m, &1)) end)
    Enum.filter(a, &MapSet.member?(overlapping, &1.span))
  end

  @doc """
  The members of the first operand no point of which is in the second. A
  member cut in two at a cycle's end is judged by both halves.
  """
  @spec members_outside([positioned()], [positioned()]) :: [positioned()]
  def members_outside(a, b) do
    overlapping = spans_where(a, fn m -> Enum.any?(b, &overlapping?(m, &1)) end)
    Enum.reject(a, &MapSet.member?(overlapping, &1.span))
  end

  @doc """
  The members of the first operand every point of which is in the second:
  each lies within the time the second covers, its members that meet or
  overlap joined. A member cut in two at a cycle's end is kept where both
  halves are.
  """
  @spec members_within([positioned()], [positioned()]) :: [positioned()]
  def members_within(a, b) do
    covered = joined_positions(b)

    partly_outside = spans_where(a, fn m -> not Enum.any?(covered, &inside?(m, &1)) end)
    Enum.reject(a, &MapSet.member?(partly_outside, &1.span))
  end

  # The spans of the members some piece of which meets a test: a member cut
  # at a cycle's end is two pieces of one span.
  defp spans_where(positioned, test?) do
    positioned
    |> Enum.filter(test?)
    |> MapSet.new(& &1.span)
  end

  defp overlapping?(x, y) do
    Scale.overlap?({x.start, x.stop}, {y.start, y.stop})
  end

  defp inside?(member, {start, stop}) do
    member.start >= start and member.stop <= stop
  end

  # The positions a list of positioned spans covers, those that meet or
  # overlap joined, in order.
  defp joined_positions(positioned) do
    positioned
    |> Enum.map(&{&1.start, &1.stop})
    |> Enum.sort()
    |> Enum.reduce([], &joined_onto/2)
    |> Enum.reverse()
  end

  defp joined_onto({start, stop}, [{last_start, last_stop} | rest]) when start <= last_stop do
    [{last_start, max(stop, last_stop)} | rest]
  end

  defp joined_onto(position, joined) do
    [position | joined]
  end

  # The one sweep: the operands' edges position by position, every close and
  # open at a position applied before the point after it is judged, with the
  # members of each side covering it. A result is credited, on each side, to
  # the member covering its start that opened last. By member, it ends where
  # that member ends and the result goes on, so each keeps its own metadata
  # (decision 42); joined, it runs on, as the time covered does.
  defp sweep(a, b, frame, keep?, runs) do
    (edges(a, :a) ++ edges(b, :b))
    |> Enum.group_by(fn {position, _, _, _} -> position end)
    |> Enum.sort_by(fn {position, _} -> position end)
    |> Enum.reduce({[], %{a: [], b: []}, nil}, fn {position, edges}, {out, covering, open} ->
      covering =
        Enum.reduce(edges, covering, fn {_, kind, side, p}, acc -> step(acc, kind, side, p) end)

      now = keep?.(length(covering.a), length(covering.b))

      case {open, now} do
        {nil, true} ->
          opened = %{
            start: position,
            opened: edge_model(edges, :open),
            openers: edge_models(edges, :open),
            opened_at_cut: at_cut?(edges, :open),
            a: List.first(covering.a),
            b: List.first(covering.b)
          }

          {out, covering, opened}

        {%{} = open, false} ->
          closed = %{
            stop: position,
            closed: edge_model(edges, :close),
            closers: edge_models(edges, :close),
            closed_at_cut: at_cut?(edges, :close)
          }

          {[Map.merge(open, closed) | out], covering, nil}

        {%{} = open, true} when runs == :by_member ->
          {out, open} = recredited(out, open, covering, position, edges)
          {out, covering, open}

        _ ->
          {out, covering, open}
      end
    end)
    |> elem(0)
    |> Enum.reverse()
    |> joined(frame)
  end

  # A result whose member has ended while the result goes on is closed there,
  # and the rest credited to the members covering it now.
  defp recredited(out, open, covering, position, edges) do
    if member_ended?(open, covering) do
      closed =
        Map.merge(open, %{
          stop: position,
          closed: edge_model(edges, :close),
          closers: edge_models(edges, :close)
        })

      reopened = %{
        start: position,
        opened: edge_model(edges, :open),
        openers: edge_models(edges, :open),
        a: List.first(covering.a),
        b: List.first(covering.b)
      }

      {[closed | out], reopened}
    else
      {out, open}
    end
  end

  defp member_ended?(open, covering) do
    (not is_nil(open.a) and open.a not in covering.a) or
      (not is_nil(open.b) and open.b not in covering.b)
  end

  # ── The sweep, one result at a time ───────────────────────────────────

  @doc """
  The results of an operation over two operands given in the order of time,
  as a stream: the one sweep, taking each operand's next span as it is come
  to, for operands with no end. `:difference` and `:symmetric_difference`
  are swept; a result is given when it closes.
  """
  @spec swept(:difference | :symmetric_difference, Enumerable.t(), Enumerable.t()) ::
          Enumerable.t()
  def swept(operation, in_a, in_b) do
    keep? = kept(operation)

    Stream.resource(
      fn ->
        %{a: cursor(in_a), b: cursor(in_b), active: [], covering: %{a: [], b: []}, open: nil}
      end,
      &next_result(&1, keep?),
      &closed/1
    )
  end

  defp kept(:difference) do
    fn in_a, in_b -> in_a > 0 and in_b == 0 end
  end

  defp kept(:symmetric_difference) do
    fn in_a, in_b -> in_a > 0 != in_b > 0 end
  end

  @doc """
  The members of two operands given in the order of time, as one stream in
  that order; a member both hold, or one holds twice, is given once.
  """
  @spec merged(Enumerable.t(), Enumerable.t()) :: Enumerable.t()
  def merged(in_a, in_b) do
    fn -> %{a: cursor(in_a), b: cursor(in_b)} end
    |> Stream.resource(&next_member/1, &closed/1)
    |> Stream.transform({nil, []}, &once_at_its_place/2)
  end

  # Members that begin and end together are next to one another; of those,
  # one that is the same as one given before is not given again.
  defp once_at_its_place(%{start: start, stop: stop, span: span} = member, {{start, stop}, given}) do
    if span in given do
      {[], {{start, stop}, given}}
    else
      {[member], {{start, stop}, [span | given]}}
    end
  end

  defp once_at_its_place(%{start: start, stop: stop, span: span} = member, _elsewhere) do
    {[member], {{start, stop}, [span]}}
  end

  defp next_member(%{a: nil, b: nil} = state) do
    {:halt, state}
  end

  defp next_member(%{a: {member, _}, b: nil} = state) do
    {[member], advanced(state, :a)}
  end

  defp next_member(%{a: nil, b: {member, _}} = state) do
    {[member], advanced(state, :b)}
  end

  defp next_member(%{a: {from_a, _}, b: {from_b, _}} = state) do
    if {from_a.start, from_a.stop} <= {from_b.start, from_b.stop} do
      {[from_a], advanced(state, :a)}
    else
      {[from_b], advanced(state, :b)}
    end
  end

  # The next position an edge stands at, the edges there applied, and the
  # result that closes there if one does.
  defp next_result(state, keep?) do
    case next_position(state) do
      nil -> {:halt, state}
      position -> at_position(state, position, keep?)
    end
  end

  defp next_position(%{a: a, b: b, active: active}) do
    [head_start(a), head_start(b) | Enum.map(active, & &1.stop)]
    |> Enum.reject(&is_nil/1)
    |> Enum.min(fn -> nil end)
  end

  defp head_start(nil) do
    nil
  end

  defp head_start({member, _continuation}) do
    member.start
  end

  # The closes at a position are applied and judged before its opens are,
  # so a result ends where the members covering it end, and a member that
  # begins there begins another. A sweep of operands that have an end joins
  # two such results into one span; here the join is not made, since members
  # that abut for ever (the weeks of a weekly rule) would be one span that
  # never closes.
  defp at_position(state, position, keep?) do
    {closing, active} = Enum.split_with(state.active, &(&1.stop == position))
    closes = for p <- closing, do: {position, :close, p.side, p}
    {ended, state} = edges_applied(%{state | active: active}, closes, keep?, position)

    {opening_a, state} = opening(state, :a, position, [])
    {opening_b, state} = opening(state, :b, position, [])
    opens = for p <- opening_a ++ opening_b, do: {position, :open, p.side, p}
    state = %{state | active: state.active ++ opening_a ++ opening_b}
    {ended_by_an_open, state} = edges_applied(state, opens, keep?, position)

    {ended ++ ended_by_an_open, state}
  end

  defp edges_applied(state, [], _keep?, _position) do
    {[], state}
  end

  defp edges_applied(state, edges, keep?, position) do
    covering =
      Enum.reduce(edges, state.covering, fn {_, kind, side, p}, acc ->
        step(acc, kind, side, p)
      end)

    state = %{state | covering: covering}
    turned(state, keep?.(length(covering.a), length(covering.b)), position, edges)
  end

  defp turned(%{open: nil} = state, true, position, edges) do
    opened = %{
      start: position,
      opened: edge_model(edges, :open),
      openers: edge_models(edges, :open),
      a: List.first(state.covering.a),
      b: List.first(state.covering.b)
    }

    {[], %{state | open: opened}}
  end

  # A result opened by a position's closes and closed by its opens has no
  # length, and is none.
  defp turned(%{open: %{start: position}} = state, false, position, _edges) do
    {[], %{state | open: nil}}
  end

  defp turned(%{open: %{} = open} = state, false, position, edges) do
    result =
      Map.merge(open, %{
        stop: position,
        closed: edge_model(edges, :close),
        closers: edge_models(edges, :close)
      })

    {[result], %{state | open: nil}}
  end

  defp turned(state, _as_before, _position, _edges) do
    {[], state}
  end

  # The spans of a side that begin at a position, taken from its stream.
  defp opening(state, side, position, taken) do
    case Map.fetch!(state, side) do
      {%{start: ^position} = member, _continuation} ->
        opening(advanced(state, side), side, position, [member | taken])

      _later_or_none ->
        {Enum.reverse(taken), state}
    end
  end

  # A stream held at its next member: the member and the rest, or nil at
  # its end. A stream that ends with a member (one taken to a count) gives
  # it as it halts, with no rest.
  defp cursor(enumerable) do
    advance(&Enumerable.reduce(enumerable, &1, fn member, _ -> {:suspend, member} end))
  end

  defp advance(:done) do
    nil
  end

  defp advance(continuation) do
    case continuation.({:cont, nil}) do
      {:suspended, member, continuation} -> {member, continuation}
      {:halted, %{start: _} = last} -> {last, :done}
      {_done_or_halted, _} -> nil
    end
  end

  defp advanced(state, side) do
    {_member, continuation} = Map.fetch!(state, side)
    Map.put(state, side, advance(continuation))
  end

  defp closed(state) do
    for {_member, continuation} <- [state.a, state.b],
        is_function(continuation),
        do: continuation.({:halt, nil})

    :ok
  end

  # The operand end a result's end is written as: a member's start where one
  # opens there, else a member's end; the reverse for a result's end.
  defp edge_model(edges, preferred) do
    {_, kind, _, p} = Enum.find(edges, hd(edges), fn {_, kind, _, _} -> kind == preferred end)
    {p.span, end_kind(kind), Map.get(p, :written)}
  end

  # The models of every edge of a kind at a position: a result opened or
  # closed there by several members is the whole of any one of them.
  defp edge_models(edges, kind) do
    for {_, ^kind, _, p} <- edges do
      {p.span, end_kind(kind), Map.get(p, :written)}
    end
  end

  # An operand's edges, on the side its argument stands.
  defp edges(positioned, side) do
    Enum.flat_map(positioned, fn p ->
      [{p.start, :open, side, p}, {p.stop, :close, side, p}]
    end)
  end

  defp step(covering, :open, side, p) do
    Map.update!(covering, side, &[p.span | &1])
  end

  defp step(covering, :close, side, p) do
    Map.update!(covering, side, &List.delete(&1, p.span))
  end

  # An edge that opens a member is that member's start; one that closes it is its end.
  defp end_kind(:open) do
    :from
  end

  defp end_kind(:close) do
    :to
  end

  # Whether an edge of a kind at a position is where `cut/2` cut a span at
  # the cycle's end: the close of its first half or the open of its second.
  defp at_cut?(edges, :close) do
    Enum.any?(edges, fn {_, kind, _, p} -> kind == :close and Map.get(p, :half) == :first end)
  end

  defp at_cut?(edges, :open) do
    Enum.any?(edges, fn {_, kind, _, p} -> kind == :open and Map.get(p, :half) == :second end)
  end

  # On a cycle a result closed where a span was cut at the cycle's end and
  # one opened where it was cut are one span through the end. Two results
  # that only meet there, Sunday's and Monday's, stay two.
  defp joined(results, %{length: nil}) do
    results
  end

  defp joined(results, %{length: length}) do
    first = Enum.find(results, &(&1.start == 0 and Map.get(&1, :opened_at_cut, false)))
    last = Enum.find(results, &(&1.stop == length and Map.get(&1, :closed_at_cut, false)))

    case {first, last} do
      {%{} = first, %{} = last} when first != last ->
        wrapped = %{
          last
          | stop: first.stop + length,
            closed: first.closed,
            closers: Map.get(first, :closers, [])
        }

        (results -- [first, last]) ++ [wrapped]

      _ ->
        results
    end
  end

  # ── A value with a list, narrowed ─────────────────────────────────────

  @doc """
  A result whose members are each a whole entry of one operand's value with
  a list, as that value with its list narrowed to them: the week less Friday
  and Saturday is `{1..4,7}K`, not five days (decision 129). Where no
  operand holds them so, members that are values alike in all but one unit
  are one value with a list in it: June and August of 2026 are `2026Y{6,8}M`
  (decision 134). Nil when the members are neither.
  """
  @spec narrowed([Tempo.t()], [Tempo.t()]) :: Tempo.t() | nil
  def narrowed([_ | _] = members, operands) do
    Enum.find_value(operands, &narrowed_to(members, &1)) || gathered(members)
  end

  def narrowed(_members, _operands) do
    nil
  end

  defp narrowed_to(members, %Tempo{form: {:value, units}} = value) do
    case listed_unit(units) do
      {:ok, unit, entries} -> narrowed_entries(members, value, unit, entries)
      :none -> nil
    end
  end

  defp narrowed_to(_members, _operand) do
    nil
  end

  # The one unit of a value held as a list, and its entries; none for a
  # value with no list, or a list in more than one unit.
  defp listed_unit(units) do
    case Enum.filter(units, fn {_unit, held} -> is_list(held) end) do
      [{unit, held}] -> entries_of(unit, held)
      _none_or_several -> :none
    end
  end

  defp entries_of(unit, held) do
    entries = Enum.flat_map(held, &entry_numbers/1)

    if Enum.all?(entries, &is_integer/1) do
      {:ok, unit, entries}
    else
      :none
    end
  end

  defp entry_numbers(%Range{} = range) do
    Enum.to_list(range)
  end

  defp entry_numbers(entry) do
    [entry]
  end

  defp narrowed_entries(members, value, unit, entries) do
    numbers = Enum.map(members, &entry_number(&1, value, unit))
    metadata = Enum.uniq(Enum.map(members, & &1.metadata))

    case {Enum.all?(numbers, &(&1 in entries)), metadata} do
      {true, [metadata]} -> narrowed_value(value, unit, entries, numbers, metadata)
      _not_entries -> nil
    end
  end

  # The number a member holds where the value holds its list, when it is
  # the value at that one number; nil otherwise.
  defp entry_number(%Tempo{form: {:value, member_units}} = member, value, unit) do
    held = Keyword.get(member_units, unit)

    if is_integer(held) and alike?(member, value) and
         Keyword.delete(member_units, unit) == Keyword.delete(elem(value.form, 1), unit) do
      held
    end
  end

  defp entry_number(_member, _value, _unit) do
    nil
  end

  defp alike?(member, value) do
    {member.calendar, member.zone, member.shift, member.qualifications} ==
      {value.calendar, value.zone, value.shift, value.qualifications}
  end

  # Two or more plain values, alike in their units, calendar, zone, shift,
  # qualifications and metadata, that differ in one unit whose numbers rise
  # in the members' order, are the first with that unit's list.
  defp gathered([%Tempo{form: {:value, units}} = first, _ | _] = members) do
    keys = Keyword.keys(units)

    if Enum.all?(members, &like?(&1, first, keys)) do
      gathered_in(members, first, differing(members, keys))
    end
  end

  defp gathered(_members) do
    nil
  end

  defp like?(%Tempo{form: {:value, units}} = member, first, keys) do
    Keyword.keys(units) == keys and Unit.plain?(units) and Unit.concrete?(units) and
      alike?(member, first) and member.metadata == first.metadata
  end

  defp like?(_member, _first, _keys) do
    false
  end

  defp differing(members, keys) do
    Enum.filter(keys, &varies?(members, &1))
  end

  defp varies?(members, key) do
    members
    |> Enum.map(&unit_of(&1, key))
    |> Enum.uniq()
    |> several?()
  end

  defp several?([_, _ | _]) do
    true
  end

  defp several?(_one) do
    false
  end

  defp gathered_in(members, %Tempo{form: {:value, units}} = first, [unit]) do
    numbers = Enum.map(members, &unit_of(&1, unit))

    if is_integer(hd(numbers)) and rising?(numbers) do
      %{first | form: {:value, List.keyreplace(units, unit, 0, {unit, Unit.runs(numbers)})}}
    end
  end

  defp gathered_in(_members, _first, _differing) do
    nil
  end

  defp unit_of(%Tempo{form: {:value, units}}, unit) do
    Keyword.fetch!(units, unit)
  end

  defp rising?(numbers) do
    numbers
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.all?(fn [a, b] -> a < b end)
  end

  # Every entry kept is the value as written.
  defp narrowed_value(value, unit, entries, numbers, metadata) do
    kept = Enum.filter(entries, &(&1 in numbers))

    if kept == entries do
      %{value | metadata: metadata}
    else
      {:value, units} = value.form
      units = List.keyreplace(units, unit, 0, {unit, Unit.runs(kept)})
      %{value | form: {:value, units}, metadata: metadata}
    end
  end

  # ── Writing results ───────────────────────────────────────────────────

  @doc """
  A result as a written span in a calendar and zone: each end written as the
  operand end that stands there wrote it, at its resolution, and the metadata
  the `:metadata` option names (`:first`, the default, the first operand's
  member covering the result; `:second`; `:merge`; or a function of the two).
  """
  @spec written(result(), frame(), keyword()) :: Tempo.t()
  def written(%{opened: opened, closed: closed} = result, frame, options) do
    metadata = metadata(result, Keyword.get(options, :metadata, :first))
    openers = Map.get(result, :openers, [opened])
    closers = Map.get(result, :closers, [closed])
    as_written(whole_member(openers, closers, frame), result, frame, metadata)
  end

  # A result that is one value's whole span, opened at its start and closed
  # at its end on the result's own frame, is that value as it was written
  # (decision 126); any other is written as a span. Where several members
  # open or close a result, any one opened and closed there is it.
  defp whole_member(openers, closers, frame) do
    Enum.find_value(openers, fn opener ->
      Enum.find_value(closers, &whole_of(opener, &1, frame))
    end)
  end

  defp whole_of(
         {span, :from, %Tempo{calendar: calendar, zone: zone} = value},
         {span, :to, value},
         %{calendar: calendar, zone: zone}
       ) do
    value
  end

  defp whole_of(_opener, _closer, _frame) do
    nil
  end

  defp as_written(%Tempo{} = value, _result, _frame, metadata) do
    %{value | metadata: metadata}
  end

  defp as_written(
         nil,
         %{start: start, stop: stop, opened: opened, closed: closed},
         frame,
         metadata
       ) do
    {from, to} =
      Spans.written_evenly({start, stop}, model(opened), model(closed), fn position,
                                                                           model,
                                                                           kind ->
        Spans.at_position(position, model, kind, frame.calendar, frame.zone)
      end)

    %Tempo{
      form: {:span, from, to},
      calendar: frame.calendar,
      zone: frame.zone,
      metadata: metadata
    }
  end

  # The operand end at a position: a span's from or to, itself a value.
  defp model({%Tempo{form: {:span, from, to}}, which, _written}) do
    case {which, from, to} do
      {:from, %Tempo{} = value, _} -> value
      {:to, _, %Tempo{} = value} -> value
      {_, %Tempo{} = value, _} -> value
      {_, _, %Tempo{} = value} -> value
    end
  end

  defp model({%Tempo{form: {:value, _}} = value, _which, _written}) do
    value
  end

  defp metadata(%{a: a, b: b}, :first) do
    member_metadata(a) || member_metadata(b) || %{}
  end

  defp metadata(%{a: a, b: b}, :second) do
    member_metadata(b) || member_metadata(a) || %{}
  end

  defp metadata(%{a: a, b: b}, :merge) do
    Map.merge(member_metadata(a) || %{}, member_metadata(b) || %{})
  end

  defp metadata(%{a: a, b: b}, fun) when is_function(fun, 2) do
    fun.(member_metadata(a) || %{}, member_metadata(b) || %{})
  end

  defp member_metadata(nil) do
    nil
  end

  defp member_metadata(%Tempo{metadata: metadata}) do
    metadata
  end

  # ── Predicates on covered time ────────────────────────────────────────

  @doc """
  Whether an everyday predicate holds between two operands on their covered
  time: `:within` when nothing of the first lies outside the second,
  `:overlaps` when something lies in both, `:before` when the first ends no
  later than the second begins, `:adjacent` when the two meet, `:equal` when
  they cover the same points.
  """
  @spec holds?(atom(), [positioned()], [positioned()], frame()) :: boolean()
  def holds?(:within, a, b, frame) do
    Enum.empty?(difference(a, b, frame))
  end

  def holds?(:contains, a, b, frame) do
    holds?(:within, b, a, frame)
  end

  def holds?(:overlaps, a, b, frame) do
    match?([_ | _], intersection(a, b, frame))
  end

  def holds?(:disjoint, a, b, frame) do
    not holds?(:overlaps, a, b, frame)
  end

  def holds?(:equal, a, b, frame) do
    extents(covered(a, 1, frame)) == extents(covered(b, 1, frame))
  end

  def holds?(:before, [_ | _] = a, [_ | _] = b, _frame) do
    last_stop(a) <= first_start(b)
  end

  def holds?(:before, _a, _b, _frame) do
    false
  end

  def holds?(:after, a, b, frame) do
    holds?(:before, b, a, frame)
  end

  def holds?(:adjacent, a, b, frame) do
    ca = extents(covered(a, 1, frame))
    cb = extents(covered(b, 1, frame))

    match?([_ | _], ca) and match?([_ | _], cb) and
      (elem(List.last(ca), 1) == elem(hd(cb), 0) or elem(List.last(cb), 1) == elem(hd(ca), 0))
  end

  @doc """
  What a predicate answers where an operand has no end and no window is
  given, without its being searched for: `{:ok, answer}` where the answer
  follows from the ends (what has no end is within nothing that has one,
  equals it never and is before it never; it is after it, or meets it,
  where it begins at or after the other's end), `:compare` where the answer
  lies within the operand that has an end and `holds?/4` gives it with the
  other taken there, and an error for two operands with no end.
  """
  @spec decided(atom(), Tempo.t(), Tempo.t(), keyword()) ::
          {:ok, boolean()} | :compare | {:error, Exception.t()}
  def decided(predicate, a, b, options) do
    with :ok <- operable(a, b) do
      if options[:within] do
        :compare
      else
        by_end(predicate, endless?(a), endless?(b), a, b)
      end
    end
  end

  defp by_end(_predicate, false, false, _a, _b) do
    :compare
  end

  defp by_end(_predicate, true, true, a, _b) do
    {:error, ConversionError.exception(value: a, reason: :unbounded)}
  end

  defp by_end(predicate, true, false, _a, _b) when predicate in [:within, :equal, :before] do
    {:ok, false}
  end

  defp by_end(predicate, false, true, _a, _b) when predicate in [:contains, :equal, :after] do
    {:ok, false}
  end

  defp by_end(:after, true, false, a, b) do
    begins_after(a, b, &>=/2)
  end

  defp by_end(:before, false, true, a, b) do
    begins_after(b, a, &>=/2)
  end

  defp by_end(:adjacent, true, false, a, b) do
    begins_after(a, b, &==/2)
  end

  defp by_end(:adjacent, false, true, a, b) do
    begins_after(b, a, &==/2)
  end

  defp by_end(_predicate, _a_endless?, _b_endless?, _a, _b) do
    :compare
  end

  # Whether what has no end begins where what has one ends, or after it.
  defp begins_after(endless, ended, compare) do
    with {:ok, _frame} <- frames_agree(endless, ended, []),
         {:ok, positioned} <- operand(ended, nil, :a, []),
         {:ok, spans} <- Spans.placed(endless, []) do
      {:ok, begins?(Enum.at(spans, 0), positioned, compare)}
    end
  end

  defp begins?(nil, _positioned, _compare) do
    false
  end

  defp begins?(_first, [], _compare) do
    false
  end

  defp begins?(%Placed{} = first, positioned, compare) do
    compare.(positioned!(first, :b).start, last_stop(positioned))
  end

  defp extents(results) do
    Enum.map(results, &{&1.start, &1.stop})
  end

  defp last_stop(positioned) do
    positioned
    |> Enum.map(& &1.stop)
    |> Enum.max()
  end

  defp first_start(positioned) do
    positioned
    |> Enum.map(& &1.start)
    |> Enum.min()
  end

  @doc "The one extent of a singular operand, or the reason it has several or none."
  @spec single([positioned()], Tempo.t(), Tempo.t()) ::
          {:ok, {integer(), integer()}} | {:error, Exception.t()}
  def single([%{start: start, stop: stop}], _a, _b) do
    {:ok, {start, stop}}
  end

  def single(_several, a, b) do
    {:error, FrameError.exception(a: a, b: b, reason: :several)}
  end
end
