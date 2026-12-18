# TODO

Open work on Tempo 2.0. The design is [plans/architecture-redesign.md](plans/architecture-redesign.md): nine laws, the modules written to them, and a record of each phase as it was built (sections 12 to 20). This file tracks what is open against that design; what is done is recorded where it was decided, in `plans/decisions.md`, and in the git history. It was rewritten on 2026-10-13, cleared of its completed items on 2026-10-15, and put in the house format of five sections on 2026-10-16.

An item is a defect to fix, a decision to take, or work of another kind. What an operation gives a shape of value is not listed cell by cell: `mix test --only total` holds every operation on every value of the corpus to an answer or a named error. Each decision is recorded in `plans/decisions.md` when it is made, with its question, its context and the answer; none is open.

## Open

* [ ] **Write a span of one period as that period** — `Tempo.to_interval(~o"2026Y12M25D")` inspects and writes as `2026Y12M25D/2026Y12M25D`; a user expects the shortest form, `~o"2026Y12M25D"`. Decided 2026-12-18 (the user): print only — `inspect/1` and `Tempo.to_iso8601/1` write a span of exactly one period of its ends' resolution as that period, as `plans/architecture-redesign.md` (line 260) planned, and `to_interval/2` keeps returning the span.
  The printed text then reads back as the value: the same extent (`Tempo.relation/2` gives `:equals`) but not `==`; record it as a decision, and check the guides' expected output and `guides.json` for one-period spans. Rejected: returning the value from `to_interval/2` (revises the law that a value and its span are different expressions), the shortened end `2026Y12M25D/25D`, and `2026Y12M25D/P1D`.

* [ ] **Review a `:matching` option for `drop_when/2`** — asked 2026-12-18 by tempo_holidays: `Tempo.RecurrenceSet.drop_when(member, falls_on: what, matching: [:substitute])` would drop an occurrence only where one of `what` starts at its start and holds the same values under the listed metadata keys, so a substitute day never repeats a holiday's own day, as in date-holidays. It would fix 28 conformance checks (Malaysia's Chinese New Year 2023, Kazakhstan's Nauryz 2026, Spain's substitutes); the cases and the data are in tempo_holidays' `plans/repeated-holidays.md`.
  tempo_holidays proposes the contract `matching: [keys]`: the same start and the same value under each key, an absent key equal to an absent key, `[]` or omitted as in 2.9; cases Kazakhstan 2026 (23 March twice), Malaysia 2023 (23 January twice), NSW 2028 (25 April once).

* [ ] **Struct literals outside patterns** — global rule 15: 133 `%Module{…}` constructions in `lib` (37 files) and 10 in `test`, and 272 `%{x | …}` updates in `lib`, found by the 2026-12-02 release review. Needs a decision on `struct!/2` in the engine's hot paths before the rewrite.

* [ ] **Two-branch `case` written as `if`** — 41 two-branch `case`s in `lib` and 3 in `test` set a constant (`nil`, `:ok`) against a variable or another constant, which the code-style rule makes an `if`; found by the 2026-12-02 release review. Each needs a function clause or `with` where binding first would lose dialyzer's narrowing.

* [ ] **A Rust port.** Decided 2026-10-16 ([plans/translation-assessment.md](plans/translation-assessment.md), section 8): idiomatic Rust, `#![forbid(unsafe_code)]` in its own crates, over ICU4X and `jiff`, with a calendar crate and an astronomy crate beside it, and the Elixir suite run against its core through Rustler while the engine is ported. Its fixtures are written (`census.json`, `guides.json`, beside the five before them).

## Blocked

### Upstream

Every item here is upstream: Tempo follows each library as it is, and the item is closed by a release of that library.

