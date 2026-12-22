defmodule Tempo.Explain do
  @moduledoc """
  A description of an expression in prose: what it is, the time it covers,
  the frame it is in and what walking it gives.

  `Tempo.explain/1` joins the lines; `lines/1` gives them one by one for a
  caller that styles them.

  """

  alias Tempo.Children
  alias Tempo.{Duration, Format, Parts, Spans, Unit}

  @weekdays ~w(Monday Tuesday Wednesday Thursday Friday Saturday Sunday)

  @doc """
  The lines that describe an expression.

  ### Arguments

  * `expression` is a `t:Tempo.t/0` or a `t:Tempo.Duration.t/0`; anything
    else is described as a value Tempo does not know.

  ### Returns

  * A list of strings, the first saying what the expression is.

  ### Examples

      iex> Tempo.Explain.lines(~o"2026-06-15")
      [
        "A value written to the day: Jun 15, 2026.",
        "It covers 2026Y6M15D through 2026Y6M15D.",
        "It is floating: a reading of a clock in no zone.",
        "Walking it gives its hours."
      ]

  """
  @spec lines(term()) :: [String.t()]
  def lines(%Duration{} = duration) do
    ["A duration, a length of time with no place on the time line: #{words(duration)}."]
  end

  def lines(%Tempo{form: {kind, [%Duration{} | _] = members}}) when kind in [:all, :one] do
    [
      "A set of #{length(members)} durations: lengths of time, with no place on the time line."
    ]
  end

  def lines(%Tempo{form: {kind, members}} = set)
      when kind in [:all, :one] and not is_list(members) do
    [
      "A set whose members are read as they are asked for: it may have no last member.",
      "A `:within` window bounds it.",
      frame(set)
    ]
  end

  def lines(%Tempo{} = expression) do
    [
      what(expression),
      covers(expression),
      calendar(expression),
      frame(expression),
      qualified(expression),
      walk(expression)
    ]
    |> List.flatten()
    |> Enum.reject(&is_nil/1)
  end

  def lines(other) do
    ["#{inspect(other)} is not a value Tempo knows."]
  end

  # ── What it is ────────────────────────────────────────────────────────

  defp what(%Tempo{form: {:value, units}} = value) do
    cond do
      Keyword.has_key?(units, :selection) ->
        "A selection: the values its rule picks in the period before it#{worded(value)}."

      Unit.concrete?(units) ->
        "A value written to the #{unit_name(Parts.resolution(value))}#{worded(value)}."

      masked?(units) ->
        "A value with unspecified digits, some one of the values they allow, written to the #{unit_name(Parts.resolution(value))}#{worded(value)}."

      true ->
        "A value that names several, written to the #{unit_name(Parts.resolution(value))}#{worded(value)}."
    end
  end

  defp what(%Tempo{form: {:span, :open, :open}}) do
    "An interval open at both ends: all of time."
  end

  defp what(%Tempo{form: {:span, :open, _}}) do
    "An interval with an open start."
  end

  defp what(%Tempo{form: {:span, _, :open}}) do
    "An interval with an open end."
  end

  defp what(%Tempo{form: {:span, _, _}} = span) do
    "An interval#{worded(span)}."
  end

  defp what(%Tempo{form: {:every, first, bound, rule}}) do
    "A recurrence#{bound_words(bound)}#{rule_words(rule, first)}."
  end

  defp what(%Tempo{form: {:all, members}}) do
    excluded = Enum.count(members, &match?({:except, _}, &1))

    "A set of #{members_words(length(members) - excluded)}, all of which it names#{less(excluded)}."
  end

  defp what(%Tempo{form: {:one, members}}) do
    "A choice of #{length(members)} alternatives, one of which is meant."
  end

  defp what(%Tempo{form: {:when, _, _}}) do
    "A member of a set whose occurrences depend on the other members'."
  end

  defp members_words(1) do
    "one member"
  end

  defp members_words(count) do
    "#{count} members"
  end

  # What a set's exclusions take out of its members.
  defp less(0) do
    ""
  end

  defp less(1) do
    ", less what one exclusion covers"
  end

  defp less(count) do
    ", less what #{count} exclusions cover"
  end

  # What a rule selects in each repeat, part by part as it is written.
  defp rule_words(nil, _first) do
    ""
  end

  # A rule that selects nothing keeps its start's place in each repeat.
  defp rule_words([selection: [], window: %Duration{} = length], first) do
    ". It repeats every#{String.replace_prefix(cadence_words(first), " of", "")}, each lasting #{words(length)}"
  end

  defp rule_words(rule, %Tempo{calendar: calendar} = first) do
    ". In each repeat#{cadence_words(first)} it selects #{parts_words(rule, calendar)}"
  end

  defp cadence_words(%Tempo{form: {:span, _, %Duration{} = cadence}}) do
    " of #{words(cadence)}"
  end

  defp cadence_words(%Tempo{form: {:span, %Duration{} = cadence, _}}) do
    " of #{words(cadence)}"
  end

  defp cadence_words(_first) do
    ""
  end

  defp parts_words(parts, calendar) do
    Enum.map_join(parts, ", ", &part_words(&1, calendar))
  end

  # A day of the week is numbered from the day the calendar's weeks begin on
  # (decision 80), and named as the day it is.
  defp part_words({:day_of_week, held}, calendar) do
    held_words(held, &weekday_named(&1, calendar))
  end

  defp part_words({:instance, held}, _calendar) do
    "the #{held_words(held, &nth/1)} of them"
  end

  defp part_words({:event, {name, _}}, _calendar) do
    "the day of #{name}"
  end

  defp part_words({:skip, :forward}, _calendar) do
    "a day or a month the year lacks taken as the next there is"
  end

  defp part_words({:skip, :backward}, _calendar) do
    "a day or a month the year lacks taken as the last before it"
  end

  defp part_words({:roll, convention}, _calendar) do
    "each rolled to a weekday (#{String.replace(Atom.to_string(convention), "_", " ")})"
  end

  defp part_words({:selection, parts}, calendar) do
    "(#{parts_words(parts, calendar)})"
  end

  defp part_words({:all, each}, calendar) do
    "all of " <> Enum.map_join(each, " and ", &"(#{parts_words(&1, calendar)})")
  end

  defp part_words({:window, %Duration{} = length}, _calendar) do
    "a window of #{Tempo.to_iso8601!(length)}"
  end

  defp part_words({:day_of_year, held}, _calendar) do
    "day #{held_words(held, &counted/1)} of the year"
  end

  defp part_words({unit, n}, _calendar) when is_integer(n) and n < 0 do
    "#{counted(n)} #{unit_name(unit)}"
  end

  defp part_words({unit, held}, _calendar) do
    "#{unit_name(unit)} #{held_words(held, &counted/1)}"
  end

  # What a part holds, in words: one value, or a list of values and ranges.
  defp held_words(held, word) when is_list(held) do
    held
    |> Enum.map(&run_words(&1, word))
    |> listed()
  end

  defp held_words(held, word) do
    run_words(held, word)
  end

  defp run_words(%Range{first: first, last: last}, word) do
    "#{word.(first)} to #{word.(last)}"
  end

  defp run_words(value, word) do
    word.(value)
  end

  defp listed([one]) do
    one
  end

  defp listed(several) do
    Enum.join(Enum.drop(several, -1), ", ") <> " and " <> List.last(several)
  end

  # A day of the week ISO 8601 numbers, Monday 1, by its name.
  defp weekday(day) when day in 1..7 do
    Enum.at(@weekdays, day - 1)
  end

  defp weekday(day) do
    counted(day)
  end

  # A day the calendar numbers in its week, by its name.
  defp weekday_named(day, calendar) when day in 1..7 do
    weekday(Tempo.Calendar.iso_weekday_from_day_of_week(calendar, day))
  end

  defp weekday_named(day, _calendar) do
    counted(day)
  end

  # A count from the end is said from the end.
  defp counted(-1) do
    "the last"
  end

  defp counted(n) when is_integer(n) and n < 0 do
    "the #{ordinal(-n)} from the last"
  end

  defp counted(n) when is_integer(n) do
    Integer.to_string(n)
  end

  defp counted(other) do
    inspect(other)
  end

  defp nth(-1) do
    "last"
  end

  defp nth(n) when is_integer(n) and n < 0 do
    "#{ordinal(-n)} from the last"
  end

  defp nth(n) when is_integer(n) do
    ordinal(n)
  end

  defp nth(other) do
    inspect(other)
  end

  defp ordinal(n) when rem(n, 100) in 11..13 do
    "#{n}th"
  end

  defp ordinal(n) when rem(n, 10) == 1 do
    "#{n}st"
  end

  defp ordinal(n) when rem(n, 10) == 2 do
    "#{n}nd"
  end

  defp ordinal(n) when rem(n, 10) == 3 do
    "#{n}rd"
  end

  defp ordinal(n) do
    "#{n}th"
  end

  defp masked?(units) do
    Enum.any?(units, fn {_, held} -> held == :any or match?({:mask, _}, held) end)
  end

  defp bound_words(count) when is_integer(count) do
    " of #{count} occurrences"
  end

  defp bound_words(:infinity) do
    " with no end"
  end

  defp bound_words(%Tempo{} = until) do
    " until #{Tempo.to_iso8601!(until)}"
  end

  defp worded(expression) do
    case Format.to_string(expression, []) do
      {:ok, words} -> ": " <> plain(words)
      {:error, _} -> ""
    end
  end

  defp words(%Duration{} = duration) do
    case Format.to_string(duration, []) do
      {:ok, words} -> words
      {:error, _} -> Tempo.to_iso8601!(duration)
    end
  end

  # CLDR's thin and narrow spaces as plain ones, for a terminal.
  defp plain(words) do
    String.replace(words, [" ", " "], " ")
  end

  defp plural_name({:microsecond, _precision}) do
    "fractions of a second"
  end

  defp plural_name(unit) do
    unit_name(unit) <> "s"
  end

  defp unit_name({:microsecond, _precision}) do
    "fraction of a second"
  end

  defp unit_name(unit) do
    unit
    |> Atom.to_string()
    |> String.replace("_", " ")
  end

  # ── What it covers ────────────────────────────────────────────────────

  defp covers(%Tempo{form: {:one, _}}) do
    nil
  end

  defp covers(%Tempo{form: {:span, :open, :open}}) do
    nil
  end

  # A recurrence with no start is placed by a window, whatever its rule names.
  defp covers(%Tempo{form: {:every, %Tempo{form: {:span, :open, _}}, _, _}}) do
    "It has no start of its own; a `:within` window places it."
  end

  defp covers(%Tempo{} = expression) do
    cond do
      match?({:cycle, _}, Spans.frame(expression)) ->
        "It has no year, so it names a place in every #{cycle(expression)} and needs a window to be placed."

      not Parts.bounded?(expression) ->
        "It has no end of its own; a `:within` window bounds it."

      true ->
        covered(Tempo.to_interval(expression), expression)
    end
  end

  defp cycle(expression) do
    case Spans.frame(expression) do
      {:cycle, unit}
      when unit in [:quarter, :season, :month, :traditional_month, :day, :day_of_year, :week] ->
        "year"

      {:cycle, :day_of_week} ->
        "week"

      _clock ->
        "day"
    end
  end

  defp covered({:ok, %Tempo{form: {:span, from, to}}}, _expression) do
    "It covers #{Tempo.to_iso8601!(from)} #{to_word(to)} #{Tempo.to_iso8601!(to)}."
  end

  defp covered({:ok, %Tempo{form: {:all, members}}}, %Tempo{form: {:value, units}}) do
    if masked?(units) do
      "It is one of #{length(members)} values."
    else
      "It names #{length(members)} values, each a span of its own."
    end
  end

  defp covered({:ok, %Tempo{form: {:all, members}}}, _expression) do
    "It covers #{length(members)} spans."
  end

  defp covered(_error, _expression) do
    nil
  end

  # A date end is read through, a clock end is a boundary (law 9).
  defp to_word(%Tempo{} = to) do
    if Spans.clock_resolution?(to) do
      "to"
    else
      "through"
    end
  end

  # ── Frame ─────────────────────────────────────────────────────────────

  defp calendar(%Tempo{calendar: calendar}) do
    case {Tempo.Calendar.week_start(calendar), calendar == Tempo.Calendar.default()} do
      {nil, true} -> nil
      {nil, false} -> "It is in the #{inspect(calendar)} calendar."
      {day, _} -> "Its weeks begin on #{weekday(day)}."
    end
  end

  defp frame(%Tempo{} = expression) do
    case Parts.clock(expression) do
      {%{name: name}, _shift} when is_binary(name) ->
        "It is in the zone #{name}."

      {%{offset: offset}, _shift} when is_integer(offset) ->
        "It is in a zone at a fixed offset from UTC."

      {_zone, [hour: 0]} ->
        "It is in UTC (`Z`)."

      {_zone, [hour: 0, minute: 0]} ->
        "It is at no offset from UTC."

      {_zone, shift} when is_list(shift) ->
        "It is at a fixed shift from UTC."

      _floating ->
        "It is floating: a reading of a clock in no zone."
    end
  end

  defp qualified(%Tempo{qualifications: nil}) do
    nil
  end

  defp qualified(%Tempo{qualifications: qualifications}) do
    Enum.map(qualifications, fn {unit, how} -> "Its #{unit_name(unit)} is #{how_word(how)}." end)
  end

  defp how_word(:uncertain) do
    "uncertain"
  end

  defp how_word(:approximate) do
    "approximate"
  end

  defp how_word(:both) do
    "uncertain and approximate"
  end

  # ── Walking ───────────────────────────────────────────────────────────

  defp walk(%Tempo{} = expression) do
    cond do
      not Spans.singular?(expression) -> "Walking it gives its members."
      unit = Children.child_unit(expression) -> "Walking it gives its #{plural_name(unit)}."
      true -> "It is written to the finest unit and has nothing finer to walk."
    end
  end
end
