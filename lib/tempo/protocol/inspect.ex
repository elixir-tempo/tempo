defimpl Inspect, for: Tempo do
  # An expression is shown as the sigil that reads it, its calendar and zone
  # in the suffix. A span of one period is shown as that period (decision
  # 115). One no text can hold, a conditional member or a set holding one,
  # is shown as the call that builds it (decision 128); anything else as its
  # struct.

  import Inspect.Algebra

  @conditions [keep: "keep_when", move: "move_when", drop: "drop_when"]

  def inspect(%Tempo{} = expression, options) do
    case Tempo.Writer.inspected(expression) do
      {:ok, text} -> "~o" <> Kernel.inspect(text)
      {:error, _} -> built(expression, options)
    end
  end

  # A member kept, moved or dropped by the other members of its set.
  defp built(%Tempo{form: {:when, member, [{kind, conditions}]}}, options)
       when kind in [:keep, :move, :drop] do
    call("Tempo.RecurrenceSet." <> @conditions[kind], [member | conditions], options)
  end

  # A rule read in a calendar other than its own (decision 40).
  defp built(%Tempo{form: {:when, rule, read_in: calendar}}, options) do
    call("Tempo.to_calendar!", [rule, calendar], options)
  end

  # A set holding a conditional member: its members, then what it leaves
  # out of them (decision 105). A set made unwritable some other way, by
  # hand, is shown as its struct.
  defp built(%Tempo{form: {:all, [_ | _] = members}} = set, options) do
    {excluded, kept} = Enum.split_with(members, &match?({:except, _}, &1))

    if Enum.any?(kept, &conditional?/1) do
      set_call(kept, excluded, options)
    else
      Inspect.Any.inspect(set, options)
    end
  end

  defp built(expression, options) do
    Inspect.Any.inspect(expression, options)
  end

  defp conditional?(%Tempo{form: {:when, _member, [{kind, _conditions}]}}) do
    kind in [:keep, :move, :drop, :read_in]
  end

  defp conditional?(_member) do
    false
  end

  defp set_call(kept, excluded, options) do
    arguments =
      case excluded do
        [] -> [kept]
        [_ | _] -> [kept, {:except, Enum.map(excluded, &elem(&1, 1))}]
      end

    call("Tempo.RecurrenceSet.new!", arguments, options)
  end

  defp call(function, arguments, options) do
    container_doc(function <> "(", arguments, ")", options, &argument/2, separator: ",")
  end

  defp argument({key, value}, options) when is_atom(key) do
    concat([Atom.to_string(key), ": ", to_doc(value, options)])
  end

  defp argument(value, options) do
    to_doc(value, options)
  end
end

defimpl Inspect, for: Tempo.Duration do
  def inspect(%Tempo.Duration{} = duration, options) do
    case Tempo.to_iso8601(duration) do
      {:ok, text} -> "~o" <> Kernel.inspect(text)
      {:error, _} -> Inspect.Any.inspect(duration, options)
    end
  end
end
