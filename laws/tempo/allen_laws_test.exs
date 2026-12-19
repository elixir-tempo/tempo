defmodule Tempo.AllenLawsTest do
  use ExUnit.Case, async: true
  use Lynx.Case

  alias Tempo.Allen.Classifier

  @relations [
    :precedes,
    :meets,
    :overlaps,
    :finished_by,
    :contains,
    :starts,
    :equals,
    :started_by,
    :during,
    :finishes,
    :overlapped_by,
    :met_by,
    :preceded_by
  ]

  # Allen's thirteen relations of a span `{a1, a2}` to a span `{b1, b2}`, as
  # Allen defines them by the order of their ends. Spans are half-open and
  # have length, so `a1 < a2` and `b1 < b2`.
  laws "Allen's classifier" do
    # `Tempo.Allen.inverse/1` raises an `ArgumentError` naming a value that is
    # not a relation, which the classifier never returns. Building it reaches
    # `inspect` and `Enum`, over lists and maps only.
    cutoff &Kernel.inspect/1
    cutoff_impls Enumerable, except: [List, Map]

    # A1: the classifier answers the relation Allen's definition gives.
    law relation_is_definition(a1, a2, b1, b2),
      requires: span?(a1, a2) and span?(b1, b2),
      ensures: holds?(Classifier.relation({a1, a2}, {b1, b2}), a1, a2, b1, b2),
      proof: ~LEAN"""
      obtain ⟨w, rfl⟩ : ∃ n, a1 = .integer n := by
        cases a1 <;> simp_all [«relation_is_definition:requires/4», «span?/2», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      obtain ⟨x, rfl⟩ : ∃ n, a2 = .integer n := by
        cases a2 <;> simp_all [«relation_is_definition:requires/4», «span?/2», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      obtain ⟨y, rfl⟩ : ∃ n, b1 = .integer n := by
        cases b1 <;> simp_all [«relation_is_definition:requires/4», «span?/2», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      obtain ⟨z, rfl⟩ : ∃ n, b2 = .integer n := by
        cases b2 <;> simp_all [«relation_is_definition:requires/4», «span?/2», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      simp [«relation_is_definition:requires/4», «span?/2», Erlang.erlang.«is_integer/1»,
        Erlang.erlang.«</2», Int.compare_eq_lt] at requires
      obtain ⟨_, _⟩ := requires
      have compared (p q : Int) :
          Elixir.Tempo.Scale.«compare/2» (.integer p) (.integer q) =
            .ok (if p < q then .atom "lt" else if q < p then .atom "gt" else .atom "eq") := by
        by_cases less : p < q
        · simp [Elixir.Tempo.Scale.«compare/2», Erlang.erlang.«</2», Int.compare_eq_lt, less]
        · by_cases greater : q < p
          · simp [Elixir.Tempo.Scale.«compare/2», Erlang.erlang.«</2», Erlang.erlang.«>/2»,
              Int.compare_eq_lt, Int.compare_eq_gt, less, greater]
          · simp [Elixir.Tempo.Scale.«compare/2», Erlang.erlang.«</2», Erlang.erlang.«>/2»,
              Int.compare_eq_lt, Int.compare_eq_gt, less, greater]
      simp only [«relation_is_definition:ensures/4», Elixir.Tempo.Allen.Classifier.«relation/2»,
        compared]
      -- The four comparisons the classifier makes, each less, equal or greater,
      -- with what each rules out.
      have order (p q : Int) :
          (p < q ∧ ¬q < p ∧ p ≠ q) ∨ (p = q ∧ ¬p < q ∧ ¬q < p) ∨ (q < p ∧ ¬p < q ∧ p ≠ q) := by
        omega
      rcases order w y with ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ <;>
        rcases order x z with ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ <;>
        rcases order x y with ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ <;>
        rcases order w z with ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ <;>
        first
        | omega
        | (clear order compared
           subst_vars
           simp [Elixir.Tempo.Allen.Classifier.«classify/4», «holds?/5», Erlang.erlang.«</2»,
             Erlang.erlang.«==/2», Int.compare_eq_lt, *]
           done)
      """

    # A1: of Allen's thirteen relations, exactly the one the classifier answers
    # holds, so the definitions are exclusive and exhaustive.
    law one_relation_holds(a1, a2, b1, b2),
      requires: span?(a1, a2) and span?(b1, b2),
      ensures: holding(a1, a2, b1, b2) == [Classifier.relation({a1, a2}, {b1, b2})],
      proof: ~LEAN"""
      obtain ⟨w, rfl⟩ : ∃ n, a1 = .integer n := by
        cases a1 <;> simp_all [«one_relation_holds:requires/4», «span?/2», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      obtain ⟨x, rfl⟩ : ∃ n, a2 = .integer n := by
        cases a2 <;> simp_all [«one_relation_holds:requires/4», «span?/2», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      obtain ⟨y, rfl⟩ : ∃ n, b1 = .integer n := by
        cases b1 <;> simp_all [«one_relation_holds:requires/4», «span?/2», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      obtain ⟨z, rfl⟩ : ∃ n, b2 = .integer n := by
        cases b2 <;> simp_all [«one_relation_holds:requires/4», «span?/2», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      simp [«one_relation_holds:requires/4», «span?/2», Erlang.erlang.«is_integer/1»,
        Erlang.erlang.«</2», Int.compare_eq_lt] at requires
      obtain ⟨_, _⟩ := requires
      have compared (p q : Int) :
          Elixir.Tempo.Scale.«compare/2» (.integer p) (.integer q) =
            .ok (if p < q then .atom "lt" else if q < p then .atom "gt" else .atom "eq") := by
        by_cases less : p < q
        · simp [Elixir.Tempo.Scale.«compare/2», Erlang.erlang.«</2», Int.compare_eq_lt, less]
        · by_cases greater : q < p
          · simp [Elixir.Tempo.Scale.«compare/2», Erlang.erlang.«</2», Erlang.erlang.«>/2»,
              Int.compare_eq_lt, Int.compare_eq_gt, less, greater]
          · simp [Elixir.Tempo.Scale.«compare/2», Erlang.erlang.«</2», Erlang.erlang.«>/2»,
              Int.compare_eq_lt, Int.compare_eq_gt, less, greater]
      simp only [«one_relation_holds:ensures/4», Elixir.Tempo.Allen.Classifier.«relation/2»,
        compared]
      -- The four comparisons the classifier makes, each less, equal or greater,
      -- with what each rules out.
      have order (p q : Int) :
          (p < q ∧ ¬q < p ∧ p ≠ q) ∨ (p = q ∧ ¬p < q ∧ ¬q < p) ∨ (q < p ∧ ¬p < q ∧ p ≠ q) := by
        omega
      rcases order w y with ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ <;>
        rcases order x z with ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ <;>
        rcases order x y with ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ <;>
        rcases order w z with ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ <;>
        first
        | omega
        | (clear order compared
           subst_vars
           simp [Elixir.Tempo.Allen.Classifier.«classify/4», «holds?/5», Erlang.erlang.«</2»,
             Erlang.erlang.«==/2», «holding/4», «holding/5», Int.compare_eq_lt, *]
           done)
      """

    # A2: two spans stand in inverse relations, each to the other.
    law converse(a1, a2, b1, b2),
      requires: span?(a1, a2) and span?(b1, b2),
      ensures:
        Classifier.relation({b1, b2}, {a1, a2}) ==
          Tempo.Allen.inverse(Classifier.relation({a1, a2}, {b1, b2})),
      proof: ~LEAN"""
      obtain ⟨w, rfl⟩ : ∃ n, a1 = .integer n := by
        cases a1 <;> simp_all [«converse:requires/4», «span?/2», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      obtain ⟨x, rfl⟩ : ∃ n, a2 = .integer n := by
        cases a2 <;> simp_all [«converse:requires/4», «span?/2», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      obtain ⟨y, rfl⟩ : ∃ n, b1 = .integer n := by
        cases b1 <;> simp_all [«converse:requires/4», «span?/2», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      obtain ⟨z, rfl⟩ : ∃ n, b2 = .integer n := by
        cases b2 <;> simp_all [«converse:requires/4», «span?/2», Erlang.erlang.«is_integer/1», Lynx.Term.false]
      simp [«converse:requires/4», «span?/2», Erlang.erlang.«is_integer/1»,
        Erlang.erlang.«</2», Int.compare_eq_lt] at requires
      obtain ⟨_, _⟩ := requires
      have compared (p q : Int) :
          Elixir.Tempo.Scale.«compare/2» (.integer p) (.integer q) =
            .ok (if p < q then .atom "lt" else if q < p then .atom "gt" else .atom "eq") := by
        by_cases less : p < q
        · simp [Elixir.Tempo.Scale.«compare/2», Erlang.erlang.«</2», Int.compare_eq_lt, less]
        · by_cases greater : q < p
          · simp [Elixir.Tempo.Scale.«compare/2», Erlang.erlang.«</2», Erlang.erlang.«>/2»,
              Int.compare_eq_lt, Int.compare_eq_gt, less, greater]
          · simp [Elixir.Tempo.Scale.«compare/2», Erlang.erlang.«</2», Erlang.erlang.«>/2»,
              Int.compare_eq_lt, Int.compare_eq_gt, less, greater]
      -- `inverse/1` dispatches only to raise for a value that is not a
      -- relation, so the law holds at every depth.
      refine ⟨0, fun depth _ => ?_⟩
      simp only [Lynx.apply_eq, «converse:ensures/4», Elixir.Tempo.Allen.Classifier.«relation/2»,
        compared]
      -- The four comparisons the classifier makes, each less, equal or greater,
      -- with what each rules out.
      have order (p q : Int) :
          (p < q ∧ ¬q < p ∧ p ≠ q) ∨ (p = q ∧ ¬p < q ∧ ¬q < p) ∨ (q < p ∧ ¬p < q ∧ p ≠ q) := by
        omega
      rcases order w y with ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ <;>
        rcases order x z with ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ <;>
        rcases order x y with ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ <;>
        rcases order w z with ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ <;>
        first
        | omega
        | (clear order compared
           subst_vars
           simp [Elixir.Tempo.Allen.Classifier.«classify/4»,
             Erlang.erlang.«==/2», Elixir.Tempo.Allen.«inverse/1», Erlang.erlang.«is_map_key/2»,
             Erlang.erlang.«map_get/2», Lynx.Term.mapLookup_cons,
             *]
           done)
      """
  end

  def span?(from, to) do
    is_integer(from) and is_integer(to) and from < to
  end

  def holding(a1, a2, b1, b2) do
    holding(@relations, a1, a2, b1, b2)
  end

  def holding([], _a1, _a2, _b1, _b2) do
    []
  end

  def holding([relation | rest], a1, a2, b1, b2) do
    if holds?(relation, a1, a2, b1, b2) do
      [relation | holding(rest, a1, a2, b1, b2)]
    else
      holding(rest, a1, a2, b1, b2)
    end
  end

  def holds?(:precedes, _a1, a2, b1, _b2) do
    a2 < b1
  end

  def holds?(:meets, _a1, a2, b1, _b2) do
    a2 == b1
  end

  def holds?(:overlaps, a1, a2, b1, b2) do
    a1 < b1 and b1 < a2 and a2 < b2
  end

  def holds?(:finished_by, a1, a2, b1, b2) do
    a1 < b1 and a2 == b2
  end

  def holds?(:contains, a1, a2, b1, b2) do
    a1 < b1 and b2 < a2
  end

  def holds?(:starts, a1, a2, b1, b2) do
    a1 == b1 and a2 < b2
  end

  def holds?(:equals, a1, a2, b1, b2) do
    a1 == b1 and a2 == b2
  end

  def holds?(:started_by, a1, a2, b1, b2) do
    a1 == b1 and b2 < a2
  end

  def holds?(:during, a1, a2, b1, b2) do
    b1 < a1 and a2 < b2
  end

  def holds?(:finishes, a1, a2, b1, b2) do
    b1 < a1 and a2 == b2
  end

  def holds?(:overlapped_by, a1, a2, b1, b2) do
    b1 < a1 and a1 < b2 and b2 < a2
  end

  def holds?(:met_by, a1, _a2, _b1, b2) do
    a1 == b2
  end

  def holds?(:preceded_by, a1, _a2, _b1, b2) do
    b2 < a1
  end
end
