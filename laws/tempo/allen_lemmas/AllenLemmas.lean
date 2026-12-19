module

public import Elixir.Tempo.AllenLawsTest

@[expose] public section

/-!
Lemmas for `Tempo.AllenLawsTest`. `Tempo.Allen.Classifier.relation/2` reads
two spans through four `Tempo.Scale.compare/2` calls, so every law of it
splits on how those four pairs of ends compare. `compared` writes
`Scale.compare/2` on two integers as an `if` on `<`, and `order` splits two
integers three ways with what each way rules out, so that `simp` can decide
every `if` the classifier and the laws' definitions make.
-/

open Lynx

namespace Elixir.Tempo.AllenLawsTest

/-- `Scale.compare/2` on two integers, as the `if` its guards make. -/
theorem compared (p q : Int) :
    Elixir.Tempo.Scale.«compare/2» (.integer p) (.integer q) =
      .ok (if p < q then .atom "lt" else if q < p then .atom "gt" else .atom "eq") := by
  by_cases less : p < q
  · simp [Elixir.Tempo.Scale.«compare/2», Erlang.erlang.«</2», Int.compare_eq_lt, less]
  · by_cases greater : q < p
    · simp [Elixir.Tempo.Scale.«compare/2», Erlang.erlang.«</2», Erlang.erlang.«>/2»,
        Int.compare_eq_lt, Int.compare_eq_gt, less, greater]
    · simp [Elixir.Tempo.Scale.«compare/2», Erlang.erlang.«</2», Erlang.erlang.«>/2»,
        Int.compare_eq_lt, Int.compare_eq_gt, less, greater]

/-- Two integers are less, equal or greater, with what each rules out. -/
theorem order (p q : Int) :
    (p < q ∧ ¬q < p ∧ p ≠ q) ∨ (p = q ∧ ¬p < q ∧ ¬q < p) ∨ (q < p ∧ ¬p < q ∧ p ≠ q) := by
  omega

/-- What `alike?/4` holds of four terms: they are integers, and the first
two compare as the last two do. -/
theorem alike_of (p q r s : Term) (alike : «alike?/4» p q r s = .ok Term.true) :
    ∃ a b c d : Int, p = .integer a ∧ q = .integer b ∧ r = .integer c ∧ s = .integer d ∧
      ((a < b ∧ c < d) ∨ (a = b ∧ c = d) ∨ (b < a ∧ d < c)) := by
  cases p <;> simp [«alike?/4», Erlang.erlang.«is_integer/1», Term.false] at alike
  cases q <;> simp at alike
  cases r <;> simp at alike
  cases s <;> simp at alike
  refine ⟨_, _, _, _, rfl, rfl, rfl, rfl, ?_⟩
  -- The second case is what is left of Elixir's `or` once the first fails.
  rcases alike with alike | ⟨_, alike⟩ <;> omega

/-- What `span?/2` holds of two terms: they are integers, the first less. -/
theorem span_of (p q : Term) (span : «span?/2» p q = .ok Term.true) :
    ∃ a b : Int, p = .integer a ∧ q = .integer b ∧ a < b := by
  cases p <;> simp [«span?/2», Erlang.erlang.«is_integer/1», Term.false] at span
  cases q <;> simp at span
  exact ⟨_, _, rfl, rfl, by simpa [Erlang.erlang.«</2», Int.compare_eq_lt] using span⟩

-- Some 400 placings of three spans survive the split, too many for the
-- heartbeats a law's own proof may take.
set_option maxHeartbeats 4000000 in
/-- `composition_complete`'s `ensures/6` holds of three integer spans, for
every dispatcher: `compose/2` dispatches only to raise for a value that is
not a relation. -/
theorem composition_listed (u v w x y z : Int) (_ : u < v) (_ : w < x) (_ : y < z)
    (dispatch : Dispatcher) :
    «composition_complete:ensures/6» dispatch (.integer u) (.integer v) (.integer w)
      (.integer x) (.integer y) (.integer z) = .ok Term.true := by
  simp only [«composition_complete:ensures/6», Elixir.Tempo.Allen.Classifier.«relation/2», compared]
  -- The twelve comparisons the three classifications make, the first to
  -- the second, the second to the third and the first to the third; a way
  -- the spans cannot be placed is dropped as soon as it is made.
  rcases order u w with ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ | ⟨h1, k1, n1⟩ <;>
    (try omega) <;>
    rcases order v x with ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ | ⟨h2, k2, n2⟩ <;>
    (try omega) <;>
    rcases order v w with ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ | ⟨h3, k3, n3⟩ <;>
    (try omega) <;>
    rcases order u x with ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ | ⟨h4, k4, n4⟩ <;>
    (try omega) <;>
    rcases order w y with ⟨h5, k5, n5⟩ | ⟨h5, k5, n5⟩ | ⟨h5, k5, n5⟩ <;>
    (try omega) <;>
    rcases order x z with ⟨h6, k6, n6⟩ | ⟨h6, k6, n6⟩ | ⟨h6, k6, n6⟩ <;>
    (try omega) <;>
    rcases order x y with ⟨h7, k7, n7⟩ | ⟨h7, k7, n7⟩ | ⟨h7, k7, n7⟩ <;>
    (try omega) <;>
    rcases order w z with ⟨h8, k8, n8⟩ | ⟨h8, k8, n8⟩ | ⟨h8, k8, n8⟩ <;>
    (try omega) <;>
    rcases order u y with ⟨h9, k9, n9⟩ | ⟨h9, k9, n9⟩ | ⟨h9, k9, n9⟩ <;>
    (try omega) <;>
    rcases order v z with ⟨h10, k10, n10⟩ | ⟨h10, k10, n10⟩ | ⟨h10, k10, n10⟩ <;>
    (try omega) <;>
    rcases order v y with ⟨h11, k11, n11⟩ | ⟨h11, k11, n11⟩ | ⟨h11, k11, n11⟩ <;>
    (try omega) <;>
    rcases order u z with ⟨h12, k12, n12⟩ | ⟨h12, k12, n12⟩ | ⟨h12, k12, n12⟩ <;>
    first
    | omega
    | (subst_vars
       simp [Elixir.Tempo.Allen.Classifier.«classify/4», *]
       rfl)

end Elixir.Tempo.AllenLawsTest
