# Formal verification with Lynx

**Status:** deferred, 2026-12-19

Allen's laws (pick 1, A1 to A4) are proven and run in CI. The sweep's laws (pick 2) are deferred (decision 123): the sweep's code reaches `Enum` functions Lynx does not model, and refactoring it into a closure-free core for the proof was declined for now.

This plan looks at where formal verification with José Valim's Lynx would pay off in Tempo, as it has in Localize (`~/Development/localize/localize/plans/formal-verification.md`). It ranks the candidates by how much of Tempo rests on them and how far a proof reaches beyond today's tests, then picks two. The first is Allen's relations: the classifier, its inverses, and the composition table derived from it. The second is the sweep under every set operation, where a proof covers every set where the tests cover sets of a few members. Both work on integer positions alone, which is the part of Tempo Lynx can reach. Placement on the time line, calendars and time zones cannot be reached, and the defect history says most of Tempo's algebra defects were there, so this plan also says what the proofs will not catch.

## What Lynx is

Lynx proves properties of Erlang and Elixir programs in Lean 4. It translates the BEAM debug information of every function a law reaches, the standard library included, into Lean definitions, so what is proven is the compiled code, not a model of it. A law is written in a test module that `use`s `Lynx.Case`: `requires:` is an Elixir expression for the input domain, `ensures:` an Elixir expression that must be `true`, and `proof:` a `~LEAN` sigil. Lean's kernel checks every proof, and Lynx rejects `sorry` and every axiom beyond Lean's standard three, so a coding agent can write proofs without being able to prove a false law. A law can only be proven when the computation returns, so every law also proves the function returns, without raising or looping, for every input `requires:` admits.

Version 0.4.0 is on hex (2026-12-16); Localize's lock holds 0.3.1. What 0.4.0 adds that matters here: `lists:keysort/2` is modelled, "so that `Enum.sort_by/2,3` and `List.keysort/2` translate" (its `CHANGELOG.md`), and the sweep sorts with `Enum.sort_by/2`. The rest of 0.4.0 is concurrency (server laws, ETS), which Tempo's core does not need.

The limits Localize found, as they apply to Tempo:

* **No I/O** — nothing that reads a file is provable. Calendrical's astronomical calendars read Astro's JPL ephemeris, so no law can reach a calendar question that goes there.

* **The concurrency model starts empty** — `:persistent_term` and ETS are modelled, but a law runs from a fresh runtime with both empty. Tempo's zone tables live in `:persistent_term` and the zone store's ETS table (decision 96), so a law cannot reach a zoned placement with real data.

* **No cycles between modules a law reaches** — a cycle of calls among the modules a law reaches fails with `cyclic module call`. Reachability is by call, not by input.

* **Exported functions only** — a law calls exported functions, so an entry point it needs is public with `@doc false`.

* **Proofs follow the compiled code** — an Elixir, OTP or dependency upgrade can break a proof where the behaviour is unchanged; that is a signal to re-prove, not a regression.

* **Toolchain** — Lynx needs Elixir 1.18 or later and Lean through Elan. Tempo's floor is 1.17, so Lynx is a dependency of a `laws` environment only, as in Localize.

## When a proof beats a test

Tempo already holds its algebra to independent models. `test/tempo/set_operations_test.exs` runs every pair of sets of up to two members between four points against `Tempo.Matrix.Sets`, and generated sets of up to four members between nine. `test/tempo/allen_axioms_test.exs` checks the composition table's soundness over spans with ends in `0..6`, and `mix test --only total` runs every operation on every value of the corpus. Where a domain is that small, the exhaustive test is a proof by enumeration and Lynx adds nothing.

Lynx earns its cost on statements about every value of an unbounded domain: every pair of integer spans, every set of any size. The sweep's correctness for sets of five members, or a hundred, or for positions a microsecond apart in a span of centuries, is today an inference from the small cases. The composition table is derived over a line of eight points and used for spans of any length, which is right only because Allen's classifier reads the order of the endpoints and nothing else; that argument is not written down anywhere, and a proof would make it a theorem.

## The candidates

