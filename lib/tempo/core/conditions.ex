defmodule Tempo.Conditions do
  @moduledoc false
  # Members of a set whose occurrences depend on the other members': a
  # bridge day kept only when the days around it are holidays, a holiday
  # moved to the next Monday when it falls on another, a holiday dropped
  # where another of its name starts the same day.
  #
  # A conditional member is a `%Tempo{}` of the `:when` form: its member,
  # and `keep: [at: offsets, falls_on: what]`, `move: [falls_on: what,
  # to_next: selector]` or `drop: [falls_on: what, matching: keys]`. `what`
  # is a map an other occurrence's metadata must hold, or an expression
  # whose spans are read instead. The set gives its
  # plain members' spans first, and the conditional members are judged
  # against those.

  alias Tempo.{Duration, Limit, Placed, Scale, Select, Spans}

  @doc "Whether a set member is conditional on the others."
  @spec conditional?(term()) :: boolean()
  def conditional?(%Tempo{form: {:when, _member, [{kind, _}]}})
      when kind in [:keep, :move, :drop] do
    true
  end

  def conditional?(_member) do
    false
  end

  @doc "The placed spans of conditional members, judged against the other members' placed spans."
  @spec resolve([Tempo.t()], [Placed.t()], keyword()) ::
          {:ok, [Placed.t()]} | {:error, Exception.t()}
  def resolve(conditionals, others, options) do
    with {:ok, unmoved} <- unmoved(conditionals, options) do
      conditionals
      |> Enum.with_index()
      |> Enum.reduce_while({:ok, []}, &resolved_beside(&1, &2, others, unmoved, options))
    end
  end

  # Each reads the plain members, and the other conditionals where they
  # stand before they are judged, never where one is moved, nor itself.
  defp resolved_beside({conditional, index}, {:ok, acc}, others, unmoved, options) do
    beside =
      others ++
        (unmoved
         |> List.delete_at(index)
         |> List.flatten())

    case resolved(conditional, beside, options) do
      {:ok, spans} -> {:cont, {:ok, acc ++ spans}}
      {:error, _} = error -> {:halt, error}
    end
  end

  defp unmoved(conditionals, options) do
    Enum.reduce_while(conditionals, {:ok, []}, fn conditional, {:ok, acc} ->
      case unmoved_spans(conditional, options) do
        {:ok, spans} -> {:cont, {:ok, acc ++ [spans]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp unmoved_spans(%Tempo{form: {:when, member, _}, metadata: metadata}, options) do
    with {:ok, spans} <- Spans.placed(member, options),
         {:ok, spans} <- Limit.take(spans, member),
         do: {:ok, Enum.map(spans, &beneath(&1, metadata))}
  end

  # The conditional member's metadata beneath each of its spans' own.
  defp beneath(%Placed{} = placed, metadata) do
    Placed.update_span(placed, &%{&1 | metadata: Map.merge(metadata, &1.metadata)})
  end

  defp resolved(
         %Tempo{form: {:when, member, [{kind, conditions}]}, metadata: metadata},
         others,
         options
       ) do
    with {:ok, spans} <- Spans.placed(member, options),
         {:ok, spans} <- Limit.take(spans, member),
         {:ok, falls_on} <- falls_on(conditions[:falls_on], others, options) do
      against = against(kind, falls_on, conditions)

      spans
      |> Enum.map(&beneath(&1, metadata))
      |> Enum.flat_map(&judged(kind, &1, conditions, against))
      |> then(&{:ok, &1})
    end
  end

  # What an occurrence is judged against: the extents of the occurrences it
  # may fall on, or for a drop their starts and the values they hold under
  # the `:matching` keys (decision 116).
  defp against(:drop, falls_on, conditions) do
    keys = matching(conditions)

    for %Placed{start: start, span: span} <- falls_on,
        is_integer(start),
        do: {start, Map.take(span.metadata, keys)}
  end

  defp against(_kind, falls_on, _conditions) do
    extents(falls_on)
  end

  defp matching(conditions) do
    Keyword.get(conditions, :matching, [])
  end

  # The occurrences an occurrence may fall on: the other occurrences whose
  # metadata holds the map, or the spans of the expression given.
  defp falls_on(%Tempo{} = expression, _others, options) do
    with {:ok, spans} <- Spans.placed(expression, options) do
      Limit.take(spans, expression)
    end
  end

  defp falls_on(%{} = wanted, others, _options) do
    {:ok, Enum.filter(others, &holds?(&1.span.metadata, wanted))}
  end

  defp falls_on(_none, _others, _options) do
    {:ok, []}
  end

  defp holds?(metadata, wanted) do
    Enum.all?(wanted, fn {key, value} -> Map.get(metadata, key) == value end)
  end

  defp extents(placed) do
    for %Placed{start: start, stop: stop} <- placed,
        is_integer(start),
        is_integer(stop),
        do: {start, stop}
  end

  # Kept when the span at each offset from the occurrence falls on one.
  defp judged(:keep, span, conditions, falls_on) do
    if Enum.all?(conditions[:at] || [], &offset_falls_on?(span, &1, falls_on)) do
      [span]
    else
      []
    end
  end

  # Moved, when it falls on one, to the first span the selector gives after it.
  defp judged(:move, %Placed{start: start, stop: stop, span: span} = placed, conditions, falls_on)
       when is_integer(start) and is_integer(stop) do
    if overlaps?({start, stop}, falls_on) do
      moved(span, stop, conditions[:to_next])
    else
      [placed]
    end
  end

  defp judged(:move, placed, _conditions, _falls_on) do
    [placed]
  end

  # Dropped where an occurrence it falls on starts when it starts, holding
  # the same values under the `:matching` keys: the same occurrence given
  # twice (decisions 114 and 116). A key neither holds is the same in both.
  defp judged(:drop, %Placed{start: start, span: span} = placed, conditions, starts)
       when is_integer(start) do
    values = Map.take(span.metadata, matching(conditions))

    if Enum.any?(starts, &match?({^start, ^values}, &1)) do
      []
    else
      [placed]
    end
  end

  defp judged(:drop, placed, _conditions, _falls_on) do
    [placed]
  end

  defp offset_falls_on?(
         %Placed{start: start, stop: stop, span: span},
         %Duration{} = offset,
         falls_on
       )
       when is_integer(start) and is_integer(stop) do
    moved_falls_on?(
      Spans.shifted(start, offset, Spans.frame_of(span), span),
      stop - start,
      falls_on
    )
  end

  defp offset_falls_on?(_open, _offset, _falls_on) do
    false
  end

  defp moved_falls_on?({:ok, start}, length, falls_on) do
    overlaps?({start, start + length}, falls_on)
  end

  defp moved_falls_on?({:error, _}, _length, _falls_on) do
    false
  end

  defp overlaps?(extent, extents) do
    Enum.any?(extents, &Scale.overlap?(extent, &1))
  end

  defp moved(%Tempo{form: {:span, from, _}} = span, stop, selector) do
    after_it = Spans.at_position(stop, from, :start, span.calendar, span.zone)
    period = %{span | form: {:span, after_it, %Duration{units: [year: 1]}}}

    case Select.select(period, selector) do
      {:ok, [first | _]} -> spans_of(first, span)
      _ -> []
    end
  end

  defp spans_of(value, span) do
    case Spans.placed(%{value | metadata: span.metadata}) do
      {:ok, spans} -> Enum.take(spans, 1)
      _ -> []
    end
  end
end
