defmodule Tempo.CalendarConformanceTest do
  @moduledoc """
  A calendar a caller supplies is always a calendar module, never a CLDR
  calendar type (global rule 10). Every public function that takes a
  calendar, as an argument or a `:calendar` option, refuses `:gregorian`,
  `"gregorian"` and `:hebrew` and accepts `Calendar.ISO` and
  `Calendrical.Gregorian`.

  The functions are found in the compiled documentation: a `:calendar`
  option or a `calendar` argument in a function's doc or signature, or a
  doc that takes the options of such a function. A function found there
  and missing from `calls/0` fails the test, as does one listed there that
  takes no calendar any more.
  """

  use ExUnit.Case, async: true

  import Tempo.Sigils

  alias Tempo.{Builder, Duration, Event, InvalidCalendarError}

  @refused [:gregorian, "gregorian", :hebrew]
  @accepted [Calendar.ISO, Calendrical.Gregorian]

  # Functions whose argument named `calendar` is no calendar module.
  @not_a_calendar_module %{
    {Tempo.ICal, :from_ical, 2} => "an %ICal{} calendar object, which iCalendar calls a calendar",
    {Tempo.ICal, :from_ical!, 2} => "an %ICal{} calendar object, which iCalendar calls a calendar"
  }

  # Each function, called with a calendar in each way it takes one, and how
  # it answers: an `{:ok, _}` or `{:error, _}` tuple, or a value or a raise.
  defp calls do
    %{
      {Tempo, :from_iso8601, 2} => [
        {:tuple, &Tempo.from_iso8601("2026-06-15", calendar: &1)},
        {:tuple, &Tempo.from_iso8601("2026-06-15", &1)},
        {:tuple, &Tempo.from_iso8601("2026-06-15[u-ca=hebrew]", calendar: &1)}
      ],
      {Tempo, :from_iso8601!, 2} => [
        {:raise, &Tempo.from_iso8601!("2026-06-15", calendar: &1)},
        {:raise, &Tempo.from_iso8601!("2026-06-15", &1)}
      ],
      {Tempo, :parse, 2} => {:tuple, &Tempo.parse("June 15, 2026", calendar: &1, locale: :en)},
      {Tempo, :parse!, 2} => {:raise, &Tempo.parse!("June 15, 2026", calendar: &1, locale: :en)},
      {Tempo, :new, 1} => {:tuple, &Tempo.new(year: 2026, month: 6, calendar: &1)},
      {Tempo, :new!, 1} => {:raise, &Tempo.new!(year: 2026, month: 6, calendar: &1)},
      {Tempo, :selection, 2} => {:tuple, &Tempo.selection([month: 6], calendar: &1)},
      {Tempo, :selection!, 2} => {:raise, &Tempo.selection!([month: 6], calendar: &1)},
      {Tempo, :every, 2} => {:tuple, &Tempo.every(~o"P1Y", select: [month: 7], calendar: &1)},
      {Tempo, :every!, 2} => {:raise, &Tempo.every!(~o"P1Y", select: [month: 7], calendar: &1)},
      {Tempo, :to_calendar, 2} => {:tuple, &Tempo.to_calendar(~o"2026-06-15", &1)},
      {Tempo, :to_calendar!, 2} => {:raise, &Tempo.to_calendar!(~o"2026-06-15", &1)},
      {Duration, :compare, 3} => {:raise, &Duration.compare(~o"P1Y", ~o"P13M", calendar: &1)},
      {Duration, :canonical, 2} => {:tuple, &Duration.canonical(~o"P14M", calendar: &1)},
      {Duration, :canonical!, 2} => {:raise, &Duration.canonical!(~o"P14M", calendar: &1)},
      {Event, :date, 3} => {:tuple, &Event.date("easter", 2026, &1)},
      {Builder, :in_calendar, 2} => {:tuple, &in_calendar/1}
    }
  end

  defp in_calendar(calendar) do
    :year
    |> Builder.every()
    |> Builder.on(month: 7, day: 1)
    |> Builder.in_calendar(calendar)
  end

  test "every public function that takes a calendar is held to the rule" do
    found = calendar_taking()

    listed =
      calls()
      |> Map.keys()
      |> MapSet.new()

    missing = MapSet.difference(found, listed)
    stale = MapSet.difference(listed, found)

    assert Enum.empty?(missing),
           "these take a calendar and are missing from calls/0: #{inspect(MapSet.to_list(missing))}"

    assert Enum.empty?(stale),
           "these are in calls/0 and take no calendar: #{inspect(MapSet.to_list(stale))}"
  end

  for calendar <- @refused do
    test "every function refuses the CLDR calendar type #{inspect(calendar)}" do
      for {function, variants} <- calls(), {answer, call} <- List.wrap(variants) do
        assert_refused(answer, call, unquote(calendar), function)
      end
    end
  end

  for calendar <- @accepted do
    test "every function accepts #{inspect(calendar)}" do
      for {function, variants} <- calls(), {answer, call} <- List.wrap(variants) do
        assert_accepted(answer, call, unquote(calendar), function)
      end
    end
  end

  defp assert_refused(:tuple, call, calendar, function) do
    assert {:error, %InvalidCalendarError{calendar: ^calendar}} = call.(calendar),
           "#{inspect(function)} did not refuse #{inspect(calendar)}"
  end

  defp assert_refused(:raise, call, calendar, function) do
    error = assert_raise InvalidCalendarError, fn -> call.(calendar) end

    assert error.calendar == calendar,
           "#{inspect(function)} raised for #{inspect(error.calendar)}, not #{inspect(calendar)}"
  end

  defp assert_accepted(:tuple, call, calendar, function) do
    assert {:ok, _answer} = call.(calendar),
           "#{inspect(function)} did not accept #{inspect(calendar)}"
  end

  defp assert_accepted(:raise, call, calendar, function) do
    refute match?({:error, _}, call.(calendar)),
           "#{inspect(function)} did not accept #{inspect(calendar)}"
  end

  # ── The functions that take a calendar, from the documentation ────────

  defp calendar_taking do
    {:ok, modules} = :application.get_key(:ex_tempo, :modules)

    modules
    |> Enum.filter(&library_module?/1)
    |> Enum.flat_map(&documented_functions/1)
    |> taking_a_calendar()
    |> MapSet.reject(&is_map_key(@not_a_calendar_module, &1))
  end

  # The test support modules compiled into the application are no API.
  defp library_module?(module) do
    source =
      :compile
      |> module.module_info()
      |> Keyword.get(:source, [])
      |> List.to_string()

    String.contains?(source, "/lib/")
  end

  defp documented_functions(module) do
    case Code.fetch_docs(module) do
      {:docs_v1, _anno, _language, _format, %{}, _metadata, entries} ->
        for {{:function, name, arity}, _anno, signature, %{"en" => text}, _meta} <- entries do
          {{module, name, arity}, signature, text}
        end

      _hidden_or_none ->
        []
    end
  end

  defp taking_a_calendar(functions) do
    direct =
      for {function, signature, text} <- functions,
          direct?(signature, text),
          into: MapSet.new() do
        function
      end

    for {{module, _name, _arity} = function, _signature, text} <- functions,
        MapSet.member?(direct, function) or takes_options_of?(text, module, direct),
        into: MapSet.new() do
      function
    end
  end

  defp direct?(signature, text) do
    Regex.match?(~r/^\s*\* `:?calendar`/m, text) or
      Enum.any?(signature, &Regex.match?(~r/[(,]\s*calendar\b/, &1))
  end

  # A function documented as taking another's options (`The options of
  # `parse/2`.`) takes a calendar where that one does.
  defp takes_options_of?(text, module, direct) do
    ~r/(?:options|arguments are those) of `(?:[A-Z][\w.]*\.)?([a-z_0-9]+[!?]?)\/(\d+)`/
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.any?(fn [name, arity] ->
      Enum.any?(direct, &named?(&1, module, name, arity))
    end)
  end

  defp named?({module, function, arity}, module, name, written_arity) do
    Atom.to_string(function) == name and Integer.to_string(arity) == written_arity
  end

  defp named?(_function, _module, _name, _arity) do
    false
  end
end