* [ ] **`tz` compiles an hour at -02:00 for America/Scoresbysund on 2024-03-31 that the IANA data does not have.** The zone line `-1:00 EU -01/+00 2024 Mar 31` ends at 00:00 local time, which at the standard offset then in force (-01:00) is 01:00Z, the moment the EU rule begins summer time; `zdump -v America/Scoresbysund` shows one change at 01:00Z, of `isdst` alone, with the offset -01:00 before and after. `Tz.PeriodsProvider.periods("America/Scoresbysund")` has three periods for the day: `+00` from 01:00Z (never the answer, listed after the next), `-02` from 00:00Z and `-01` from 01:00Z, so `DateTime.shift_zone(~U[2024-03-31 00:30:00Z], "America/Scoresbysund", Tz.TimeZoneDatabase)` is 22:30-02:00 where it is 23:30-01:00, and `DateTime.from_naive(~N[2024-03-30 22:30:00], ...)` is ambiguous between +00:00 and -02:00, offsets the zone did not have. The end of a zone line looks to be converted with the offset of the period being built (+00, summer time of the old line) rather than the standard offset. `tz` 0.28.4, tzdata 2026d, found 2026-10-15. The cause is `Tz.PeriodsBuilder`'s `filter_rules_for_zone_line/5`, which reads a rule's start at the previous zone line's standard offset; reported with the one-line fix as [mathieuprog/tz#44](https://github.com/mathieuprog/tz/issues/44), 2026-11-01. `Tempo.Zone.Table` drops the dead record and says what the database says for the rest, tick by tick (`zone_table_test.exs`, `change_of_the_clock_test.exs`).

* [ ] **`tz` has no public list of a zone's periods.** `Tempo.Zone.Transitions.Tz` reads `Tz.PeriodsProvider.periods/1`, which `tz` generates and marks `@moduledoc false`, guarded so that a `tz` without it falls back to sampling, and extends the list through 2100 with `Tz.TimeZoneDatabase.generate_dynamic_periods/3`, `@doc false` too and guarded the same way (decision 98). A public function in `tz` (and one in `tzdata`, whose `Tzdata.periods/1` is public and could be adapted next) would make the table exact by contract. The same gap in Elixir's `Calendar.TimeZoneDatabase`, which answers at a point and gives no period's bounds, is the reason the table exists at all. Requested as [mathieuprog/tz#45](https://github.com/mathieuprog/tz/issues/45), 2026-11-01.

## Deferred

### Performance

Where 2.0 stands against 1.6.4 after the work of 2026-10-15 (decisions 56 to 63 and 73 to 76) and decisions 93 and 96 to 100, and where it could still be faster. Nothing here is needed for the release (decision 37); each item is a measurement first, against `bench/against_1_6_bench.exs`, profiled by layer, and records what it bought in its decision (`plans/reference-architecture-review.md`, section 4, has the profiles the work was ordered by).

The position on 2026-11-08 (Apple M1 Max, Elixir 1.20.5, OTP 29.1.2, JIT), measured side by side and repeated, the two runs within 5% of each other: 1.6.4 built with the Calendrical (1.3.0) and Astro (2.5.0) current at its release, and `main` at `e0a76e92`, after decisions 93 and 96 to 100.

| Case | 1.6.4 | 2.0 | 2.0 / 1.6.4 |
|---|---|---|---|
| compare a month and a day | 0.2 µs | 0.1 µs | 0.40 |
| relate a month and a day | 1.3 µs | 1.4 µs | 1.10 |
| read ten texts | 3,931 µs | 96 µs | 0.02 |
| write ten values | 13.9 µs | 10.4 µs | 0.75 |
| walk the days of a year | 138 µs | 111 µs | 0.80 |
| walk the hours of a spring-forward day | 1.3 µs | 1.9 µs | 1.50 |
| union of two sets of 100 | 126 µs | 316 µs | 2.51 |
| intersection of two sets of 100 | 174 µs | 421 µs | 2.42 |
| difference of two sets of 100 | 172 µs | 422 µs | 2.45 |
| expand the last weekday, 240 | 8.6 ms | 3.2 ms | 0.37 |
| expand weekly MWF, 780 | 3.0 ms | 2.9 ms | 0.98 |
| expand weekdays, 520 | 1.7 ms | 3.4 ms | 2.08 |
| expand the yearly 4th Thursday, 50 | 0.31 ms | 0.58 ms | 1.87 |
| expand daily, 30 | 28 µs | 151 µs | 5.45 |
| expand hourly, 720 | 0.93 ms | 2.6 ms | 2.81 |

