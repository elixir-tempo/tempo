defmodule Tempo.AllenLawsTest do
  use ExUnit.Case, async: true
  use Lynx.Case

  alias Tempo.Allen.Classifier

  # The translation probe of plans/formal-verification.md: one law, to see
  # that `Classifier.relation/2` translates and which functions it reaches.
  # Two spans meet where the first ends as the second begins, whatever their
  # other ends.
  laws "Allen's classifier" do
    law meets_where_ends_touch(a_from, boundary, b_to),
      requires: is_integer(a_from) and is_integer(boundary) and is_integer(b_to),
      ensures: Classifier.relation({a_from, boundary}, {boundary, b_to}) == :meets,
      proof: ~LEAN"""
      obtain ⟨x, rfl⟩ : ∃ n, a_from = .integer n := by
        cases a_from <;> simp_all [«meets_where_ends_touch:requires/3», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      obtain ⟨y, rfl⟩ : ∃ n, boundary = .integer n := by
        cases boundary <;> simp_all [«meets_where_ends_touch:requires/3», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      obtain ⟨z, rfl⟩ : ∃ n, b_to = .integer n := by
        cases b_to <;> simp_all [«meets_where_ends_touch:requires/3», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      simp [«meets_where_ends_touch:ensures/3», Elixir.Tempo.Allen.Classifier.«relation/2»,
        Elixir.Tempo.Allen.Classifier.«classify/4», Elixir.Tempo.Scale.«compare/2»,
        Erlang.erlang.«</2», Erlang.erlang.«>/2», Erlang.erlang.«==/2»]
      -- The other three comparisons are made and never read.
      rcases compare x y with _ | _ | _ <;> rcases compare y z with _ | _ | _ <;>
        rcases compare x z with _ | _ | _ <;> rfl
      """
  end
end