| Candidate | What rests on it | Reachable by Lynx | Beyond today's tests |
|---|---|---|---|
| Allen's classifier, inverses, composition | `Tempo.relation/2`, `Tempo.Allen`'s predicates, `Tempo.Allen.compose/2` | Yes: four integer comparisons | Composition for spans of any length |
| The batch sweep | `intersection/3`, `difference/3`, `symmetric_difference/3`, `complement/2`, `IntervalSet.coalesce/2`, the measures | Probably as it stands | Every set, not two or four members |
| The `members_*` filters | `members_overlapping/3`, `members_outside/3`, `members_within/3`, `members_in_exactly_one/3` | Yes: list filters | Every set, and a member cut at a cycle's end |
| The streamed sweep | `union/3`, a difference from an endless operand | Hard: `Stream.resource/3` and `Enumerable` continuations | Endless operands |
| Placement on the line | Every operation, through `Tempo.Spans` | No: calendars, zones, ephemeris | — |
| Selection, recurrence, the reader | `select/3`, `every/2`, `~o` | No: calendar questions throughout | — |

The defect history points both ways. The changelog's algebra fixes are almost all in placement and alignment: week-axis values beside month-axis ones, struct literals with no calendar, mixed offsets, mask and margin values, zoned clock hours. Lynx cannot reach those, and the corpus matrix is the right tool for them. The two fixed in 2.11.0 sit nearer the core: the weeks of a year, in the expander, and a member with no year crossing the year's end, judged by one of its two pieces in the `members_*` filters. The second is exactly the shape of defect a law catches, a filter judging a positioned piece where it should judge the member.

## Pick 1: Allen's relations

### The code

`Tempo.Allen.Classifier.relation/2` reads two spans `{from, to}` through four `Tempo.Scale.compare/2` calls (start against start, end against end, the first's end against the second's start, the first's start against the second's end) and thirteen clauses of a private `classify/4`. It calls nothing else. `Tempo.Allen.inverse/1` reads a literal map. `Tempo.Allen.compose/2` reads `@composition`, a map built when the module compiles by classifying every placing of three spans with ends in `0..7`.

### Properties

Write `rel(a, b)` for `Classifier.relation/2` and `inv` for `Allen.inverse/1`, over spans `a = {a1, a2}` and `b = {b1, b2}` of integers with `a1 < a2` and `b1 < b2`.

* **A1, definition** — `rel(a, b)` is the relation Allen defines by the endpoints: `:precedes` exactly when `a2 < b1`, `:meets` exactly when `a2 = b1`, `:overlaps` exactly when `a1 < b1 < a2 < b2`, and so on through the thirteen. The law states the thirteen conditions in Elixir and proves `rel` returns the one that holds. With A1, "every pair of spans stands in exactly one relation", as the moduledoc says, becomes a theorem: the conditions are exclusive and exhaustive, and `rel` is total.

* **A2, converse** — `rel(b, a) = inv(rel(a, b))`.

* **A3, order alone** — for every strictly increasing integer function `f`, `rel(f(a), f(b)) = rel(a, b)`, where `f` is applied to both ends. Stated with `f` as a parameter, this is an `apply`-level law; stated instead as "`rel` agrees on two quadruples of endpoints that compare alike", it stays pure. Either form is the lemma the composition proof needs.

* **A4, composition is complete** — for every three spans `a`, `b` and `c`, `rel(a, c)` is in `compose(rel(a, b), rel(b, c))`. Today this is checked for ends in `0..6`. With A3 it follows for every integer span: the six ends of three spans take at most six distinct values, so ranking them maps any placing into `0..5` without changing a relation, and the table, built over `0..7`, holds every ranked placing.

* **A5, composition is exact** — every relation the table lists for `(r, s)` is realised by some three spans. This is a statement about the table alone, a finite fact the compile-time derivation already establishes, so it needs no law; it is listed so that A4 is not read as the whole of the table's correctness.

### How Lynx would express them

```elixir
laws "Allen's relations" do
  law converse(a1, a2, b1, b2),
    requires: is_integer(a1) and is_integer(a2) and is_integer(b1) and is_integer(b2) and
                a1 < a2 and b1 < b2,
    ensures: Classifier.relation({b1, b2}, {a1, a2}) ==
               Tempo.Allen.inverse(Classifier.relation({a1, a2}, {b1, b2})),
    proof: ~LEAN"""
    …
    """
end
```

A1 and A2 are case splits on the four comparisons, closed by `omega`: the size of Localize's first laws, and the right place to set up the infrastructure. A4 is the real work: A3 as a lemma, a ranking function on six integers, and a lookup in a 169-entry literal map, which Lean must unfold. If unfolding the map is too heavy, the fallback is a law per row of the table, thirteen laws of thirteen cases, each closed by `omega` over the endpoint conditions.

### What it catches that the tests do not

