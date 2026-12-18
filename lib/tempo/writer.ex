defmodule Tempo.Writer do
  @moduledoc false

  # An expression as ISO 8601 text, in the explicit form Tempo writes
  # (`2026Y6M15DT10H30M`), the inverse of `Tempo.Reader`.
  #
  # A value is written as it was read: its units with what each holds,
  # a part of a second folded into its second, a selection between `L` and
  # `N`, a group as `nGsizeU`. An interval's end drops the leading units it
  # shares with its start (`2026Y6M1D/7M1D`). A qualifier that every unit
  # carries is written once after the value, others between a value and
  # its designator. The zone, the calendar and any tags are written once,
  # after the whole expression, as RFC 9557 writes them (law 5).

  alias Tempo.Duration
  alias Tempo.Iso8601EncodeError
  alias Tempo.Spans
  alias Tempo.Unit
  alias Tempo.Validate
  alias Tempo.Zone

  @designators %{
    century: "C",
    decade: "J",
    year: "Y",
    month: "M",
    traditional_month: "m",
    week: "W",
    day: "D",
    day_of_year: "O",
    day_of_week: "K",
    hour: "H",
    minute: "M",
    second: "S",
    season: "M"
  }

  @qualifier_marks %{uncertain: "?", approximate: "~", both: "%"}

  @doc "An expression or a duration as ISO 8601 text."
  @spec to_iso8601(Tempo.t() | Duration.t()) ::
          {:ok, String.t()} | {:error, Iso8601EncodeError.t()}
  def to_iso8601(%Duration{} = duration) do
    {:ok, IO.iodata_to_binary(duration(duration))}
  end

  def to_iso8601(%Tempo{form: {kind, members}} = expression)
      when kind in [:all, :one] and not is_list(members) do
    {:error, Iso8601EncodeError.exception(value: expression, reason: :lazy_set)}
  end

  def to_iso8601(%Tempo{} = expression) do
    written(expression, :full)
  end

  @doc """
  An expression or a duration as `inspect/1` shows it: as ISO 8601 text,
  with a span of one period written as that period (decision 115).
  """
  @spec inspected(Tempo.t() | Duration.t()) ::
          {:ok, String.t()} | {:error, Iso8601EncodeError.t()}
  def inspected(%Duration{} = duration) do
    to_iso8601(duration)
  end

  def inspected(%Tempo{form: {kind, members}} = expression)
      when kind in [:all, :one] and not is_list(members) do
    to_iso8601(expression)
  end

  def inspected(%Tempo{} = expression) do
    written(expression, :shortest)
  end

  defp written(expression, mode) do
    with :ok <- written_conditions(expression),
         :ok <- one_frame(expression),
         {:ok, identifier} <- calendar_identifier(expression) do
      {:ok, IO.iodata_to_binary([whole(expression, mode), suffix(expression, identifier)])}
    end
  end

  # A condition that reads the other members of a set (`keep_when`,
  # `move_when`, `drop_when`) has no text; a filter of years has.
  # A rule read in another calendar than its own has none either: its
  # calendar would be written inside the expression (decision 40).
  defp written_conditions(expression) do
    parts = [expression | parts(expression)]

    cond do
      Enum.any?(parts, &match?(%Tempo{form: {:when, _, read_in: _}}, &1)) ->
        {:error,
         Iso8601EncodeError.exception(value: expression, reason: :read_in_another_calendar)}

      Enum.any?(parts, &unwritten_condition?/1) ->
        {:error, Iso8601EncodeError.exception(value: expression, reason: :conditions)}

      true ->
        :ok
    end
  end

  defp unwritten_condition?(%Tempo{form: {:when, _member, [years: _filter]}}) do
    false
  end

  defp unwritten_condition?(%Tempo{form: {:when, _member, _conditions}}) do
    true
  end

  defp unwritten_condition?(_part) do
    false
  end

  defp calendar_identifier(%Tempo{calendar: calendar} = expression) do
    case Tempo.Calendar.identifier(calendar) do
      {:ok, identifier} ->
        {:ok, identifier}

      {:error, _} ->
        {:error, Iso8601EncodeError.exception(value: expression, reason: {:calendar, calendar})}
    end
  end

  @doc "The text of an expression with no suffix, as a member of a set or an end of an interval is written."
  @spec body(Tempo.t() | Duration.t() | :open) :: iodata()
  def body(:open) do
    ".."
  end

  def body(%Duration{} = duration) do
    duration(duration)
  end

  def body(%Tempo{form: {:value, units}} = value) do
    [units(units, value.qualifications), shift(value.shift)]
  end

  def body(%Tempo{form: {:span, from, to}}) do
    [body(from), "/", body(abbreviated(to, from))]
  end

  def body(%Tempo{form: {:every, first, bound, rule}}) do
    ["R", count(bound), "/", body(first), until(bound), rule(rule, bound)]
  end

  def body(%Tempo{form: {:all, members}}) do
    ["{", members(members, :full), "}"]
  end

  def body(%Tempo{form: {:one, members}}) do
    ["[", members(members, :full), "]"]
  end

  def body(%Tempo{form: {:when, %Tempo{form: {:span, :open, :open}}, years: filter}}) do
    ["..", filter(filter)]
  end

  def body(%Tempo{form: {:when, member, years: filter}}) do
    [body(member), filter(filter)]
  end

  # The whole expression, or a member of a set. Shown by `inspect/1`, a span
  # of exactly one period of its start's resolution is written as that
  # period, where a value reads in its place (decision 115); a recurrence's
  # interval stays an interval. `to_iso8601/1` writes every span in full.
  defp whole(expression, :full) do
    body(expression)
  end

  defp whole(%Tempo{form: {:span, from, to}} = span, :shortest) do
    if one_period?(span, from, to) do
      body(from)
    else
      body(span)
    end
  end

  defp whole(%Tempo{form: {:all, members}}, :shortest) do
    ["{", members(members, :shortest), "}"]
  end

  defp whole(%Tempo{form: {:one, members}}, :shortest) do
    ["[", members(members, :shortest), "]"]
  end

  defp whole(expression, :shortest) do
    body(expression)
  end

  # A span that is the one its start makes as an interval: `2026Y12M25D/
  # 2026Y12M25D` is the day, `2026Y6M15DT10H/T11H` the hour. The start, read
  # and made an interval, is the span again. A start the reader refuses (an
  # hour the zone's clock skips, which `T02/T04` over the change covers) and
  # ends qualified differently are written as they are.
  defp one_period?(
         span,
         %Tempo{form: {:value, _}, qualifications: qualifications} = from,
         %Tempo{form: {:value, _}, qualifications: qualifications}
       ) do
    start = %{from | calendar: span.calendar, zone: span.zone}
    match?({:ok, _}, Validate.run(start)) and made_from?(Spans.spans(start), span)
  end

  defp one_period?(_span, _from, _to) do
    false
  end

  defp made_from?({:ok, spans}, span) do
    same_span?(Enum.take(spans, 2), span)
  end

  defp made_from?({:error, _}, _span) do
    false
  end

  defp same_span?([%Tempo{form: form}], %Tempo{form: form}) do
    true
  end

  defp same_span?(_spans, _span) do
    false
  end

  # ── Units ─────────────────────────────────────────────────────────────

  # Each unit as its value and designator, a `T` before the first clock unit,
  # a part of a second folded into its second.
  defp units(units, qualifications) do
    units
    |> fold_fraction()
    |> Enum.map_join("", fn {unit, held} ->
      unit(unit, held, individual_qualifier(units, qualifications, unit))
    end)
    |> then(&[&1, whole_qualifier(units, qualifications)])
  end

  # A qualifier every unit shares is written once, after the value.
  defp whole_qualifier(units, qualifications)
       when is_map(qualifications) and map_size(qualifications) > 0 do
    marks =
      units
      |> Enum.map(fn {unit, _} -> Map.get(qualifications, unit) end)
      |> Enum.uniq()

    case marks do
      [mark] when not is_nil(mark) -> Map.fetch!(@qualifier_marks, mark)
      _ -> ""
    end
  end

  defp whole_qualifier(_units, _qualifications) do
    ""
  end

  # The `T` that precedes the clock, placed by `time_designated/1`.
  defp unit(:time, nil, _qualifier) do
    "T"
  end

  defp unit(unit, held, qualifier) do
    [value(held, unit), individual(unit, held, qualifier), designator(unit, held)]
  end

  defp individual(_unit, _held, nil) do
    ""
  end

  defp individual(:group, _, _) do
    ""
  end

  defp individual(:selection, _, _) do
    ""
  end

  defp individual(_unit, _held, qualifier) do
    Map.fetch!(@qualifier_marks, qualifier)
  end

  defp designator(:group, _) do
    ""
  end

  defp designator(:selection, _) do
    ""
  end

  defp designator(:quarter, _) do
    "M"
  end

  defp designator(unit, _) do
    Map.fetch!(@designators, unit)
  end

  # A unit's own mark, unless every unit carries the same one, which is written once after the value.
  defp individual_qualifier(_units, nil, _unit) do
    nil
  end

  defp individual_qualifier(units, qualifications, unit) do
    if whole_qualifier(units, qualifications) == "" do
      Map.get(qualifications, unit)
    else
      nil
    end
  end

  defp value(held, :quarter) when is_integer(held) do
    Integer.to_string(held + 32)
  end

  defp value({nth, duration}, :group) when is_list(duration) do
    [value(nth, :group), "G", duration_units(duration), "U"]
  end

  defp value(parts, :selection) do
    ["L", selection(parts), "N"]
  end

  # A second and its fraction are one number, with one sign.
  defp value({second, {microseconds, precision}}, :second) when is_integer(second) do
    total = second * 1_000_000 + microseconds

    sign =
      if total < 0 do
        "-"
      else
        ""
      end

    [
      sign,
      Integer.to_string(div(abs(total), 1_000_000)),
      ".",
      fraction(rem(abs(total), 1_000_000), precision)
    ]
  end

  defp value({second, {microseconds, precision}}, :second) do
    [value(second, :second), ".", fraction(microseconds, precision)]
  end

  defp value({month, :leap}, :traditional_month) do
    [value(month, :traditional_month), "+"]
  end

  # A fraction of a unit other than the second (ISO 8601-2 §11.4, `PT1.5H`).
  defp value(float, _unit) when is_float(float) do
    :erlang.float_to_binary(float, [:compact, decimals: 6])
  end

  defp value(integer, _unit) when is_integer(integer) do
    Integer.to_string(integer)
  end

  defp value(list, unit) when is_list(list) do
    ["{", Enum.map_join(list, ",", &value(&1, unit)), "}"]
  end

  defp value(%Range{first: first, last: last, step: 1}, unit) do
    [value(first, unit), "..", value(last, unit)]
  end

  defp value(%Range{first: first, last: last, step: step}, unit) do
    [value(first, unit), "..", value(last, unit), "//", Integer.to_string(step)]
  end

  defp value(:any, _unit) do
    "X*"
  end

  defp value({:mask, digits}, _unit) do
    Enum.map(digits, &mask_digit/1)
  end

  defp value({number, annotations}, unit) when is_list(annotations) do
    [value(number, unit), annotations(annotations)]
  end

  defp mask_digit(:x) do
    "X"
  end

  defp mask_digit(:negative) do
    "-"
  end

  defp mask_digit(digit) do
    Integer.to_string(digit)
  end

  defp annotations(annotations) do
    [
      case Keyword.get(annotations, :exponent) do
        nil -> ""
        exponent -> ["E", Integer.to_string(exponent)]
      end,
      case Keyword.get(annotations, :significant) do
        nil -> ""
        digits -> ["S", Integer.to_string(digits)]
      end,
      case Keyword.get(annotations, :margin) do
        nil -> ""
        margin -> ["±", Integer.to_string(margin)]
      end
    ]
  end

  # The first clock unit is written after a `T`; a selection writes its own.
  defp fold_fraction(units) do
    units
    |> Enum.reduce([], fn
      {:microsecond, fraction}, [{:second, second} | rest] ->
        [{:second, {second, fraction}} | rest]

      {:microsecond, fraction}, acc ->
        [{:second, {0, fraction}} | acc]

      {unit, held}, acc ->
        [{unit, held} | acc]
    end)
    |> Enum.reverse()
    |> time_designated()
  end

  defp time_designated(units) do
    {before, clock} =
      Enum.split_while(units, fn {unit, held} -> not clock_component?(unit, held) end)

    case clock do
      [] -> before
      _ -> before ++ [{:time, nil} | clock]
    end
  end

  # A group of clock units (`T2GT6HU`) is a clock component and written after T.
  defp clock_component?(:group, {_nth, duration}) do
    Unit.clock?(Unit.resolution(duration))
  end

  defp clock_component?(unit, _held) do
    Unit.clock?(unit)
  end

  # ── Selections ────────────────────────────────────────────────────────

  defp selection(parts) do
    parts
    |> Enum.map(fn
      {:selection, inner} -> ["L", selection(inner), "N"]
      {:all, each} -> ["{", Enum.map_intersperse(each, ",", &selection/1), "}"]
      {:window, duration} -> ["/", duration(duration)]
      {:instance, held} -> [value(held, :instance), "I"]
      {:skip, direction} -> ["(", Atom.to_string(direction), ")s"]
      {:roll, convention} -> ["(", String.replace(Atom.to_string(convention), "_", "-"), ")r"]
      {:event, {name, nil}} -> ["(", name, ")e"]
      {:event, {name, zone}} -> ["(", name, "@", zone, ")e"]
      {unit, held} -> [value(held, unit), Map.fetch!(@designators, unit)]
    end)
    |> time_designated_parts(parts)
  end

  defp time_designated_parts(texts, parts) do
    case Enum.find_index(parts, fn {unit, _} -> Unit.clock?(unit) end) do
      nil -> texts
      index -> List.insert_at(texts, index, "T")
    end
  end

  # ── Shifts, suffix, trailers ──────────────────────────────────────────

  defp shift(nil) do
    ""
  end

  defp shift(hour: 0) do
    "Z"
  end

  # An offset of nothing is written as one, where `Z` asserts no local time.
  defp shift(shift) do
    if Enum.all?(shift, fn {_, value} -> value == 0 end) do
      "Z0H0M"
    else
      sign =
        if Zone.shift_ticks(shift) < 0 do
          "-"
        else
          ""
        end

      [
        "Z",
        sign,
        Enum.map(shift, fn {unit, value} ->
          [Integer.to_string(abs(value)), Map.fetch!(@designators, unit)]
        end)
      ]
    end
  end

  defp suffix(%Tempo{} = expression, identifier) do
    [
      zone_suffix(expression.zone),
      calendar_suffix(identifier),
      week_start_suffix(Tempo.Calendar.week_start(expression.calendar)),
      tags_suffix(expression.metadata)
    ]
  end

  defp zone_suffix(nil) do
    ""
  end

  defp zone_suffix(%Zone{name: name, critical: critical}) when is_binary(name) do
    ["[", flag(critical), name, "]"]
  end

  defp zone_suffix(%Zone{offset: minutes, critical: critical}) when is_integer(minutes) do
    sign =
      if minutes < 0 do
        "-"
      else
        "+"
      end

    ["[", flag(critical), sign, two(div(abs(minutes), 60)), ":", two(rem(abs(minutes), 60)), "]"]
  end

  defp flag(true) do
    "!"
  end

  defp flag(false) do
    ""
  end

  defp two(number) do
    String.pad_leading(Integer.to_string(number), 2, "0")
  end

  defp week_start_suffix(nil) do
    ""
  end

  defp week_start_suffix(day) do
    ["[u-fw=", Tempo.Calendar.week_start_name(day), "]"]
  end

  defp calendar_suffix(nil) do
    ""
  end

  defp calendar_suffix(identifier) do
    ["[u-ca=", identifier, "]"]
  end

  defp tags_suffix(%{ixdtf_tags: tags}) when is_map(tags) do
    Enum.map(tags, fn {key, values} -> ["[", key, "=", Enum.join(values, "-"), "]"] end)
  end

  defp tags_suffix(_metadata) do
    ""
  end

  # ── Intervals, recurrences, sets, durations ───────────────────────────

  # An end drops the leading units it shares with the start down the chain of
  # years, months and days (ISO 8601-1 §5.5.1), when the two ends agree on
  # their shift, and is written from its hour where it has a time of day; an
  # end on another axis, or with its own shift, is written whole. The reader
  # gives exactly these back (`Tempo.Unit.inherited/2`).
  defp abbreviated(
         %Tempo{form: {:value, to_units}, shift: shift} = to,
         %Tempo{form: {:value, from_units}, shift: shift} = from
       ) do
    shared = shared_prefix(from_units, to_units, nil)

    case {Enum.drop(from_units, shared), Enum.drop(to_units, shared)} do
      {_, []} ->
        to

      {from_rest, [{first, _} | _] = kept} when shared > 0 ->
        shared_units = Enum.take(to_units, shared)

        if same_axis?(from_rest, first) and
             Unit.inherited(from_units, first) == shared_units and
             same_marks?(from, to, Keyword.keys(shared_units)) do
          %{to | form: {:value, kept}}
        else
          to
        end

      _rests ->
        to
    end
  end

  defp abbreviated(to, _from) do
    to
  end

  # The ends go on in the same unit after what they share: a week date and a
  # calendar date of one year are written whole.
  defp same_axis?([], _first) do
    true
  end

  defp same_axis?([{unit, _} | _], first) do
    unit == first
  end

  # The reader gives the inherited units the start's marks, so an end whose
  # shared units are marked otherwise is written whole.
  defp same_marks?(from, to, units) do
    Map.take(from.qualifications || %{}, units) == Map.take(to.qualifications || %{}, units)
  end

  # A second is not split from its fraction: `T10H30M45.5S/T45.6S`, not `/T0.6S`.
  defp shared_prefix([{:second, held} | _], [{:second, held} | [{:microsecond, _}]], _previous) do
    0
  end

  # An end with a time of day is written from its hour, whatever it shares
  # with the start: `T9H0M0S/T9H59M59S`, not `/T59M59S`.
  defp shared_prefix([{:hour, _} | _], [{:hour, _} | _], _previous) do
    0
  end

  defp shared_prefix([{unit, held} | from], [{unit, held} | to], previous) do
    if chained?(unit, previous) do
      1 + shared_prefix(from, to, unit)
    else
      0
    end
  end

  defp shared_prefix(_from, _to, _previous) do
    0
  end

  defp chained?(_unit, nil) do
    true
  end

  defp chained?(unit, previous) do
    Unit.child(previous) == unit
  end

  defp count(count) when is_integer(count) do
    Integer.to_string(count)
  end

  defp count(_bound) do
    ""
  end

  defp until(%Tempo{} = until) do
    ["/", body(until)]
  end

  defp until(_bound) do
    ""
  end

  defp rule(nil, _bound) do
    ""
  end

  defp rule(parts, _bound) do
    ["/F", "L", selection(parts), "N"]
  end

  defp members(members, mode) do
    members
    |> Enum.map(&member(&1, mode))
    |> Enum.intersperse(",")
  end

  defp member({:except, member}, mode) do
    ["^", whole(member, mode)]
  end

  # A member whose last unit holds one range is written as a range of values (`2020Y..2022Y`).
  defp member(%Tempo{form: {:value, units}} = member, _mode) do
    case List.last(units) do
      {unit, [%Range{first: first, last: last, step: 1}]} ->
        shape = Enum.drop(units, -1)

        [
          body(%{member | form: {:value, shape ++ [{unit, first}]}}),
          "..",
          body(%{member | form: {:value, shape ++ [{unit, last}]}})
        ]

      _ ->
        body(member)
    end
  end

  defp member(member, mode) do
    whole(member, mode)
  end

  defp filter(:even) do
    "e"
  end

  defp filter(:odd) do
    "o"
  end

  defp filter(:leap) do
    "l"
  end

  defp filter(:common) do
    "c"
  end

  defp duration(%Duration{units: []}) do
    "PT0S"
  end

  defp duration(%Duration{units: units}) do
    ["P", duration_units(units)]
  end

  defp duration_units(units) do
    units
    |> fold_fraction()
    |> Enum.map(fn
      {:time, nil} -> "T"
      {unit, held} -> [value(held, unit), Map.fetch!(@designators, unit)]
    end)
  end

  defp fraction(microseconds, precision) do
    microseconds
    |> div(Integer.pow(10, 6 - precision))
    |> Integer.to_string()
    |> String.pad_leading(precision, "0")
  end

  # ── What cannot be written ────────────────────────────────────────────

  # Every part of an expression is in its calendar and its zone (law 5); a
  # struct built by hand with parts in two has no text.
  defp one_frame(%Tempo{} = expression) do
    parts = parts(expression)

    cond do
      Enum.any?(parts, &(&1.calendar != expression.calendar)) ->
        {:error, Iso8601EncodeError.exception(value: expression, reason: :two_calendars)}

      Enum.any?(parts, &(&1.zone != expression.zone)) ->
        {:error, Iso8601EncodeError.exception(value: expression, reason: :two_zones)}

      true ->
        :ok
    end
  end

  defp parts(%Tempo{form: {:value, _}}) do
    []
  end

  defp parts(%Tempo{form: {:span, from, to}}) do
    Enum.filter([from, to], &match?(%Tempo{}, &1))
    |> Enum.flat_map(&[&1 | parts(&1)])
  end

  defp parts(%Tempo{form: {:every, first, _, _}}) do
    [first | parts(first)]
  end

  defp parts(%Tempo{form: {kind, members}}) when kind in [:all, :one] do
    Enum.flat_map(members, &member_parts/1)
  end

  defp parts(%Tempo{form: {:when, member, _}}) do
    [member | parts(member)]
  end

  defp member_parts({:except, member}) do
    [member | parts(member)]
  end

  defp member_parts(%Duration{}) do
    []
  end

  defp member_parts(%Tempo{} = member) do
    [member | parts(member)]
  end
end