The static zone tables reach 2100 for `tz` (decision 98), so every rule here is answered from them: the yearly rule of fifty (to 2072) and the last weekday of 240 months (to 2043) took 1.7 and 4.3 ms before decision 96 and 3.9 and 6.5 with tables to 2032. The matcher's yearly (decision 99) and hourly (decision 100) cases took the yearly rule to 0.58 ms and the hourly to 2.6. The walk of a year's days was 0.51 of 1.6.4 in the table of 2026-11-05 because 1.6.4 measured 215 µs that run; it measures 138 µs on both runs of 2026-11-08.

The engine's cost is in the placing of values. A `%Tempo{}` holds its units as written, and every question of where a value lies (`Tempo.Spans.extent/1`) reads them again through the calendar, a few hundred nanoseconds a time; a span now carries its place (`Tempo.Placed`, decision 74), but a value does not, and a rule the engine expands places each candidate as it is built, tested and bounded. A second representation of a value through the engine was measured and declined (decisions 57 and 63): about a quarter of an occurrence, for two shapes through every module. What is left is below.

* [ ] **A rule the matcher leaves to the engine.** `Tempo.Matcher` compiles a rule of months, days of the month, weekdays, positions and clock readings whose period is a day or coarser, since decision 99 months followed by nested selections of days in a period of a month or a year (the yearly rule of the benchmark), and since decision 100 readings of the clock alone in a period of an hour or a minute (the hourly rule); a rule with a day of the year, a mask, a stepped range, a month counted from the end, a roll, a test of days in a period finer than a day, or a period of a second is the engine's. Each could be compiled the same way; what the matcher takes must stay exact by `rrule_measure_test.exs`, `rfc5545_examples_test.exs` and `cron_test.exs`.

* [ ] **Every calendar question goes through the adapter.** `Tempo.Calendar` dispatches each to the calendar's module (decisions 6 and 8); the default calendar's day numbers are answered by `Calendar.ISO` directly, and a month's labels are asked once a month (decision 75), so the calendar modules are 4 to 5% of a rule's profiled time. Gregorian day-number arithmetic held inline in the walk would remove most of what is left in a date's extent.

### Ideas, not committed to

* [ ] **Revisit the calendar adapter.** Every calendar question goes through `Tempo.Calendar`, and `test/tempo/calendar_surface_test.exs` holds the library to it; what the adapter itself still knows (the `Calendar.ISO` table, the Gregorian for a solar term, Easter and the registry lookup by name) is left as it is for now (2026-10-14).

## Done

* [x] **Calendars are modules, never CLDR types** — global rule 10: `Tempo.Event.date/3`, `Tempo.Duration.compare/3` and `Tempo.from_iso8601/2` refuse a calendar that is no module, guarded by `Tempo.Credo.CldrCalendarType` and `test/tempo/calendar_conformance_test.exs`. 2026-12-02, v2.7.0.

* [x] **A largest unit for a difference.** `Tempo.duration/3` takes `:largest` and `:smallest`, counting the calendar's units by stepping it and the clock's as elapsed time, and `Tempo.Duration.canonical/2` takes `:largest` (decision 111). 2026-11-16.

* [x] **Round to an increment.** `Tempo.round/3` and `Tempo.trunc/2` take a one-unit duration (`~o"PT15M"`), and `rounding: :nearest | :later | :earlier` (decision 110). 2026-11-16.