A classifier edit that is right on short spans and wrong on long ones, which is unlikely, and, more usefully, a change to how the table is derived (a shorter line, a filter) that silently drops a composition only long spans reach. The derivation over `0..7` is sound today because of A3; the law makes that a theorem rather than a comment.

## Pick 2: the sweep under the set operations

### The code

`Tempo.Algebra.intersection/3`, `difference/3`, `symmetric_difference/3` and `covered/3` are public and each calls the private `sweep/5` with a judgment of the two covering counts and a mode, `:by_member` or `:joined`. Their inputs are lists of positioned spans, `%{start: integer(), stop: integer(), span: term(), side: :a | :b}`, and a frame of which the sweep reads only `:length` (the length of a cycle, or `nil` on the line). The sweep turns each member into an open edge and a close edge, groups the edges by position with `Enum.group_by/2`, orders them with `Enum.sort_by/2`, and folds over the positions, applying every edge at a position before judging the counts there. A result opens where the judgment turns true and closes where it turns false. In `:by_member` mode a result is also closed and reopened where the member it is credited to ends while the judgment stays true (decision 42), so that each result carries one member's metadata. On a cycle, `joined/2` joins a result that ends at the cycle's end to one that starts at its start.

Every set operation reaches the sweep through `Tempo.Algebra.aligned/3`, which places the operands with `Tempo.Spans`, and every answer leaves through `Algebra.written/3`, which writes positions back as values. Both are out of reach; the sweep between them is not. It calls only functions of its own module and of `Enum`, `Map`, `List` and `Kernel`, so the public entry points may be lawful as they stand. The first task is a translation probe to find out.

`Tempo.Algebra.members_overlapping/2`, `members_outside/2` and `members_within/2` are list filters over the same positioned spans, with a private `spans_where/2` that judges a member by every piece it was cut into.

### Properties

Write `count(X, p)` for the number of members `m` of `X` with `m.start <= p < m.stop`, and `in?(R, p)` for "some result `r` of `R` has `r.start <= p < r.stop`". The inputs are positioned lists whose members have integer ends with `start <= stop`, on the line (`length: nil`), unless a law says otherwise.

* **S1, pointwise** — for every integer `p`, `in?(intersection(A, B), p)` exactly when `count(A, p) > 0` and `count(B, p) > 0`; likewise `difference` with `count(B, p) = 0`, `symmetric_difference` with exactly one count above zero, and `covered(A, k)` with `count(A, p) >= k`. This is the headline law: the operations are the set operations on the instants covered, for every set.

* **S2, shape** — the results are in order, each has `start < stop`, and each ends at or before the next begins. A result never has no length, and no two overlap.

* **S3, joined runs are maximal** — in `:joined` mode each result ends strictly before the next begins. With S1 and S2 this makes `covered(A, 1)` the unique shortest list of half-open spans covering what `A` covers, which is what `IntervalSet.coalesce/2` promises.

* **S4, crediting** — in `:by_member` mode every result's `:a` (and `:b`, where the judgment needs that side) is the span of a member covering the whole result. This is decision 42 as a theorem: a result carries the metadata of one member that holds all of it.

* **S5, the filters** — `members_overlapping(A, B)` keeps exactly the members of `A` some piece of which overlaps a member of `B`, `members_outside` exactly those no piece of which does, and `members_within` exactly those every piece of which lies within what `B` covers; each keeps the members it keeps in their order. Stated over members cut in two (two pieces sharing a `span`), S5 is the law the year-end defect fixed in 2.11.0 broke.

* **S6, on a cycle** — with `length: n`, and members within `0..n`, S1 holds for positions taken modulo `n` once `joined/2` has joined the result through the cycle's end. This is the shape of the frame where the 2.11.0 defect was, and is a second step after S1 to S5 on the line.

