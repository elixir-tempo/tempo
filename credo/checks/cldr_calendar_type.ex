defmodule Tempo.Credo.CldrCalendarType do
  use Credo.Check,
    id: "TMP001",
    base_priority: :high,
    category: :warning,
    param_defaults: [
      resolvers: [{"Tempo.Calendar", :from_identifier}],
      calendar_arguments: [
        {"Tempo", :to_calendar, 1},
        {"Tempo.Event", :date, 2},
        {"Tempo.Builder", :in_calendar, 1}
      ],
      name_functions: [
        {"Localize.Calendar",
         [:eras, :months, :days, :quarters, :day_periods, :cyclic_years, :month_patterns]},
        {"Calendrical",
         [:eras, :months, :days, :quarters, :day_periods, :cyclic_years, :month_patterns]},
        {"Calendrical.Era", :all}
      ]
    ],
    explanations: [
      check: """
      A calendar a caller supplies is always a calendar module
      (`Calendar.ISO`, `Calendrical.Hebrew`), never a CLDR calendar type
      such as `:gregorian`, `"gregorian"` or `:hebrew` (global rule 10).

      This reports a literal atom or string where a calendar goes:

      * a `calendar:` keyword or map key, as an option, a field or a
        `defstruct` default;

      * the default of a `:calendar` read from options
        (`Keyword.get(options, :calendar, :gregorian)`,
        `options[:calendar] || :gregorian`) and of a parameter named
        `calendar` (`calendar \\\\ :gregorian`);

      * the calendar argument of a function listed in `:calendar_arguments`
        (`Tempo.to_calendar/2`, `Tempo.Event.date/3`,
        `Tempo.Builder.in_calendar/2`);

      * a CLDR calendar type passed to a calendar-name function of Localize
        or Calendrical listed in `:name_functions`.

      The notations that carry a CLDR calendar name by definition (the IXDTF
      `[u-ca=…]` suffix, a language tag's `-u-ca-` extension and RFC 7529's
      `RSCALE`) are resolved to a module where they are read, in the
      functions listed in `:resolvers`, which this check does not look
      into.
      """,
      params: [
        resolvers:
          "`{module, function}` pairs, as strings and atoms, whose bodies resolve a notation's calendar name.",
        calendar_arguments:
          "`{module, function, index}` triples: the zero-based index of a calendar argument.",
        name_functions: "`{module, functions}` pairs, `:all` for every function of the module."
      ]
    ]

  # CLDR's calendar types, as atoms and as the strings BCP 47 and IXDTF
  # write them, and Calendrical's own identifiers for its other calendars.
  @cldr_types ~w(buddhist chinese coptic dangi ethioaa ethiopic ethiopic_amete_alem
                 gregorian gregory hebrew indian islamic islamic_civil islamic_rgsa
                 islamic_tbla islamic_umalqura iso8601 japanese persian roc generic
                 julian iso_week)

  @cldr_names Enum.flat_map(@cldr_types, &[&1, String.replace(&1, "_", "-")])

  @heads [:def, :defp, :defmacro, :defmacrop]

  @doc false
  @impl true
  def run(%SourceFile{} = source_file, params) do
    ctx = Context.build(source_file, params, __MODULE__)

    source_file
    |> SourceFile.source()
    |> Code.string_to_quoted(
      columns: true,
      literal_encoder: &{:ok, {:__block__, &2, [&1]}},
      file: source_file.filename
    )
    |> issues(ctx)
  end

  defp issues({:ok, ast}, ctx) do
    state = %{ctx: ctx, aliases: aliases(ast), module: nil}
    {_ast, state} = Macro.prewalk(ast, state, &walk/2)
    state.ctx.issues
  end

  defp issues({:error, _reason}, ctx) do
    ctx.issues
  end

  # ── Aliases, so a call is known by its module's full name ─────────────

  defp aliases(ast) do
    {_ast, aliases} = Macro.prewalk(ast, %{}, &collect_alias/2)
    aliases
  end

  defp collect_alias(
         {:alias, _, [{{:., _, [{:__aliases__, _, base}, :{}]}, _, names} | _]} = ast,
         acc
       ) do
    acc =
      Enum.reduce(names, acc, fn {:__aliases__, _, parts}, acc ->
        Map.put(acc, List.last(parts), base ++ parts)
      end)

    {ast, acc}
  end

  defp collect_alias({:alias, _, [{:__aliases__, _, parts}, options]} = ast, acc) do
    as =
      case Keyword.get(unwrapped(options), :as) do
        {:__aliases__, _, [name]} -> name
        _none -> List.last(parts)
      end

    {ast, Map.put(acc, as, parts)}
  end

  defp collect_alias({:alias, _, [{:__aliases__, _, parts}]} = ast, acc) do
    {ast, Map.put(acc, List.last(parts), parts)}
  end

  defp collect_alias(ast, acc) do
    {ast, acc}
  end

  defp unwrapped(options) when is_list(options) do
    Enum.map(options, fn
      {{:__block__, _, [key]}, value} -> {key, value}
      other -> other
    end)
  end

  defp unwrapped({:__block__, _, [options]}) when is_list(options) do
    unwrapped(options)
  end

  defp unwrapped(_other) do
    []
  end

  defp module_name({:__aliases__, _, [first | rest]}, aliases) do
    aliases
    |> Map.get(first, [first])
    |> Kernel.++(rest)
    |> Enum.map_join(".", &Atom.to_string/1)
  end

  defp module_name(_other, _aliases) do
    nil
  end

  # ── The walk ──────────────────────────────────────────────────────────

  defp walk({:defmodule, _, [name, _body]} = ast, state) do
    {ast, %{state | module: module_name(name, state.aliases)}}
  end

  # A resolver's body reads a notation's calendar name, and is not looked into.
  defp walk({head, meta, [{:when, _, [{function, _, _} | _]} | _]} = ast, state)
       when head in @heads do
    resolver_or_head(ast, head, meta, function, state)
  end

  defp walk({head, meta, [{function, _, _} | _]} = ast, state)
       when head in @heads and is_atom(function) do
    resolver_or_head(ast, head, meta, function, state)
  end

  # `calendar: literal`, in a keyword list or a map.
  defp walk({{:__block__, _, [:calendar]}, value} = ast, state) do
    {ast, report_literal(state, value, "the calendar: key")}
  end

  # `calendar \\ literal`.
  defp walk({:\\, _, [{:calendar, _, context}, value]} = ast, state) when is_atom(context) do
    {ast, report_literal(state, value, "the default of a calendar parameter")}
  end

  # `Keyword.get(options, :calendar, literal)` and its kin.
  defp walk(
         {{:., _, [{:__aliases__, _, [:Keyword]}, function]}, _, [_options, key, value]} = ast,
         state
       )
       when function in [:get, :put, :put_new] do
    if literal(key) == {:ok, :calendar} do
      {ast, report_literal(state, value, "the :calendar option")}
    else
      {ast, state}
    end
  end

  # `options[:calendar] || literal`.
  defp walk({:||, _, [{{:., _, [Access, :get]}, _, [_options, key]}, value]} = ast, state) do
    if literal(key) == {:ok, :calendar} do
      {ast, report_literal(state, value, "the default of the :calendar option")}
    else
      {ast, state}
    end
  end

  # A call, written or piped into.
  defp walk({:|>, _, [first, {{:., _, [module, function]}, _, arguments}]} = ast, state)
       when is_atom(function) do
    {ast, called(state, module, function, [first | arguments])}
  end

  defp walk({{:., _, [module, function]}, _, arguments} = ast, state)
       when is_atom(function) and is_list(arguments) do
    {ast, called(state, module, function, arguments)}
  end

  defp walk(ast, state) do
    {ast, state}
  end

  defp resolver_or_head(ast, head, meta, function, state) do
    if {state.module, function} in Params.get(state.ctx.params, :resolvers, __MODULE__) do
      {{head, meta, [nil, nil]}, state}
    else
      {ast, state}
    end
  end

  defp called(state, module, function, arguments) do
    name = module_name(module, state.aliases)
    state = calendar_argument(state, name, function, arguments)
    name_function(state, name, function, arguments)
  end

  defp calendar_argument(state, name, function, arguments) do
    state.ctx.params
    |> Params.get(:calendar_arguments, __MODULE__)
    |> Enum.filter(fn {module, listed, _index} -> module == name and listed == function end)
    |> Enum.reduce(state, fn {_module, _function, index}, state ->
      report_literal(
        state,
        Enum.at(arguments, index),
        "the calendar argument of #{name}.#{function}"
      )
    end)
  end

  defp name_function(state, name, function, arguments) do
    names = Params.get(state.ctx.params, :name_functions, __MODULE__)

    if Enum.any?(names, &names?(&1, name, function)) do
      Enum.reduce(arguments, state, &report_cldr_type(&2, &1, "#{name}.#{function}"))
    else
      state
    end
  end

  defp names?({module, :all}, name, _function) do
    module == name
  end

  defp names?({module, functions}, name, function) do
    module == name and function in functions
  end

  # ── Literals ──────────────────────────────────────────────────────────

  defp literal({:__block__, _, [value]}) when is_atom(value) or is_binary(value) do
    {:ok, value}
  end

  defp literal(_other) do
    :error
  end

  # Any atom (but nil and the booleans) or string where a calendar goes:
  # a calendar is a module, written as an alias.
  defp report_literal(state, argument, where) do
    case literal(argument) do
      {:ok, value} when value in [nil, true, false] -> state
      {:ok, value} -> add_issue(state, value, where, meta(argument))
      :error -> state
    end
  end

  defp report_cldr_type(state, argument, where) do
    case literal(argument) do
      {:ok, value} when is_atom(value) or is_binary(value) ->
        if to_string(value) in @cldr_names do
          add_issue(state, value, "an argument of #{where}", meta(argument))
        else
          state
        end

      :error ->
        state
    end
  end

  defp meta({_, meta, _}) do
    meta
  end

  defp add_issue(state, value, where, meta) do
    issue =
      format_issue(
        state.ctx,
        message:
          "A calendar is a module, never a CLDR calendar type: #{inspect(value)} is given as #{where}.",
        trigger: inspect(value),
        line_no: meta[:line],
        column: meta[:column]
      )

    %{state | ctx: put_issue(state.ctx, issue)}
  end
end