* [x] **One way to resolve a skipped or repeated reading.** `disambiguation: :compatible | :earlier | :later | :reject` on reading, `Tempo.new/1`, `Tempo.in_zone/3` and `Tempo.shift/3`, defaults unchanged, and a `:gap` or `:fold` error that names both offsets (decision 109). 2026-11-16.

* [x] **Reject a stale offset by default.** A shift its zone does not have then is refused, critical or not, and `offset: :use`, `:prefer` or `:ignore` resolves it (decision 108). 2026-11-16.

* [x] **The zone asked in the engine, and no `:persistent_term` written at runtime** — every zone's table built once as `Tempo.Supervisor` starts, through 2100 for `tz` (decisions 96 and 98): a zone question is 139 ns, from 220; measured against 1.6.4 again at `e0a76e92`. Planned in [plans/resolved-frame.md](plans/resolved-frame.md). 2026-11-08.

* [x] **`Table.Reader` for a set** — a bounded plural expression is a table of its members, their ends and their metadata, for Livebook (decision 107). 2026-11-08.

* [x] **A `Tempo.Intervallic` protocol** — a caller's struct, and Elixir's date and time structs, are related, compared and combined as they are, through one `to_tempo/1` (decisions 101 to 104). 2026-11-08.

* [x] **Lazy streams of structs** — measured and declined: the stream is 4 to 10% of a rule's time, where asking the zone is 34 to 41% (decision 94). 2026-11-05.

* [x] **Comparing two values** — two ISO values on one line are ordered by their written units, 136 ns where placing them took 2.1 µs (decision 93). 2026-11-05.

* [x] **Text that is no calendar is an error** — `Tempo.ICal.parse/2` and `available/2` read with `ical` 3.2.2's `ICal.from_binary/1`, from [expothecary/ical#56](https://github.com/expothecary/ical/issues/56) and [#57](https://github.com/expothecary/ical/pull/57). 2026-11-02.

* [x] **`Tempo.day_start/1`** — a day of a calendar that begins at sunset placed from sunset to sunset at its own place, through Calendrical 2.4's `day_bounds/1` (decision 91). 2026-11-01, v2.3.0.

* [x] **`to_elixir/1` of an interval of traditional months** — a day however written (calendar, ordinal, week, traditional month) is its `Date`, an interval of them a `Date.Range`, and a time of an ordinal or week date keeps its date. 2026-11-01.

* [x] **`zoned?/1` of a set or a recurrence at a time shift** — `zoned?/1`, `floating?/1` and `explain/1` read the clock of an expression's ends, first value and members. 2026-11-01.

* [x] **The test clock's process dictionary** — kept: `Tempo.Clock.Test` holds each test's pinned time in its own process so `async: true` tests keep their own clocks, and the house rule names it an exception beside the locale (user). 2026-10-28.

* [x] **Companions on 2.x** — tempo_sql 0.3.0 and agenda 0.2.0 on hex, both on `ex_tempo ~> 2.1`, reviewed for release with the house code style. 2026-10-28.

* [x] **A zone's DateTime with no database configured** — the conversions to `DateTime` (`Tempo.to_elixir/1`, `Tempo.Interval.instants/1`, `Tempo.now/1`, an event in a zone) ask `Tempo.time_zone_database/0`, where they asked Elixir's UTC-only default and failed; found reviewing tempo_sql. 2026-10-28, v2.1.1.

* [x] **Date rules** — `Tempo.DateRule`, a reader for the date-holidays rule grammar (`2nd Monday in June`, `easter -2`, `15 Nisan`), with the options a holiday dataset needs; published in 2.1.0, and tempo_holidays reads its dataset with it ([plans/date-rule.md](plans/date-rule.md)). 2026-10-28, v2.1.0.

