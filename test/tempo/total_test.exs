defmodule Tempo.TotalTest do
  use ExUnit.Case, async: false

  # Every operation on every shape of value answers, or returns or raises a
  # named error. The corpus is every class of value the grammar reads, each
  # shape in each position of each form, and every generated selection
  # (`Tempo.Matrix.Corpus`); the operations are those of `Tempo.Matrix.Cells`.
  #
  # A function may return a value, `{:ok, value}` or `{:error, exception}`.
  # A predicate, a part, a walk and a bang form may raise one of Tempo's own
  # exceptions. Anything else that is raised (a function clause that does not
  # match, a key that is not there, a protocol not implemented) is a defect,
  # and so is an operation that does not come back.
  #
  # The run takes minutes, so it is excluded by default: `mix test --only total`.

  alias Tempo.Conformance
  alias Tempo.Matrix.Cells

  @moduletag :total
  @moduletag timeout: :infinity

  @groups Cells.groups()

  # What Elixir raises for a duration, which names no span and is not walked.
  @allowed ["Protocol.UndefinedError"]

  # A duration is no expression: a function of an expression has no clause
  # for one, which is Elixir's own way of saying so.
  defp not_an_expression?(%{input: "P" <> _}, "FunctionClauseError") do
    true
  end

  defp not_an_expression?(%{input: "-P" <> _}, "FunctionClauseError") do
    true
  end

  defp not_an_expression?(_cell, _module) do
    false
  end

  for group <- @groups do
    test "#{group}: an answer or a named error, for every value" do
      unnamed =
        for %{out: %{"raised" => module}} = cell <- Cells.cells(unquote(group)),
            not String.starts_with?(module, "Tempo."),
            module not in @allowed,
            not not_an_expression?(cell, module) do
          "#{cell.op} of #{cell.input}#{calendar(cell)}#{arg(cell)} raised #{module}"
        end

      assert Enum.empty?(unnamed),
             "#{length(unnamed)} cells raised an error that is not Tempo's:\n" <>
               Enum.join(Enum.take(unnamed, 40), "\n")
    end
  end

  # The conformance fixture `expressions.json` lists what each cell of an
  # expression written by hand refuses, every other cell answering; a cell
  # that changes is a change in what Tempo refuses, and the fixture is
  # written again (`scripts/conformance_fixtures.exs`) when it is meant.
  test "every cell of an expression written by hand answers as the conformance fixture records" do
    fixture = Conformance.fixture("expressions")

    listed =
      for %{"input" => input, "calendar" => calendar, "refusals" => refusals} <-
            fixture["expressions"],
          {kind, keys} <- refusals,
          key <- keys,
          into: %{},
          do: {{input, calendar, key}, kind}

    written = MapSet.new(fixture["expressions"], &{&1["input"], &1["calendar"]})

    differing =
      for group <- @groups,
          cell <- Cells.cells(group),
          MapSet.member?(written, {cell.input, cell.calendar}),
          key = {cell.input, cell.calendar, key(cell)},
          Map.get(listed, key, "answer") != Conformance.kind(cell.out),
          do:
            "#{inspect(key)}: #{Conformance.kind(cell.out)}, fixture #{Map.get(listed, key, "answer")}"

    assert Enum.empty?(differing),
           "#{length(differing)} cells differ from the fixture:\n" <>
             Enum.join(Enum.take(differing, 40), "\n")
  end

  defp key(%{op: op, arg: nil}) do
    op
  end

  defp key(%{op: op, arg: arg}) do
    op <> " @ " <> arg
  end

  defp calendar(%{calendar: nil}) do
    ""
  end

  defp calendar(%{calendar: calendar}) do
    " [#{calendar}]"
  end

  defp arg(%{arg: nil}) do
    ""
  end

  defp arg(%{arg: arg}) do
    " with #{arg}"
  end
end