The classical laws (commutativity of intersection on covered instants, De Morgan's laws for complement within a window, the distributive laws) follow from S1 as corollaries about integers, and need no proof about the code beyond it.

### How Lynx would express them

The law's predicates are ordinary Elixir functions: `count/2` over a positioned list, `in?/2` over results, and a shape predicate for the inputs. They are written once and used by the laws and by the existing ExUnit model tests, so the proof and the tests state the same thing.

```elixir
laws "the sweep" do
  law intersection_pointwise(a, b, p),
    requires: Positioned.valid?(a) and Positioned.valid?(b) and is_integer(p),
    ensures: Positioned.in?(Algebra.intersection(a, b, %{length: nil}), p) ==
               (Positioned.count(a, p) > 0 and Positioned.count(b, p) > 0),
    proof: ~LEAN"""
    …
    """
end
```

The proof is an induction over the positions in order with an invariant on the fold's state: the covering lists hold exactly the members open at the position, and the results emitted so far satisfy S1 up to it. The judgment is a function value, so the sweep is `apply`-level in Lynx's model; each operation's law fixes its judgment, so the proof unfolds a known closure. `Enum.group_by/2` and `Enum.sort_by/2` need the lemmas Lynx 0.4.0 states for `lists:keysort/2` (a stable merge sort, a permutation, in order).

### What it catches that the tests do not

* A sweep that is right for the sets the matrix enumerates and wrong for larger ones: an edge ordering that only matters with three members opening at one position, a recrediting step that only matters when a member ends inside a run of four.

* A filter that judges pieces rather than members, the 2.11.0 defect.

* A change to how a position's edges are applied (closes before opens, or the reverse) that changes the answer for members that meet. S1 fixes the half-open reading for every set.

### What it does not catch

Anything before `aligned/3` or after `written/3`: which positions a value is placed at, in which frame, in which zone, and how a result is written back. That is where most of the changelog's algebra defects were, and the corpus matrix (`mix test --only total`) stays the tool for it.

## Infrastructure

Copied from Localize, where it is settled:

* **A `laws` environment** — `{:lynx, "~> 0.4", only: :laws}`, declared only when `Mix.env()` is `:laws`, with the laws in a top-level `laws/` directory that `test_paths` names for that environment alone. `mix test` and the Elixir 1.17 rows never fetch Lynx or need Lean.

* **A `lean-toolchain` file** at the root, naming the Lean version Lynx 0.4.0 is built with.

* **A `laws` CI job** on one toolchain, Elixir 1.21.0-rc.0 on OTP 29.2.1 until 1.21 is released and becomes the lint toolchain, installing Elan with `leanprover/lean-action` and caching `deps` and `_build`; it runs `MIX_ENV=laws mix test`.

* **Shared predicates** — `count/2`, `in?/2` and the input shapes in one module both the laws and the ExUnit model tests call. Localize keeps its in `lib` with `@doc false` (`Localize.Locale.Resolution.Invariants`).

* **Iterating outside ExUnit** — `LYNX_DEBUG=olean` writes the translated modules to `tmp/`, and `lean` with `LEAN_PATH` set checks a scratch file against them in seconds.

### What the probe showed

Run on 2026-12-19 with Lynx 0.4.0, Lean 4.36.0, Elixir 1.20.5 and OTP 29.2.

* **The classifier translates as it stands** — `Classifier.relation/2` and `Scale.compare/2` translate to thirteen match arms and a guarded comparison, and the first law with variables, `meets_where_ends_touch/3` (two spans meet where the first ends as the second begins, whatever their other ends), is proven in `laws/tempo/allen_laws_test.exs` with `simp` and a case split on the three comparisons it never reads.

* **The sweep is closed under calls, but `Enum.group_by/2` does not translate** — the sweep reaches no module of Tempo's but its own, so no refactor is needed for cycles. It needs `cutoff_impls Enumerable, except: [List, Map]` (`Enum` reaches `Enumerable.File.Stream`, which reaches `Enum`) and `cutoff IO` (`Enum.group_by/3` warns through `IO` in its deprecated clause). That deprecated clause also calls `String.to_atom("Dict")` as a module, and Lynx fails the whole translation with `unknown module :Dict`, which no cutoff avoids; the clause is unreachable from the sweep, which passes a function. This is an Elixir defect, fixed in 1.21.0-rc.0 (the atom is now `Elixir.Dict`), and Lynx declined to work around it ([josevalim/lynx#93](https://github.com/josevalim/lynx/issues/93), closed 2026-12-17). On Elixir 1.21.0-rc.0 the sweep translates as it stands, with `cutoff Dict` beside `cutoff IO`, and Lean accepts every definition it reaches and their termination, given `termination_suffix &:lists.seq_loop/4, ~LEAN"partial_fixpoint"`. Because the sweep calls closures (its judgment, and those it passes to `Enum`), a law of it is stated at the `apply` level: its goal is a bound past which every evaluation depth returns `true`, so even a concrete example is not closed by `rfl`, and S1 starts with that bound. The laws therefore run on Elixir 1.21 alone, locally and in CI, until 1.21 is released and becomes the lint toolchain. Every other standard-library call the sweep makes (`Enum.sort_by/2`, `Enum.chunk_by/2`, `Enum.reduce/3`, `Enum.flat_map/2`, `Enum.find/3`, `Map.update!/3`, `Map.merge/2`, `List.delete/2`, `List.first/1`, `in` over a list) translates and terminates, given `termination_suffix &:lists.seq_loop/4, ~LEAN"partial_fixpoint"`.

### What A1 and A2 showed

* **One proof shape serves all three laws** — read the four ends as integers, rewrite `Scale.compare/2` as an `if` on `<`, split each of the classifier's four comparisons three ways with the facts each rules out, and close each of the 81 cases with `omega` (the order is impossible) or `simp` (it is not). A broken definition (`meets` as `a2 <= b1`) fails `one_relation_holds`, and a broken inverse (`overlaps` as its own) fails `converse`.

* **`inverse/1` makes the converse an `apply`-level law** — its clause for a value that is not a relation raises an `ArgumentError`, whose construction dispatches through a protocol, so the law needs `cutoff &Kernel.inspect/1` and `cutoff_impls Enumerable, except: [List, Map]` and is stated with a bound on the evaluation depth. The classifier never returns a value that is not a relation, so any bound does (`refine ⟨0, …⟩`); the map lookup evaluates with `Lynx.Term.mapLookup_cons`.

### What A3 and A4 showed

* **A4 needs no ranking argument** — the plan expected to prove A4 from A3 by ranking six ends into `0..5`. Splitting the twelve comparisons three spans' classifications make, and dropping each impossible placing with `omega` as soon as it is made, leaves some 400 placings, each closed by evaluating `compose/2` on concrete relations with `rfl`. A3 stands as a law of its own: the classifier reads nothing but how the ends compare.

* **A long case analysis goes in the lemma file** — a law's proof runs under Lean's default 200,000 heartbeats, which `set_option maxHeartbeats … in` inside the proof does not lift. `composition_listed` states the law's `ensures` for every dispatcher and carries its own budget; the law applies it. The laws take about 70 seconds, nearly all of it A4.

* **The derivation is what A4 checks** — a table derived on a line of five points instead of eight fails A4 at the first placing it no longer lists, which is the change the plan named.

## Open questions

* **Where the shared predicates live** — in `lib` with `@doc false`, as Localize does, or in `laws/support` compiled only for the `laws` environment, which keeps them out of the package but out of reach of the ExUnit model tests too.

* **The sweep as it stands, or a pure core** — if the translation probe shows the public entry points are closed under calls and translate, the laws go on them directly. If not (a module cycle, an untranslated built-in), the sweep moves into a module of its own that takes positions and an opaque payload, and `Algebra` calls it. Localize had to make that move for locale resolution; Tempo may not.

* **The streamed sweep** — `swept/3` and `merged/2` read their operands through `Enumerable` continuations inside `Stream.resource/3`, which is protocol dispatch and function values throughout. A law that `swept/3` over two lists gives what the batch sweep gives would carry S1 to the endless operations, but it may cost more than it buys; an ExUnit property comparing the two over generated lists may be enough.

## Tasks

### Deferred

* [ ] **S1 to S3** — the sweep pointwise and in shape, on the line, starting with `covered/3`, whose judgment reads one count. Deferred by decision 123: the sweep folds through `Enum.flat_map/2`, `Enum.group_by/2`, `Enum.sort_by/2` and `Enum.reduce/3`, which Lynx translates from Elixir's own code and does not model, with its closures called through the dispatcher; revived by a closure-free core sorting with `:lists.sort/1`, or by Lynx modelling `Enum`.

* [ ] **S4** — crediting in `:by_member` mode. Deferred with S1.

* [ ] **S5** — the `members_*` filters, with members cut in two. Deferred with S1.

* [ ] **S6** — the sweep on a cycle. Deferred with S1.

### Done

* [x] **A3 and A4** — `order_alone` (spans whose ends compare alike stand in one relation) and `composition_complete` (the table derived over `0..7` lists the relation of every three integer spans), with the lemmas they share in `laws/tempo/allen_lemmas/AllenLemmas.lean`. 2026-12-19.

* [x] **A1 and A2** — `relation_is_definition`, `one_relation_holds` and `converse` in `laws/tempo/allen_laws_test.exs`: the classifier returns, for every pair of integer spans, the one relation of Allen's thirteen whose definition holds, and its converse through `Tempo.Allen.inverse/1`. 2026-12-19.

* [x] **Translation probe** — the `laws` environment, the `laws` CI job on Elixir 1.21.0-rc.0, and the classifier's first law; the sweep translates on 1.21. 2026-12-19.
