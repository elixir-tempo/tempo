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

    postlude ["allen_lemmas"]

    # A1: the classifier answers the relation Allen's definition gives.
    law relation_is_definition(a1, a2, b1, b2),
      requires: span?(a1, a2) and span?(b1, b2),
      ensures: holds?(Classifier.relation({a1, a2}, {b1, b2}), a1, a2, b1, b2),
      proof: ~LEAN"""
      simp only [«relation_is_definition:requires/4», Lynx.Term.true, Lynx.Except.andAlso_eq_true] at requires
      obtain ⟨first, second⟩ := requires
      obtain ⟨w, x, rfl, rfl, _⟩ := span_of _ _ first
      obtain ⟨y, z, rfl, rfl, _⟩ := span_of _ _ second
      simp only [«relation_is_definition:ensures/4», Elixir.Tempo.Allen.Classifier.«relation/2»,
        compared]
      -- The four comparisons the classifier makes, each less, equal or greater.
      rcases order w y with ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ <;>
        rcases order x z with ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ <;>
        rcases order x y with ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ <;>
        rcases order w z with ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ <;>
        first
        | omega
        | (subst_vars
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
      simp only [«one_relation_holds:requires/4», Lynx.Term.true, Lynx.Except.andAlso_eq_true] at requires
      obtain ⟨first, second⟩ := requires
      obtain ⟨w, x, rfl, rfl, _⟩ := span_of _ _ first
      obtain ⟨y, z, rfl, rfl, _⟩ := span_of _ _ second
      simp only [«one_relation_holds:ensures/4», Elixir.Tempo.Allen.Classifier.«relation/2»,
        compared]
      -- The four comparisons the classifier makes, each less, equal or greater.
      rcases order w y with ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ <;>
        rcases order x z with ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ <;>
        rcases order x y with ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ <;>
        rcases order w z with ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ <;>
        first
        | omega
        | (subst_vars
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
      simp only [«converse:requires/4», Lynx.Term.true, Lynx.Except.andAlso_eq_true] at requires
      obtain ⟨first, second⟩ := requires
      obtain ⟨w, x, rfl, rfl, _⟩ := span_of _ _ first
      obtain ⟨y, z, rfl, rfl, _⟩ := span_of _ _ second
      -- `inverse/1` dispatches only to raise for a value that is not a
      -- relation, so the law holds at every depth.
      refine ⟨0, fun depth _ => ?_⟩
      simp only [Lynx.apply_eq, «converse:ensures/4», Elixir.Tempo.Allen.Classifier.«relation/2»,
        compared]
      -- The four comparisons the classifier makes, each less, equal or greater.
      rcases order w y with ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ <;>
        rcases order x z with ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ <;>
        rcases order x y with ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ <;>
        rcases order w z with ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ <;>
        first
        | omega
        | (subst_vars
           simp [Elixir.Tempo.Allen.Classifier.«classify/4»,
             Erlang.erlang.«==/2», Elixir.Tempo.Allen.«inverse/1», Erlang.erlang.«is_map_key/2»,
             Erlang.erlang.«map_get/2», Lynx.Term.mapLookup_cons,
             *]
           done)
      """

    # A3: the classifier reads how the ends compare and nothing else: two
    # pairs of spans whose ends compare alike stand in one relation.
    law order_alone(a1, a2, b1, b2, c1, c2, d1, d2),
      requires:
        alike?(a1, b1, c1, d1) and alike?(a2, b2, c2, d2) and alike?(a2, b1, c2, d1) and
          alike?(a1, b2, c1, d2),
      ensures: Classifier.relation({a1, a2}, {b1, b2}) == Classifier.relation({c1, c2}, {d1, d2}),
      proof: ~LEAN"""
      simp only [«order_alone:requires/8», Lynx.Term.true, Lynx.Except.andAlso_eq_true] at requires
      obtain ⟨⟨⟨first, second⟩, third⟩, fourth⟩ := requires
      obtain ⟨w, y, w', y', rfl, rfl, rfl, rfl, _⟩ := alike_of _ _ _ _ first
      obtain ⟨x, z, x', z', rfl, rfl, rfl, rfl, _⟩ := alike_of _ _ _ _ second
      obtain ⟨_, _, _, _, ⟨⟩, ⟨⟩, ⟨⟩, ⟨⟩, _⟩ := alike_of _ _ _ _ third
      obtain ⟨_, _, _, _, ⟨⟩, ⟨⟩, ⟨⟩, ⟨⟩, _⟩ := alike_of _ _ _ _ fourth
      simp only [«order_alone:ensures/8», Elixir.Tempo.Allen.Classifier.«relation/2», compared]
      -- Each comparison of the first pair of spans fixes the matching one of
      -- the second, so every other way of the second's is impossible.
      rcases order w y with ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ <;>
        rcases order x z with ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ <;>
        rcases order x y with ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ <;>
        rcases order w z with ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ <;>
        rcases order w' y' with ⟨g1, j1, m1⟩ | ⟨g1, j1, m1⟩ | ⟨g1, j1, m1⟩ <;>
        (try omega) <;>
        rcases order x' z' with ⟨g2, j2, m2⟩ | ⟨g2, j2, m2⟩ | ⟨g2, j2, m2⟩ <;>
        (try omega) <;>
        rcases order x' y' with ⟨g3, j3, m3⟩ | ⟨g3, j3, m3⟩ | ⟨g3, j3, m3⟩ <;>
        (try omega) <;>
        rcases order w' z' with ⟨g4, j4, m4⟩ | ⟨g4, j4, m4⟩ | ⟨g4, j4, m4⟩ <;>
        first
        | omega
        | (subst_vars
           simp [Elixir.Tempo.Allen.Classifier.«classify/4», Erlang.erlang.«==/2», *]
           done)
      """

    # A4: the composition table is complete for spans of any length: the
    # relation of a first span to a third is one the table lists for its
    # relation to a second and the second's to the third.
    law composition_complete(a1, a2, b1, b2, c1, c2),
      requires: span?(a1, a2) and span?(b1, b2) and span?(c1, c2),
      ensures:
        listed?(
          Classifier.relation({a1, a2}, {c1, c2}),
          Tempo.Allen.compose(
            Classifier.relation({a1, a2}, {b1, b2}),
            Classifier.relation({b1, b2}, {c1, c2})
          )
        ),
      proof: ~LEAN"""
      simp only [«composition_complete:requires/6», Lynx.Term.true, Lynx.Except.andAlso_eq_true] at requires
      obtain ⟨⟨first, second⟩, third⟩ := requires
      obtain ⟨u, v, rfl, rfl, _⟩ := span_of _ _ first
      obtain ⟨w, x, rfl, rfl, _⟩ := span_of _ _ second
      obtain ⟨y, z, rfl, rfl, _⟩ := span_of _ _ third
      -- `compose/2` dispatches only to raise for a value that is not a
      -- relation, so the law holds at every depth.
      refine ⟨0, fun depth _ => ?_⟩
      simp only [Lynx.apply_eq]
      exact composition_listed _ _ _ _ _ _ ‹_› ‹_› ‹_› _
      """
  end

  def listed?(_relation, []) do
    false
  end

  def listed?(relation, [relation | _rest]) do
    true
  end

  def listed?(relation, [_other | rest]) do
    listed?(relation, rest)
  end

  def alike?(p, q, r, s) do
    is_integer(p) and is_integer(q) and is_integer(r) and is_integer(s) and
      ((p < q and r < s) or (p == q and r == s) or (p > q and r > s))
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