* [x] **Every calendar call a callback** — Tempo asks the calendar a value holds every question a calendar answers; the five calls into Calendrical left (a calendar resolved from its name, the Easter event, the grammar's solar term words) are listed with their reasons in `test/tempo/calendar_surface_test.exs`, which fails on any other (decision 89). A locale's words are read by Localize's parser; the six week-start calendars are built with Calendrical's public `Calendar.Shifted`. 2026-10-28.

* [x] **Counting clock units without walking them** — `Tempo.count/3` counts a clock unit from a span's extent (`Walk.touched/3`): by arithmetic on a floating or fixed clock and in parts of a second, and in a named zone stretch by stretch where its offset holds, a unit at a time across a change; the seconds of 2026 in Paris in 16 ms, where walking them took about 30 s. Checked against the walk across zones and changes of the clock. 2026-10-28.

* [x] **A clock unit walked as each unit touched** — `walk/3` and `count/3` give every clock unit a span begins, ends or lies within, as for a calendar unit and as a named zone already did; a floating or fixed clock's unit now ends at its next whole unit (`Zone.unit_end/4`), and parts of a second and spans with no year step the same way (the user, 2026-10-28). 2026-10-28.

* [x] **`Tempo.count/3`** — how many values of a unit an expression holds, the values `walk/3` gives counted, with the unit always named (the user, 2026-10-28, over a `count/1` that would count a member's children). 2026-10-28.

* [x] **A set in a unit in the order of time** — `2026Y6M{6,7}K` is 6, 7, 13, 14, … and `{15,1}D` the 1st before the 15th, where a set expanded member by member in the order written (decision 88). 2026-10-28.

* [x] **A value with no year placed by a window** — is the part of each occurrence within the window, selected in the whole units of its resolution the window touches and cut to it: one that lay outside the window (`15D` within `2026-06-06`), one the window held only part of (`6M` within `2026-06-10/2026-07-05`, nothing before) and one within a day (`6M` from ten to noon, the whole day before) are placed as the set operations guide says; a span keeps decision 72 (the user, 2026-10-28), and the guide's sentence now says so. 2026-10-28.

* [x] **An open end placed at a window edge finer than its span** — is written to the other end's unit where that reads back to the edge, and else to the edge's own: `to_interval(~o"2026-06/..", within: ~o"2026-06-01T00/2026-06-03T00")` is `2026Y6M/3DT0H`, where it was written `2026Y6M/2026Y6M` and read back as all of June. 2026-10-28.

* [x] **A span with no year placed by a window** — a span's start, or an open start's end, is placed whole where the window holds its first instant (decision 72), so a window finer than its unit no longer raises (`to_interval(~o"6M/8M", within: ~o"2026-06-01T00/2026-06-03T00")`), and an open end is cut at the window's edge (`complement(~o"6M/..", within: ~o"2026")` is January to May again). 2026-10-28.

* [x] **An operand with no year and no window** — an intersection, and a difference from an operand with a year, place an operand with no year on that operand's stretch, as `:within` would (decision 87). 2026-10-28.

* [x] **A set operation's window that is a range** — `:within` given as a range placed no operand with no year (`difference(range, ~o"6K", within: range)` was `:needs_a_year`), and a one-value window placed a wrapping span (`12M/2M` in June) outside it; both now place it as `to_interval/2` does. 2026-10-28.

* [x] **`ex_tempo_network` 1.0.0** — published on hex 2026-10-26 from `v1.0.0` (`0e8bb93`), requiring `{:ex_tempo, "~> 2.0"}`; its gates pass against the republished 2.0.0, its lock moved to it (2026-10-27). It calls the hidden `Tempo.Calendar` in `Tempo.Network.Calendar`, an agreed private seam (`plans/decisions.md`, 15), so a change to the adapter checks it. 2026-10-26.

* [x] **The ISO 8601 amendments** — ISO 8601-1:2019/Amd 1:2022 and ISO 8601-2:2019/Amd 1:2025 against Tempo (decision 86, [plans/iso8601-amendments.md](plans/iso8601-amendments.md)): a carried time shift, 24:00, `overflow: :carry`, canonical durations, expanded years, the conformance guide. 2026-10-27, v2.0.0.

* [x] **Calendrical 2.1, Localize 1.4 and Astro 2.9 from hex** — `mix.exs` requires `~> 2.1`, `~> 1.4` and `~> 2.9`, and the lock holds 2.1.0, 1.4.0 and 2.9.0. 2026-10-26.

* [x] **Calendrical's astronomical years worked out once** — Calendrical 2.1 keeps each Persian and lunisolar year once worked out: the census's fixture test takes 6.5 s, where it took 106 s on 2.0.0, and a never-occurring Persian interval rule 2.7 s, where it took 32.5 s. 2026-10-26.

* [x] **A quiet interval rule's look-ahead placed once a period** — a never-occurring quarterly rule in 61 ms, where it took a second; decision 84. 2026-10-25.

* [x] **A quiet rule walked until its interval's periods come round** — every seventh month or year selects in other months each cycle, and was ended after one; decisions 83 and 84. 2026-10-25.

* [x] **A solar term of a year before 0 fixed**, rechecked through Tempo on Calendrical `fb4a2fe` on 2026-10-16. `Calendrical.Lunisolar.solar_term/3` takes the day of the term's moment with `floor/1` where it took `trunc/1`: `Tempo.Event.date("qingming", -3000, Calendrical.Chinese)` is 6 April -3000, the day its moment (iso day -1095631.11) is in, where it was 7 April; 2026's is unchanged, 5 April.
* [x] **The Localize month-naming defect fixed**, rechecked through Tempo on Localize `ffe8fda9` and Calendrical `ae58f5b` on 2026-10-16. A month that begins after its first day is named from its year and month: `Localize.Date.to_string(%{year: 1751, month: 3, calendar: Calendrical.Reform.England}, format: :yMMM)` is "Mar 1751", where it was an `InvalidValueError`; the fix is Calendrical's (`ae58f5b`). Tempo did not reach it, writing a month by its days (`Mar 25 – 31, 1751`).
* [x] **Two Localize defects fixed**, rechecked through Tempo on Localize `ffe8fda9` and Calendrical `dc9beed` on 2026-10-16. A fiscal date is written as the Gregorian date it is: `Localize.Date.to_string(Date.new!(2027, 2, 10, Calendrical.FiscalYear.AU))` is "Aug 10, 2026", where it was "Aug 10, 2027", so `Tempo.to_string/2` of a fiscal value from July to December names the right year; the fiscal year and its ranges are unchanged. A day of the month a year turns in is read back in the year it was written with: `Tempo.parse("March 20, 1700", calendar: Calendrical.Julian.March25)` is `1700Y13M20D`, where it was `1699Y13M20D`. 2026-10-16.

* [x] **Answer fixtures for ports**: `census.json` (the census's full forms, values with no year, shapes and 985 selections in 27 calendars) and `guides.json` (1,646 calls the guides' examples make, with their answers), each read by Tempo's own tests. 2026-10-16.

* [x] **A value with no year converted to another calendar was placed in year 0**: one that names no date now keeps its form, a day of the week renumbered for the other calendar (decision 80), and one that names a month, a day or a week is `:needs_a_year`. 2026-10-16.

* [x] **A day of the week by its name in the parts of what is built** (`Tempo.new/1`, `Tempo.selection/1`, `Tempo.every/2`'s `:select`), numbered in the expression's calendar; `tempo_holidays` hands its weekdays to Tempo by name, its conformance unchanged (168,186 matched, 0 mismatched). 2026-10-16.

* [x] **A day of the week is the nth day of the expression's week, everywhere** (decision 80): every calendar and `[u-fw=…]` week start, in values, selections, rules, workdays, the builder and `explain/1`. 2026-10-16.

* [x] **A range of positions that reaches the end selected nothing** (`2026Y6ML1K{2..-1}IN`): each end is now counted, from the end where it is negative, before the range is walked, as a range of a unit's values is. 2026-10-16.
