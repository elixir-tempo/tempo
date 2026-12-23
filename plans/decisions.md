# Decisions of the redesign

The questions put to the user while Tempo 2.0 was built, each with its context, the options and the answer given. It is the record the release documentation is written from: `TODO.md` tracks what is left to build, and this file says why a thing is as it is. A decision is added here when it is made, with its number, and is never rewritten; one that is later changed gets a new entry that names the one it replaces.

Each entry has the same parts: the question, the context it arose in (with what the code did at the time), the options, the decision and its date, and its state (built, or to build).

`guides/design-decisions.md` is the published form, for users of the library and for anyone designing one: the decisions grouped by subject, each with its question, its alternatives, the choice and the reasons, and examples the guide tests run. A decision added here that bears on what Tempo does is added there too.

## 1. The golden comparison with 1.6

* **Question.** Does the suite that compared every answer with the published 1.6 stay?

* **Context.** The comparison recorded 1.6's answer to each cell of a corpus and classified every difference. By phase 8 every difference was classified and the comparison held nothing new.

* **Decision (2026-10-13).** "Retire it, keep only the corpus." The corpus feeds the totality check (every function on every shape answers or returns a named error).

* **State.** Built: `test/support/matrix/cells.ex`.

## 2. The version

* **Question.** Is the redesign 2.0 or 3.0?

* **Context.** The plan was written as "3.0" because a 2.0 had been developed; it was never published.

* **Decision (2026-10-13).** "Version it 2.0.0 (thats never been released)". The plan's text says 3.0 and means 2.0.

* **State.** Built.

## 3. The oldest OTP

* **Question.** Is OTP 26 supported?

* **Decision (2026-10-13).** "No OTP 26. Only OTP 27 and later."

* **State.** Built: a guard in `mix.exs`.

## 4. The engine modules

* **Question.** Are `Tempo.Unit`, `Tempo.Scale`, `Tempo.Zone`, `Tempo.Limit` and the other modules under `lib/tempo/core/` public?

* **Decision (2026-10-13).** "Engine is not part of the API." They are `@moduledoc false`, and the types a caller sees live in `Tempo`.

* **State.** Built.

## 5. Functions of 1.6 left unbuilt

* **Question.** Are `merge/2`, `from_date_range/2`, `season/1` and `Tempo.Interval.through/1` rebuilt?

* **Decision (2026-10-13).** They stay unbuilt.

* **State.** Nothing to build.

## 6. One calendar behaviour

* **Question.** Who owns the contract a calendar meets, and how is `Calendar.ISO` treated, which has none of Calendrical's callbacks?

* **Context.** Tempo asks every calendar question through one hidden module, `Tempo.Calendar`. `Calendar.ISO` is answered for by `Localize.Calendar.ISO`. Three options were put: keep a private adapter, have Calendrical publish a second and smaller behaviour, or swap `Calendar.ISO` for a conforming module at the boundary.

* **Decision (2026-10-13).** "One behaviour, defined by Calendrical, that all calendars conform to, including Localize.Calendar.ISO (although the last one not by `@impl`)." Calendrical depends on Localize, so Localize cannot name the behaviour. The behaviour is primarily, but not only, in support of Tempo, and Calendrical complies fully with both `Calendar` and its own behaviour. The function that says which module answers for `Calendar.ISO` stays in Tempo, since Calendrical is to be optional for Tempo.

* **State.** Built. Calendrical holds `Localize.Calendar.ISO` to every required callback and to its laws test. `leap_month/1`, `weeks_in_month/2` and `month_week/3` left the behaviour on 2026-10-14: nothing called them and another callback answers each.

## 7. A solar term of a value with no calendar

* **Question.** Which calendar reckons a solar term (`qingming`) for a value in the default calendar?

* **Context.** `Localize.Calendar.ISO.solar_term/2` answers `{:error, :undefined}`, as Localize has no astronomy, so the one behaviour does not answer this for `Calendar.ISO`. The options: (1) the adapter asks `Calendrical.Gregorian`, which reckons the terms at the traditional reference, the Chinese calendar's meridian; (2) such a term is an error unless a calendar is written; (3) another module with astronomy answers for `Calendar.ISO`.

* **Decision (2026-10-14).** Option 1.

* **State.** Built: one clause of `Tempo.Calendar.solar_term/3`.

## 8. The calendar adapter stays as it is

* **Question.** Is what the adapter still knows (the `Calendar.ISO` table, the Gregorian for a solar term, Easter, the registry lookup by name) removed now?

* **Decision (2026-10-14).** "If all calendar access is guaranteed ONLY to go through the adapter, we can leave it that way for now and revisit the adapter at a later time."

* **State.** Built: `test/tempo/calendar_surface_test.exs` fails if a library module other than the adapter names a module that answers for a calendar. Beside the guarantee, not under it: Elixir's own date structs call the calendar of the value they are built in, the zone code uses Erlang's `:calendar` for Gregorian seconds, and `Tempo.Workdays` reads a territory's weekdays from Localize.

## 9. Set operations with an operand that has no end

* **Question.** What does `union`, `intersection` or `difference` answer when one operand has no end?

* **Context.** Two cases differed. A recurrence with no end took its other operand as its window, silently. A set read from a stream was refused (`:too_many_values`). The options: refuse both without `:within`, window both by the other operand, or leave them different.

* **Decision (2026-10-14).** Window by the other operand, and where that would be wrong answer with an endless set: "a `union` would return an infinite recurrence - but thats not really different to the recurrence with no end as the first operand." Agreed in full as: the result is as bounded as the mathematics makes it. With A endless and B bounded, `intersection` in either order and `difference(B, A)` lie inside B, so A is windowed by B, which is exact. `union` in either order and `difference(A, B)` are endless sets, in time order, bounded by `:within`; windowing `difference(A, B)` by B would drop all of A after B ends. Of two endless operands, `union` and `difference` are endless sets, and `intersection` is refused without `:within`, since two that never meet (every Monday and every Tuesday) are searched for ever. A recurrence with no end and a set read from a stream follow the one rule.

* **State.** Built, with the two corrections of decision 21: `Tempo.Algebra.streamed/4`, `swept/3` and `merged/2`, `test/tempo/endless_operands_test.exs`.

## 10. The order of a selection by a list of selectors

* **Question.** In what order does `Tempo.select/3` answer when its selector is a list?

* **Context.** A list of selectors answered in the list's order with repeats kept: `Tempo.select(~o"2026-06/2026-07", [~o"20D", ~o"5D"])` was the 20th of June, the 20th of July, the 5th of June, the 5th of July. A list of integers was sorted, with repeats kept: `[20, 5, 5]` was the 5th, the 5th, the 20th. The result is an `:all` set, which everywhere else is in time order. The options: (1) time order, repeats removed; (2) time order, repeats kept; (3) the list's order, documented.

* **Decision (2026-10-14).** Option 1, for a list of selectors and a list of integers alike.

* **State.** Built: `Tempo.Select`, `test/tempo/select_test.exs`.

## 11. A cron expression with no start

* **Question.** What start does `Tempo.Cron.parse/2` give a rule when the caller gives no `:from`?

* **Context.** A cron expression has no start of its own. Tempo invented one, the first minute of 2000: `Tempo.Cron.parse("0 9 * * 1")` was `~o"R/2000Y1M1DT0H0M/P1M/FL1KT9H0MN"`, and `Enum.take/2` of it began at Monday 3 January 2000. An RRULE with no start is read with none: `Tempo.RRule.parse("FREQ=WEEKLY;BYDAY=MO;BYHOUR=9")` is `~o"R/../P1W/FL1KT9HN"`, refused as unbounded until `:within` or a start is given. With `within: ~o"2026-06"` the two gave the same five Mondays. The options: (1) an open start, as an RRULE; (2) keep 2000; (3) start at the present, which makes the reading depend on the clock.

* **Decision (2026-10-14).** Option 1: a cron rule with no `:from` has no start, and needs `:from` or `:within` before it has occurrences.

* **State.** Built: `Tempo.Cron`, `test/tempo/cron_test.exs`.

## 12. `Tempo.to_elixir/1` of an interval of dates

* **Question.** Does `Tempo.to_elixir/1` give a `Date.Range` for an interval?

* **Context.** `Tempo.from_elixir/2` read a `Date.Range`, and `Tempo.to_elixir/1` could not give one back: `Tempo.from_elixir(Date.range(~D[2026-06-15], ~D[2026-06-20]))` was `~o"2026Y6M15D/20D"`, and `Tempo.to_elixir/1` of that was a `Tempo.ConversionError` (`:not_an_elixir_value`). A `Date.Range` holds both its ends, as Tempo reads an end written to a date (law 9), so the two are the same six days. The options: (1) a `Date.Range` for an interval whose two ends are dates, and an error for everything else; (2) a `Date.Range` for a coarser value or interval too (`~o"2026-06"` as 1 to 30 June), which reads back as a span of days, another expression; (3) leave it an error.

* **Decision (2026-10-14).** Option 1. A month, a year, an interval of them, an interval of clock times and a stepped `Date.Range` stay errors.

* **State.** Built: `Tempo.Interop`, `test/tempo/interop_test.exs`.

## 13. RFC 7529's `RSCALE` and `SKIP`, and a week that does not start on Monday

* **Question.** Does 2.0 read an RRULE (and a JSCalendar rule) with `RSCALE`, with `SKIP`, and with a `WKST` other than `MO` where it changes the weeks counted?

* **Context.** The published 1.6 read all three and 2.0 refused them: `FREQ=YEARLY;RSCALE=CHINESE;BYMONTH=1;BYMONTHDAY=1` ("RSCALE (RFC 7529) is not supported"), `FREQ=MONTHLY;BYMONTHDAY=31;SKIP=BACKWARD;RSCALE=GREGORIAN` ("SKIP (RFC 7529) is not supported"), `FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,SU;WKST=SU` ("a WKST other than MO is not supported"). A `WKST` that changes nothing was read (`FREQ=WEEKLY;BYDAY=TU,SU;WKST=SU`); it is significant in a weekly rule with `INTERVAL` above 1 and a yearly rule with `BYWEEKNO`, which three of RFC 5545's own examples are. `RSCALE` names the calendar a rule counts in, which fits the one-calendar rule when the whole recurrence is in that calendar. `SKIP` says what becomes of a day a month lacks: Tempo omits it, RFC 5545's rule, and `BACKWARD` and `FORWARD` need a new part of a rule. A significant `WKST` needs weeks counted from another day than the expression's calendar counts them, for which there was no form. The options: (1) keep refusing all three; (2) read `RSCALE` as the recurrence's calendar and keep refusing the other two; (3) build all three.

* **Decision (2026-10-14).** Option 3: build all three.

* **State.** Built: `WKST` by decision 27, `RSCALE` and `SKIP` by decisions 28 and 29. RFC 5545's three examples that name a week start, and the four of RFC 7529, are read and held to the standards' lists.

## 14. Where a week start lives

* **Question.** RFC 5545's `WKST=SU` asks for weeks counted from Sunday; where does a week start live, when an expression's weeks are its calendar's and an expression has one calendar?

* **Context.** BCP 47 has a key for the first day of the week, `fw`, and the reader already carried it as a suffix tag that changed nothing: `Tempo.from_iso8601("R/2026-06-15/P2W[u-fw=sun]")` was `~o"R/2026Y6M15D/P2W[u-fw=sun]"`, the tag kept in the metadata. The options: (1) a property of the whole expression, written `[u-fw=sun]` once at its end, as the calendar and the zone are; (2) a part of the rule alone, which ISO 8601 has no way to write; (3) a calendar of Sunday weeks, a second calendar module with no IXDTF name.

* **Decision (2026-10-14).** Option 1. The week start is of the whole expression: its weekly cadence, its week numbers and its days of the week. `WKST` reads to it and is written from it. It follows that `2026-W25[u-fw=sun]` is a week that begins on Sunday with its days counted from Sunday, where the text was read as the Monday week with a tag.

* **State.** Built, as decision 27 records: `Tempo.to_week_start/2`, `Tempo.week_start/1`, `test/tempo/week_start_test.exs`.

* **Superseded in part (2026-10-16).** A day of the week on its own is counted from the week's first day too, by decision 80; `2026-06-21[u-fw=sun]` is day 1.

## 15. How `tempo_network` asks a calendar

* **Question.** May the companion package `tempo_network` call Tempo's hidden calendar adapter?

* **Context.** `tempo_network` calls `Tempo.Calendar`, which is `@moduledoc false`, for six questions in one file (`Tempo.Network.Calendar`): the months a year can have, a date's day number and the date of a day number, the days in a week, the years in the calendar's cycle, and the first day of a year. The options: (1) an agreed private seam, the companions of Tempo may call the adapter and other code may not; (2) a small public module in Tempo with the six questions, which fixes part of the adapter's shape before it is revisited (decision 8); (3) the companion calls the calendar's behaviour itself, with its own copy of the `Calendar.ISO` lookup.

* **Decision (2026-10-14).** Option 1: "tempo_network is our work, its ok - at least for now."

* **State.** Nothing to build. A change to `Tempo.Calendar` checks the companions.

## 16. Cron's `28W` to `31W`: a part of a rule that rolls a day to a weekday

* **Question.** Are cron's `28W` to `31W` read, and how?

* **Context.** Cron's `nW` is the weekday nearest day n of the month, without leaving the month. `1W` to `27W` and `LW` were read, `15W` as three rules (the 15th when it is a weekday, the 14th when that is a Friday, the 16th when that is a Monday): `Tempo.Cron.parse("0 9 15W * *", from: ~o"2026-01-01")` was `~o"{R/2026Y1M1D/P1M/FL15D{1,2,3,4,5}KT9H0MN,R/2026Y1M1D/P1M/FL14D5KT9H0MN,R/2026Y1M1D/P1M/FL16D1KT9H0MN}"`. From the 28th the three rules fail: a 30th that is a Sunday rolls to Monday the 31st in a long month and to Friday the 28th in a month of thirty days, and a rule's parts could not say "by the month's length", so `31W` was an error. The options: (1) keep refusing them in 2.0; (2) a part of a rule that rolls a day to the nearest weekday within its month, by which every `nW` is one rule, and which also serves a holiday observed on the nearest weekday (`tempo_holidays`); (3) rules by the length of the month, with a condition for a leap year's February.

* **Decision (2026-10-14).** Option 2, against the recommendation to leave it until after 2.0.

* **State.** Built: `{:roll, convention}` in a rule's parts, applied by `Tempo.Select`; cron's `nW` is `[day: n, roll: :modified_nearest]` and `LW` is `[day: -1, roll: :preceding]`. `test/tempo/roll_test.exs`, `test/tempo/cron_test.exs`.

## 17. How a roll is written

* **Question.** How is the part of a rule that rolls a day to a weekday (decision 16) written as text?

* **Context.** ISO 8601 has no form for it, and a rule that cannot be written is an error of `Tempo.to_iso8601/1`. Tempo had two precedents: the computed-event part inside a selection, a name in parentheses and a letter (`~o"R/../P1Y/FL(easter)eN"`), and a suffix on the whole expression, where RFC 9557 keeps a key that begins with an underscore for experiments (`[_foo=bar]`). The vocabulary existed: `Tempo.roll_to_workday/3` takes `:following`, `:preceding`, `:modified_following` and `:modified_preceding`, the modified ones turning back at the end of the month, and there is `Tempo.nearest_workday/2`. The options: (1) a named part inside the selection, shaped as the event part is, beside the day it rolls: `L31D(modified-nearest)rN`; (2) a suffix on the whole expression, `[_roll=modified-nearest]`, which rolls every day the expression selects and which other readers pass over; (3) no written form, and an error from the writer.

* **Decision (2026-10-14).** Option 1. The letter proposed is `r`; that it is free in the selection grammar is to be checked when it is built.

* **Put with the question, not ruled on.** What a weekday is: Monday to Friday unless the expression names a territory, and that territory's workdays when it does. It was offered as the default and not objected to; it is confirmed or changed when the part is built.

* **State.** Built: `(convention)r`, the letter `r` being free; the conventions are `following`, `preceding`, `nearest` and the three `modified-` forms.

## 18. What a weekday is, for a roll

* **Question.** Which days are the weekdays a roll (decisions 16 and 17) moves a day to?

* **Context.** Put with decision 17 and left open there: the default offered was Monday to Friday unless the expression names a territory. Cron's own `W` means Monday to Friday; a holiday is observed by the working week of where it is kept. `Tempo.workdays/2` and `Tempo.roll_to_workday/3` take a territory, and `Tempo.Territory.resolve/1` is the chain from an option to the application's default and the current locale.

* **Decision (2026-10-14).** "Weekdays are always locale dependent. Use the locale option if one is provided or the current locale (Localize.get_locale/0) if one is not." There is no fixed Monday to Friday: the offer of decision 17 is not taken.

* **What follows.** A rule with a roll has the days of the locale it is asked in, so the functions that give a rule its occurrences take `:locale`, and the same rule answers with other days under a locale whose working week differs (Sunday to Thursday, for one). Cron's `nW` read by Tempo rolls to the locale's weekdays, not to Monday to Friday always.

* **State.** Built: `:locale` on `Tempo.to_interval/2`, `Tempo.members/2` and `Tempo.select/3`, and the territory in force where none is given. See decision 23 for what "in force" is.

## 19. Seasons in the new engine

* **Question.** Do the decisions on seasons of 8 and 9 October 2026 (`plans/seasons-by-locale.md`) hold in 2.0?

* **Context.** Those decisions were built in the unreleased 2.0 and not carried into the rewrite, where a season was read and written and nothing more: `Tempo.to_interval(~o"2026-21")` and `Tempo.to_interval(~o"2026-25")` were a `Tempo.ConversionError` (`:season`), and `:territory` was no option of `Tempo.to_interval/2` or `Tempo.from_iso8601/2`. `TODO.md` said, wrongly, that a season waited on Calendrical. The October decisions: codes 21 to 24 are meteorological, whole months, abstract until a locale or a territory is given (an option of the reader and of `Tempo.to_interval/2`, or the application's default and the current locale), with the hemisphere asked of Localize; codes 25 to 32 are astronomical, from an equinox or a solstice to the next as Astro computes them, and name their hemisphere; a season with no territory to be had is a named error. The options: (1) rebuild those decisions as they stand; (2) rebuild the astronomical codes alone; (3) leave seasons read and written only.

* **Decision (2026-10-14).** Option 1.

* **Put with the question, not ruled on.** The months of a meteorological season (March to May in the north) are a convention and not a computation, so they are held in Tempo with the hemisphere asked of Localize, as in October, and are not Calendrical's to answer.

* **State.** Built, with what decision 22 records: `Tempo.Season`, `Tempo.in_territory/2`, `test/tempo/season_test.exs` and `season_in_force_test.exs`.

## 20. Where the months of a meteorological season are held

* **Question.** Are the months of a meteorological season (March to May in the north) held in Tempo, or are they Calendrical's to answer?

* **Context.** Put with decision 19 and left open there. The months are a convention and not a computation; in October they were held in Tempo, with the hemisphere asked of Localize.

* **Decision (2026-10-14).** "meteorological season months in Tempo is ok for now". Held in Tempo, and open to being moved later.

* **State.** Built: the months are in `Tempo.Season`.

## 21. Two corrections to decision 9, found in building it

* **Question.** None was put: these are two things the building of decision 9 showed, recorded so that the release documents say what is built and not what was first agreed.

* **Of two operands with no end, only the union is answered.** Decision 9 said a `difference` of two such operands is an endless set, on the reasoning that each next member takes finite work. That was wrong: where one operand covers the other from some day on (every week as whole weeks, less every second day as two days), no result is ever come to and the search does not end. The same holds for a symmetric difference. So `intersection`, `difference` and `symmetric_difference` of two operands with no end are a `Tempo.ConversionError` (`:unbounded`) without `:within`, and `union` alone is an endless set.

* **A result with no end keeps apart what abuts.** A sweep of operands that have an end joins two results that meet into one span. An endless recurrence whose occurrences abut (every week, as whole weeks) less a bounded span would be one span that never closes, so the sweep that answers one result at a time ends a result where the members covering it end, and begins another where the next member begins. The time covered is the same; the spans are the operand's members, less what was taken out. With `:within` given to the operation the whole sweep is used and results that meet are joined as before.

* **Also found.** `Tempo.symmetric_difference/3` follows the rule of `union/3` (an endless set with one operand with no end), which decision 9 did not name. A predicate with an operand with no end (`Tempo.within?/2` and its kin) still takes that operand within the other, which answers wrongly in one case at least: every Monday for ever is "within" June. It is in `TODO.md` as a defect and was not changed.

* **Decision.** Mine, in building (2026-10-14); for the user to overrule.

* **State.** Built.

## 22. What the building of seasons settled, and one question it leaves

* **Question.** None was put for the first four: they are where the new engine answers otherwise than the October design, recorded for the release documents. The fifth is open.

* **A season of a hemisphere is kept as it is written.** In October a season of 25 to 32 was read into its dates (`2026-25` was `2026Y3M20D/6M21D`). Law 3 keeps what is written, so `~o"2026-25"` is `2026Y25M` and has its days where they are asked for: 20 March to 20 June 2026, the day of the March equinox to the day before the June solstice, in UTC.

* **A season is walked.** In October a walk of a season was an error. The engine walks any span it has an extent for, so a season yields its days, and an interval of meteorological seasons its months.

* **A season has a length.** A meteorological season is counted in months (`P3M`) and an astronomical one in days (`P93D`), there being no unit of one season.

* **Errors are `Tempo.ConversionError`.** October's `Tempo.AbstractSeasonError` is not rebuilt: a territory on no one side of the equator is the reason `{:no_hemisphere, territory}`, a move by other than whole years `{:season_moved, duration}`, and a season in a calendar that is not the Gregorian `:season`.

* **Open: the order of two seasons of 21 to 24 as they are read.** October said an interval of seasons "is read whatever the order of its seasons", since autumn comes before spring south of the equator, and is held to its order where it is given a hemisphere. EDTF's corpus, which the reader is held to, refuses `2012-24/2012-21`. The reader keeps EDTF's order (spring, summer, autumn, winter), so `2026-23/2026-21`, March to November in Australia, is not read; `Tempo.Interval.new/1` of the two months is the way to it. To decide: conformance with the corpus, or October's reading.

* **Decision.** Mine, in building (2026-10-14); for the user to overrule.

* **State.** Built, the fifth as described.

## 23. What the building of the roll settled

* **Question.** None was put: these are where the building of decisions 16 to 18 chose, recorded for the release documents and for the user to overrule.

* **Six conventions.** A roll is one of the four `Tempo.roll_to_workday/3` had (`following`, `preceding`, `modified-following`, `modified-preceding`) and two new to it and to that function: `nearest`, the closer weekday and the one after on a tie, and `modified-nearest`, the closer weekday of the day's own month, which is cron's `W`.

* **Where no locale is given.** Decision 18 said the current locale (`Localize.get_locale/0`). What is asked is `Tempo.Territory.resolve/1`, the chain every other territory question in Tempo asks: the application's `:default_territory` where it is set, and the current locale's territory otherwise. So a configured default territory comes before the current locale.

* **Which functions take `:locale`.** `Tempo.to_interval/2`, `Tempo.members/2` and `Tempo.select/3`. Enumeration (`Enum`), `Tempo.walk/3` and the set operations take no options of the kind and ask the territory in force.

* **A day rolled out of its period is kept.** The first of February 2026, a Sunday, rolled by `preceding` is Friday 30 January: it is an occurrence of February's repeat, and lies in January. `modified-` conventions never leave the month.

* **A day a month lacks has no weekday near it.** `31W` in June fires on no day, as `31` does not.

* **Two days that roll to one are that day once**, and a position (`instance`) counts the days as they are rolled.

* **A rule with a roll has no RRULE**: `Tempo.RRule.to_string/1` is an error for one, RFC 5545 having no part for it.

* **`LW` changed its form.** It was "the last of Monday to Friday" and is "the last day, rolled back to a weekday", so that it keeps to the locale's working week as `nW` does.

* **Found, for decisions 13 and 14.** A selection already has a week start as a part, `nq` (`1q` is Monday), which the reader reads and the validator refuses unless it is Monday. Decision 14 put the week start on the whole expression as `[u-fw=sun]`; whether `nq` stays beside it, as what a rule of its own says, is to be settled when 13 and 14 are built.

* **Decision.** Mine, in building (2026-10-14); for the user to overrule.

* **State.** Built.

## 24. One notation for a week start

* **Question.** A selection already had a week start as a part, `nq` (`1q` Monday, `7q` Sunday), read and then refused unless it was Monday. Decision 14 put the week start on the whole expression as `[u-fw=sun]`. Do both stay?

* **Context.** The options: (1) keep only `[u-fw=sun]` and remove `nq`, so there is one way to say it and RFC 5545's `WKST` reads to the suffix; (2) keep both, the suffix for the expression and `nq` for one rule's own counting, where a rule could then disagree with its expression; (3) use `nq` and drop the suffix, closest to RFC 5545 and against decision 14, and a week number outside a rule could have no Sunday start.

* **Decision (2026-10-14).** Option 1.

* **State.** Built: `nq` is no longer read or written.

## 25. The order of two seasons of 21 to 24 in an interval

* **Question.** Is an interval of two seasons of 21 to 24 held to the order of their numbers as it is read? It is the question decision 22 left open.

* **Context.** Autumn (March to May) comes before spring (September to November) south of the equator, so `2026-23/2026-21` is March to November in Australia and runs backwards in Britain. The October design read such an interval "whatever the order of its seasons" and held it to its order once it had a hemisphere. EDTF's corpus, which the reader is held to, lists `2012-24/2012-21` and `2012-23/2012-22` as invalid. As built with decision 19, the reader kept the numbers' order: `Tempo.from_iso8601("2026-23/2026-21")` was a `Tempo.IntervalEndpointsError`, and so was `Tempo.in_territory(~o"2026-21/2026-23", :AU)`, rightly, spring to autumn of one year running backwards there. The options: (1) keep EDTF's order, a southern interval being written as months; (2) October's reading, any order read and the order held to only with a territory, two corpus cases becoming recorded departures; (3) any order read only where a territory is named as the text is read, the bare text staying an error.

* **Decision (2026-10-14).** Option 3.

* **State.** Built: with `:territory` or `:locale`, `Tempo.from_iso8601/2` and `Tempo.parse/2` give each season its months before the order of the ends is held to. `Tempo.from_iso8601("2026-23/2026-21", territory: :AU)` is `~o"2026Y3M/11M"`; the same text with no territory, and the `~o` sigil, which has none, are errors as in EDTF. `test/tempo/season_test.exs`.

## 26. A predicate with an operand that has no end

* **Question.** What do `within?/2`, `contains?/2`, `overlaps?/2`, `disjoint?/2`, `equal?/2`, `before?/2`, `after?/2` and `adjacent?/2` answer when an operand has no end?

* **Context.** The predicates did what the set operations did before decision 9: they took the operand with no end within the other operand's extent and compared what was left. That was sometimes right and sometimes wrong: `Tempo.within?(~o"R/2026-06-01/P1W/FL1KN", ~o"2026-06")`, every Monday for ever within June, was `true`. With E the operand with no end and B the one with an end, every case has an answer that needs no search: `within?(E, B)`, `contains?(B, E)`, `equal?`, `before?(E, B)` and `after?(B, E)` are false, what has no end not fitting in what has one; `overlaps?`, `disjoint?`, `within?(B, E)` and `contains?(E, B)` are decided within B's extent, where taking E there is exact; `after?(E, B)`, `before?(B, E)` and `adjacent?` are decided by where E begins. The options: (1) answer by that table, and refuse two operands with no end without `:within`; (2) refuse any predicate with such an operand without `:within`; (3) leave it and say so.

* **Decision (2026-10-14).** Option 1.

* **State.** Built: `Tempo.Algebra.decided/4`, `test/tempo/endless_operands_test.exs`. Two operands with no end raise a `Tempo.ConversionError` (`:unbounded`) without a window.

## 27. How a week start is held, and what building it settled

* **Question.** None was put: this is how decisions 14 and 24 were built, recorded for the release documents and for the user to overrule.

* **A week start is held as the expression's calendar.** An expression written `[u-fw=sun]` is in the Gregorian calendar whose weeks begin on Sunday: a calendar of the same dates that Calendrical builds from the day (`use Calendrical.Base.Month, day_of_week: 7, min_days_in_first_week: 4`), one for each day but Monday, under `Tempo.Calendar.WeeksFrom`. The struct has no new field, the engine asks its calendar as it always does, and law 5 (one expression, one calendar) is what makes the week start the whole expression's. Decision 14 turned down "a calendar of Sunday weeks" as a way to write it, having no name; with `[u-fw=sun]` as its name it is how it is held. The module shows where a value's calendar is inspected as a struct, and nowhere in its text.

* **The Gregorian calendar only.** `[u-fw=sun]` beside `[u-ca=hebrew]` is an error that says so, as is `Tempo.to_week_start/2` of a Hebrew value: another calendar has its own weeks. `[u-fw=mon]` is the calendar as it is, and is not written back.

* **Week 1 is the first week with four days of the year in it**, ISO 8601's rule from another first day, and the weeks RFC 5545 counts for a `WKST`: where weeks begin on Sunday, week 1 of 2026 is 4 to 10 January and week 25 is 21 to 27 June.

* **A day of a numbered week is counted from the day the week begins on**, as decision 14 said: `2026-W25-1[u-fw=sun]` is Sunday 21 June. A weekday on its own is not moved: `1K` in a rule is Monday, and `Tempo.day_of_week/1` is 1 for a Monday, whatever the week start. Building this found that the engine wrote the weekday where it meant the day of the week counted from its first day (the two agree where weeks begin on Monday); it now writes the latter, and `Tempo.day_of_week/1` asks the day itself.

* **Two expressions of different week starts** relate and combine by their days, the second brought to the calendar of the first as two calendars are: a week of one start is the span of its days in the other.

* **`WKST` is kept only where it counts.** RFC 5545 says the day is significant in a weekly rule of every second week or more that names weekdays and a yearly rule that names weeks of the year; there the recurrence is in the weeks of that day, and `Tempo.RRule.to_string/1` writes `WKST` back. Elsewhere it is read and not kept, as before. Under `BYWEEKNO`, `BYDAY=MO` with `WKST=SU` is read as the second day of the week, and written back as `MO`.

* **JSCalendar's `firstDayOfWeek`** is read the same way.

* **Decision.** Mine, in building (2026-10-14); for the user to overrule.

* **State.** Built.

## 28. How `SKIP` is written, and what `RSCALE` gives back

* **Question.** Two things the building of decision 13 has to settle: how RFC 7529's `SKIP` is written in ISO 8601 form, which has no notation for it, and what a rule with `RSCALE` gives as its occurrences.

* **Context.** Put before building, with what was intended. By analogy with the roll of decision 17, `SKIP` is a named part inside the selection with a letter of its own: `(backward)s` and `(forward)s`, beside the day or the month it applies to; `SKIP=OMIT`, the default and RFC 5545's rule, is no part. A recurrence with `RSCALE` is in the calendar named, so its occurrences are values of that calendar (`[u-ca=hebrew]`) and not Gregorian dates, and a caller converts them with `Tempo.to_calendar/2`.

* **Decision (2026-10-14).** "Agreed."

* **State.** Built, as decision 29 records.

## 29. What the building of `RSCALE` and `SKIP` settled

* **Question.** None was put: these are where the building of decisions 13 and 28 chose, and what it found, recorded for the release documents and for the user to overrule.

* **The four examples of RFC 7529 section 4.3 are the test.** Chinese New Year, the Ethiopic thirteenth month, a Hebrew anniversary that starts in a leap month, and a Gregorian leap day with a skip: each is read from the standard's rule and start and held to the Gregorian dates of its table (`test/tempo/rfc7529_test.exs`).

* **A month is named as its calendar names it.** With an `RSCALE` that is not the Gregorian, `BYMONTH` is the month by its name (`traditional_month`, written `5m`), and `5L` its leap month (`5+m`): CLDR's numbering, which Calendrical gives, is RFC 7529's (Adar I is `5L`). A yearly rule takes the month of its start the same way, in any rule from a start of another calendar, with `RSCALE` or without.

* **`RSCALE=GREGORIAN` is the calendar a rule is in with none.** It is written back only where the rule has a `SKIP`, which RFC 7529 gives with an `RSCALE` and not without; a `SKIP` with no `RSCALE`, and a leap month with none, are errors as they are read. A rule of another calendar that steps by weeks, days or the clock and selects by weekday and time of day is written with no `RSCALE`, reading in the Gregorian as itself, as before.

* **A skip is a part of a selection**, `skip: :forward` or `:backward`, written `(forward)s` after the days it moves. A month the year lacks (a leap month in a year with none, a month past the year's last) is changed first, to the month after or the month before, and then a day the month lacks, to the first of the month after or the month's last day. It moves a month and a day of a month, and nothing else a selection names. Two days moved to one are that day once, and a day moved out of its period is kept, as a rolled day is.

* **JSCalendar's `rscale`, `skip` and a `byMonth` of `"5L"`** are read the same way.

* **Found and fixed: a leap month was read as the month before it.** `~o"5774Y5+m8D[u-ca=hebrew]"`, the eighth of Adar I, was given the day of the eighth of Shevat, the note of a leap month being taken off where a number's annotation is. It is 8 February 2014 now, and was 9 January.

* **Found and fixed: a guide gave a wrong date.** `guides/rfc5545_rrule_conformance.md` showed a yearly rule from 15 Nisan 5786 falling on 24 March 2027. The rule had taken the start's month by its place in the year, which is another month in a year with a leap month before it; Passover in 2027 is 22 April, which it gives now. The example had been run, and was wrong.

* **Not done.** A value that names a leap month in a year that has none (`5775Y5+m8D[u-ca=hebrew]`) is read and has no day, where it should be refused as it is read. It is in `TODO.md`.

* **Decision.** Mine, in building (2026-10-14); for the user to overrule.

* **State.** Built.

## 30. An hour a fall-back shows in two parts

* **Question.** What is the value of an hour when a zone's clock goes back into the middle of it, and shows a part of it a second time without coming to its start again?

* **Context.** On 5 April 2026 the Chatham Islands' clock goes from 03:45 back to 02:45, so it shows 02:00 to 03:00, then 03:00 to 03:45, then 02:45 to 03:00 again, then 03:00 to 04:00. The walk of the day gave the four hours in that order, the second showing of each with the offset it has. The value of the second part of the hour from 02:00, `T2H` at +12:45, was sixty minutes long: "02:00 at +12:45" is a moment the clock read 03:00 at +13:45, so the value ran over the forty-five minutes before it, and `Enum.count/1` of its minutes was sixty where the clock showed fifteen. The engine's rule was that a shift written beside a zone "gives the moment, whatever the clock showed", which disagrees here with "an hour is what the clock shows of it". The old design had left this day out of its table for a decision. The options: (1) the value is the part the clock showed, a shift beside a zone saying which showing is meant; (2) leave it, the hours of this day overlapping; (3) the walk yields an interval for a partial showing, a walk of hours then giving values and intervals.

* **Decision (2026-10-14).** Option 1. A shift the zone never has within the unit is still the moment itself. Since decision 108 (2026-11-16) such a shift is refused unless `offset: :use` takes its moment.

* **State.** Built: `Tempo.Zone.shown_from/4`. The day is in the table `test/tempo/change_of_the_clock_test.exs` holds to `DateTime`, twenty-two days now. The value is fifteen minutes long, `Tempo.to_datetime/1` of it is 02:45 at +12:45, and its interval is written `T2HZ12H45M/T3HZ12H45M`: its start as the value itself, which begins where the clock shows it, and not as `T2H45M`, as was said when the question was put.

## 31. The unit relative words are counted in where none is asked for

* **Question.** In which unit does `Tempo.to_relative_string/2` count the difference between an expression and what it is relative to, when the caller names no `:unit`?

* **Context.** The rewrite counted in the first unit the two starts differ in. Porting the old tests of the words showed what that gives: `2026-01-01T00:01` from `2025-12-31T23:59` was "next year", `2026-07-01T01` from `2026-06-30T23` "next month", `2026-06-15T12:00:30` from `2026-06-15T11:59:45` "this hour", `2026` from `2026-06-15` "5 months ago", `2026-06` from `2026-06-15` "14 days ago", `2026-06-15` from `2026-06-15T12:00` "12 hours ago", and `2026-02-01` from `2026-01-31` "next month". The old suite's rule was the largest unit of which a whole one lies between the two, and never a unit finer than the expression's own, which gives "in 2 minutes", "in 2 hours", "in 45 seconds", "this year", "this month", "today" and "tomorrow" for the same. The options were (1) the old rule, (2) the first differing unit with its clock cases made consistent, and (3) to refuse where no unit is given.

* **Decision (2026-10-14).** Option 1.

* **State.** Built in `Tempo.Format`. The unit is the largest of year, month, week, day, hour, minute and second of which a whole one lies between the two starts (a year and a month by the calendar's own, from a day and a time to the same again), unless that is finer than the unit the expression is written to, which is then the unit. A year, a quarter, a month, a week and a day are counted by the calendar's periods on the expression's clock; an hour, a minute and a second by those that pass, so `2026-03-29T04[Europe/Paris]` is "in 2 hours" from `T01` of that day. A unit asked for is counted in as it is. `test/tempo/words_test.exs` holds the examples above and the old suite's.

## 32. Relative words for a floating value beside a zoned one

* **Question.** May `Tempo.to_relative_string/2` count a floating expression from a zoned `:from`, or a zoned one from a floating `:from`, where every other operation on the two is a `Tempo.FrameError`?

* **Context.** The default `:from` is the current second of UTC, so the answer decides what `Tempo.to_relative_string(~o"2026-06-16")` does with no `:from` at all. As built, the floating one was read on the zoned one's clock: `2026-06-16` from `2026-06-15T09:00[Europe/Paris]` was "tomorrow", and so were `2026-06-16[Europe/Paris]` from `2026-06-15` and `2026-06-16T10:00[Europe/Paris]` from `2026-06-15T09:00`. The options were (1) to keep answering on the zoned one's clock, (2) to answer for dates and refuse a floating time of day, close to what the old suite did, and (3) to refuse always, which makes the default `:from` an error for every floating value.

* **Decision (2026-10-14).** Option 1.

* **State.** As built, now documented in `Tempo.to_relative_string/2` as the one place a floating value stands beside a zoned one, and held by `test/tempo/words_test.exs`.

## 33. A time shift that disagrees with the zone beside it

* **Question.** What does Tempo make of a time shift written beside a named zone that the zone does not have at that moment, as in RFC 9557's `2022-07-08T00:14:07+00:00[!Europe/London]`?

* **Context.** RFC 9557 section 3.4 says an application MUST act on such an inconsistency where the zone's suffix has the critical flag `!`, and MAY where it has not; and that `Z` in place of the offset asserts no local time, so `2022-07-08T00:14:07Z[Europe/London]` is never inconsistent. Tempo read all four of the section's figures, critical or not, as the moment the shift gives, and read `+00:00` as `Z`, so it could not tell the form that asserts a local time from the one that does not. Decision 30 had settled that a shift a zone never has within a unit is still the moment itself. The options were (1) to refuse the critical case and keep the rest, (2) to refuse every disagreement, as JavaScript's Temporal does by default, which makes a stored meeting unreadable after a zone's rules change, and (3) to leave it and record the gap.

* **Decision (2026-10-14).** Option 1. Superseded by decision 108 (2026-11-16), which refuses every disagreement and adds the `:offset` option.

* **State.** Built. `Tempo.Validate` refuses a value of a day or finer whose shift asserts a local time the critical zone has neither as the value begins nor as it ends (so either shift of a reading shown twice stands): a `Tempo.ZoneError` with reason `:inconsistent`. It holds at an end of an interval, a member of a set and the start of a recurrence, and for a critical offset written as the zone (`+08:45[!+08:00]`). `+00:00`, `+00` and `Z0H` are held as `[hour: 0, minute: 0]`, apart from `Z` (`[hour: 0]`), and written back as `Z0H0M`; `-00:00` is `Z`, as RFC 9557 section 2 has it. `test/tempo/zone_validation_test.exs` holds the section's figures.

## 34. Numbered weekdays of several days in one rule

* **Question.** How does Tempo read RFC 5545's `BYDAY=2MO,2WE`, the second Monday and the second Wednesday of each month, which it refused, as it refused `1MO,-1FR` and `MO,1TU`?

* **Context.** ISO 8601-2 §12 allows "only one selection rule of the same kind within a selection rule set", and applies a position last, over everything selected, so `L{1,3}K2IN` is the second of the Mondays and Wednesdays taken together (3 June 2026), not the second of each (8 and 10 June). No single ISO 8601-2 selection says the rule. Several numbers on one weekday (`2TU,4TU`, `L2K{2,4}IN`) were read. The options were (1) a set of selections as a Tempo extension, `L{1K2I,3K2I}N`, whose values are taken together, with `COUNT`, `UNTIL`, `BYSETPOS` and times of day applying to them all, (2) a set of recurrences, one for each numbered weekday, which cannot express `COUNT` and is not one RRULE to write back, and (3) to keep refusing.

* **Decision (2026-10-14).** Option 1.

* **State.** Built. A selection holds `{:all, [parts, ...]}`, read from `{…,…}` inside `L…N` and written back so; `Tempo.selection/1` takes `all: [[...], ...]`. Each selection of the set is made in the period, or in each value the parts before it select (`L6M{1K1I,2K}N`, in June), and their values are taken in time order, a value two pick once; the parts after it select within each value, and a position after it counts among all it selects. `Tempo.RRule.parse/2` lowers numbered weekdays of several days, or numbered weekdays beside a `BYSETPOS`, to a set with one selection for each weekday (a weekday written plain beside a numbered one is every one of it), and `Tempo.RRule.to_string/1` writes it back as `BYDAY`. `test/tempo/selection_set_test.exs` holds it to `Date`, and `test/tempo/rrule_measure_test.exs` to the independent expander. The grammar guide and the conformance guides list it among Tempo's own extensions.

## 35. How fast rule expansion must be before release

* **Question.** How much faster must the expansion of a recurrence rule be before 2.0 is released?

* **Context.** `bench/against_1_6_bench.exs` ran one set of cases against 1.6.4 and 2.0. Reading text was thirty times faster, walking and writing a little faster, the set operations about three times slower, and rule expansion 145 to 19,000 times slower: 240 last weekdays of a month took 28 seconds and 36 GB. Two fixes (a clock reading named by number found by arithmetic where the offset is steady, and the children of a steady span found without the zone database) brought that to 18 to 2,000 times slower: 50 yearly fourth Thursdays of November 0.61 s, 240 last weekdays 1.9 s, 720 hours 0.15 s. What remained was structural: each period of a rule is selected in afresh, and in a zone each period asks the database tens of times. The options were (1) to make it fast now, aiming at about ten times 1.6.4 on the same cases, (2) to release and optimise in 2.x, and (3) to fix the zone lookups alone.

* **Decision (2026-10-14).** Option 1.

* **State.** Built, with decision 37. On 2026-10-14 rule expansion stands at 3 to 11 times 1.6.4 on the benchmark's cases, from 145 to 19,000. The work found and fixed three defects: an hourly rule across a repeated hour searched for ever, a time of day selected on a fall-back day missed moments, and decision 36 was put.

## 36. A time of day the clock shows twice, or skips, within a period

* **Question.** What does a selection, or a rule, give for a time of day that a zone's clock shows twice, or skips, within the period it selects in?

* **Context.** Making rule expansion fast (decision 35) found that a selection of a time of day in a day gave both showings of a repeated reading: a daily rule at 01:30 in Chicago had two occurrences on 1 November 2026 (at -05:00 and -06:00), and `Tempo.select` of minute 30 in that day gave 25 values. A value written `2026-11-01T01:30[America/Chicago]` is read as the first showing. RFC 5545 section 3.3.5 says a local time that occurs twice "refers to the first occurrence", and section 3.3.10 says the same of a rule's instances; of a time that does not occur, 3.3.10 says such instances "MUST be ignored" and also that they are read as 3.3.5 reads them, by the offset before the gap. A daily rule at 02:30 gave nothing on 8 March. The options were (1) one answer for selections and rules alike, a reading shown twice within a period being its first showing, as a value written to it is, (2) every moment for a selection and the first showing for a rule, and (3) every moment everywhere.

* **Decision (2026-10-14).** Option 1. A reading the clock skips stays no value, following section 3.3.10's "MUST be ignored".

* **State.** Built in `Tempo.Select`: a period's values are taken once by their reading, the first showing in time. The second showing is kept where the period holds it and not the first, so an hourly rule across a repeated hour still gives each hour that passes. `test/tempo/clock_selection_test.exs` holds both to `DateTime`.

## 37. Whether to carry rule expansion on to ten times 1.6.4

* **Question.** With rule expansion at 5 to 28 times 1.6.4 on the benchmark's cases (from 145 to 19,000), is it carried on to about ten times before 2.0, or accepted?

* **Context.** Daily and hourly rules stood at 16 times: a period costs about 9 µs with no zone, where 1.6.4 took about 1 µs an occurrence, in some twenty computations of an extent a period, spread over building the period, selecting in it, making the occurrence's span and testing its end. The yearly fourth Thursday of November stood at 28 times in Chicago and about 17 floating, the difference being `tz` computing each period past its precompiled years afresh. The options were (1) to accept this for 2.0 and move to the release work, (2) to carry on to ten times by restructuring the rule walk so that a period's span is built once and passed on, and (3) to accept it and add a fast path for rules that keep only the start's time of day, exact with no zone.

* **Decision (2026-10-14).** Option 2.

* **State.** Built. The rule walk carries each period's extent and each occurrence's (`Tempo.Spans`), a period's extent is given to the selection, the start of the next period is kept from the one before, a period of one day is tested for its date and its named times built directly, and a yearly rule with a numbered weekday in named months keeps one period a year (where it had twelve, and was written back as a monthly rule). Rule expansion stands at 3 to 11 times 1.6.4 on the benchmark's cases; `TODO.md` holds the numbers and, under "Performance", where 2.0 could be faster still.

## 38. A member both operands of a union hold

* **Question.** Is a member that both operands of `Tempo.union/3` hold one member of the union, or two?

* **Context.** `Tempo.union(~o"2026-06", ~o"2026-06")` was `{2026Y6M/2026Y6M,2026Y6M/2026Y6M}`, and the union of June and July with June held June twice. The redesign plan had listed "`union(a, a)` doubles every member" among 1.6's flaws; 2.0's set-algebra models defined union as both operands' members, repeats included, and `Tempo.equal?/2` (which compares the time covered) already held `union(a, a)` equal to `a`. The options were (1) the same member, in span, written form and metadata, being one member, members that differ in any of those staying two, (2) keeping both operands' members with repeats, and (3) merging members that cover the same time, whatever their form or metadata, which drops one member's metadata.

* **Decision (2026-10-14).** Option 1.

* **State.** Built: `Tempo.union/3` takes a member once where both operands hold it (or one holds it twice), with an endless operand too (`Tempo.Algebra.merged/2`). The models of `test/tempo/set_operations_test.exs` and `set_operations_measure_test.exs` say so, and its tests hold June beside 1 to 30 June, and two bookings of one hour with different metadata, as two members.

## 39. An argument that is no expression

* **Question.** What does a public function answer when an argument that should be an expression is not one: `nil`, a string, a `Date`, a number?

* **Context.** Found porting the `tempo_holidays` cases, whose tests passed `nil`, `""`, `:""` and `42` to `Tempo.on/2`, `Tempo.at/2` and `Tempo.duration/1`. A survey of every public function of one or two arguments found about sixty that raised `FunctionClauseError`, about thirty that returned a named error (the set operations, `relation/2`, `to_string/2`: `Tempo.ConversionError` with reason `:not_an_expression`), eleven accessors (`year/1`, `day_of_week/1`) that returned `nil`, and the relation predicates, which raised a `Tempo.ConversionError`. The rule the redesign holds every function to on every shape of expression is that it answers or returns a named error. The options were (1) every public function returns `{:error, %Tempo.ConversionError{reason: :not_an_expression}}`, as the set operations did; (2) raise `FunctionClauseError`, as Elixir does by convention, and leave the type to Dialyzer, changing the functions that returned an error; (3) leave it mixed.

* **Decision (2026-10-14).** Option 1.

* **State.** Built. A function that returns its errors returns `:not_an_expression`; a function that answers a bare value (a predicate, an accessor, `metadata/1`, `compare/3`) raises it, as it raises its other errors, since an `{:error, _}` tuple from a predicate would read as true in `Enum.filter/2`. Text given to a reader that is not a string is an `ArgumentError`, a zone that is not a string a `Tempo.ZoneError`, and an Elixir value of the wrong kind to `from_date/1` and its siblings is `:not_an_elixir_value`. The `Tempo` moduledoc states the rule. Extended at the 2.0 release review (2026-10-15) to every documented function of every public module: `Tempo.Interval.from/1` and its siblings given a value that is not an interval return `:not_an_interval`; `Tempo.Duration`'s functions given no duration `:not_a_duration`; `Tempo.map/2` and `try_map/2` an `ArgumentError` for what is not enumerable or not a function of one argument; and a unit that is not one, given to `trunc/2`, `round/2` or `at_resolution/2`, an `ArgumentError`. `test/tempo/not_an_expression_test.exs` calls every documented function of the library with `42` for each argument, and again with a right first argument and `42` for the rest, and holds each to a named error.

## 40. A set of rules in two calendars

* **Question.** How does one set hold recurrences of different calendars: Saudi Arabia's holidays, Islamic rules beside Gregorian ones, or Korea's, Korean rules beside Gregorian ones?

* **Context.** Found porting `tempo_holidays`. An expression is in one calendar (decided 2026-10-12), and `Tempo.IntervalSet.new/2` and `Tempo.RecurrenceSet.new/2` bring every member to the first member's calendar with `Tempo.to_calendar/2`. That converts a value, an interval or a bounded recurrence through its spans, and refuses a recurrence with no end as `:unbounded`, so `Tempo.Holidays.holidays(:SA)` was an error. The options were (1) to convert a rule as a rule: `to_calendar/2` of a recurrence with no end keeps selecting in its own calendar and gives its occurrences in the target, and a set brings such a member to its calendar so, every span the set gives being of one calendar, and such a set having no ISO 8601 text, since a member's own calendar cannot be written inside it; (2) to let a set of recurrences hold several calendars, its occurrences read in its first member's, an exception to one calendar to an expression with the same mechanics; (3) to keep refusing, and have `tempo_holidays` return a set for each calendar, combined by the caller within a window.

* **Decision (2026-10-14).** Option 1.

* **State.** Built. `Tempo.to_calendar/2` of an expression with no end is `{:when, rule, read_in: calendar}`: `Tempo.Spans` selects the rule in its own calendar and reads each span in the other, with the wrapper's metadata beneath the span's; `Tempo.Writer` refuses it (`:read_in_another_calendar`); `Tempo.Select` takes it as a selector, as it takes a recurrence. A rule whose domain has a last year (`R/{2015Y}/P1Y/F…`) is not one with no end, and is converted through its spans as a bounded recurrence is. `test/tempo/read_in_calendar_test.exs` holds Eid al-Fitr beside Saudi National Day to the Umm al-Qura dates, and every public function to answering such a rule or refusing it by name.

## 41. Civil holidays beside holidays projected onto their evenings

* **Question.** `Tempo.Holidays.day_start/2` (in `tempo_holidays`) projects the occurrences of a holiday whose day begins at sunset onto the evening before, a zoned interval, and leaves every other occurrence the civil day it is. A set is of one frame in 2.0, so the two are refused together. Where do the civil days go?

* **Context.** Found running `tempo_holidays` on 2.0: Saudi Arabia's holidays projected onto their evenings in Riyadh beside Founding Day. The reference place of a bare `:evening` or `:sunset` is the holiday calendar's (Mecca and Riyadh for an Islamic date, Jerusalem for a Hebrew one), and a civil day has none of its own. The options were (1) to place the civil days in the zone the day start is read in: the zone named, a location's zone through `tz_world`, or for a bare boundary the reference zone of the set's sunset holidays, UTC where none is found, a lazy set with a bare boundary needing a location; (2) to return the occurrences as a list, not a set; (3) to project to wall-clock times with no zone, so every member is floating, losing the instant.

* **Decision (2026-10-14).** Option 1.

* **State.** Built in `tempo_holidays`: `Tempo.Holidays.DayStart.civil_zone/2` and `Tempo.Holidays.day_start/2`, a lazy set given a bare boundary returning `{:error, {:location_required, day_start}}`; Saudi Arabia's Founding Day is a day in Riyadh beside Eid al-Fitr's evening.

## 42. Results of set operations across members that meet

* **Question.** Where two members of an operand meet, or overlap, is a result of an intersection, a difference or a symmetric difference one run across them, or a piece of each?

* **Context.** Found running `tempo_holidays` on 2.0: England's and Australia's holidays in 2027 share Christmas, observed Monday 27 December, and Boxing Day, observed Tuesday 28 December; their intersection was one two-day span named Christmas Day. The sweep gave maximal runs, each carrying the metadata of the member it began with, and the set-operation model compared answers as the time covered. Decision 38 kept members that differ in form or metadata two in a union. The options were (1) a result ends where the member it comes from ends and another goes on, so each keeps its own metadata, the time covered unchanged and `Tempo.IntervalSet.coalesce/1` joining; (2) to keep maximal runs; (3) to split only when `:metadata` is given.

* **Decision (2026-10-14).** Option 1.

* **State.** Built. `Tempo.Algebra`'s sweep credits a result, on each side, to the member covering its start that opened last, and ends it where that member ends while the result goes on; the time-covered sweep (`covered/3`, for free time) still joins. `Tempo.Matrix.Sets.by_member/3` works the same out on whole numbers apart from the code, and `test/tempo/set_operations_test.exs` holds intersection, difference and symmetric difference to it over every pair of sets of up to two members between four points and generated sets of four between nine. The iCal and cookbook guides join with `coalesce/1` where they ask for the time covered.

## 43. What `tempo_sql`'s Ecto types take and give on 2.0

* **Question.** `tempo_sql` 0.2.0 has a type for each 1.x struct: `Tempo.Ecto.Interval` (a `%Tempo.Interval{}` in a `tstzrange`), `Tempo.Ecto.IntervalSet` (a `%Tempo.IntervalSet{}` in a `tstzmultirange`), `Tempo.Ecto.Tempo` (a bare `%Tempo{}`, stored as its span) and the composite `Tempo.Ecto.TempoRange` and `TempoMultirange`. Every value is a `%Tempo{}` in 2.0. What does each type take and give?

* **Context.** Found porting `tempo_sql` to 2.0. The types can no longer tell a value from an interval or a set by its struct, and a companion is not to match Tempo's forms. The options were (1) types named for what the column holds: `Interval` takes any expression that is one span and loads an interval, `IntervalSet` any expression with a last span and loads a set, `Tempo` is `Interval` under its old name, the composites take any expression with ISO 8601 text, all through `Tempo.to_interval/2`; (2) 1.x's strictness, each type taking its one shape; (3) two plain types and the composites, `Tempo.Ecto.Tempo` dropped.

* **Decision (2026-10-14).** Option 1.

* **State.** Built in `tempo_sql`. `Tempo.Ecto.Interval` casts and dumps any expression of one span through `Tempo.to_interval/2` and `Tempo.Interval.instants/1`, and `Tempo.Ecto.IntervalSet` any expression with a last span. The composites keep any expression with ISO 8601 text and a place on the time line, their range the stretch it covers: its first start to its last end, unbounded above for a recurrence with no end; `../..`, a value with no year and a recurrence counted back with no start are refused. The port found four defects in Tempo, fixed: `IntervalSet.first/1` of a recurrence with no end raised, `IntervalSet.new/2` raised on a member that is no expression, `Interval.new/1` took an interval as an end, and `Interval.instants/1` of `../..` asked for a year.

## 44. Composite rows written by `tempo_sql` 0.2.0

* **Question.** The composite types' `meta` column holds each end of an interval as ISO 8601 text. A row written by 0.2.0 holding `from: "2026-06-15", to: "2026-06-21"` meant 15 June up to the 21st, the end exclusive as 1.x read it; 2.0 reads an end written to a day through it, a day longer. How are such rows read?

* **Context.** Found porting `tempo_sql` to 2.0. The plain `tstzrange` columns hold UTC instants and mean the same under 2.0. The options were (1) a meta version 3 holding the whole expression's 2.0 text, with versions 1 and 2 read as 1.x wrote them, an end written to a calendar unit moved back one unit to the end 2.0 reads and 1.x's forms translated, so no stored row is misread and none needs migrating; (2) version 3 for new rows, and versions 1 and 2 refused with an error naming a one-off migration task the library provides; (3) the version 2 format kept, its ends converted to and from 1.x's reading on every write and read.

* **Decision (2026-10-14).** Option 1.

* **State.** Built in `tempo_sql`. Meta version 3 holds the expression's text, its metadata and each member's for a set. A version 1 or 2 row is read with its end written to a calendar unit moved back a unit, a recurrence rebuilt with `Tempo.every/2` (`:to` for one counted back), and a set of version 2 intervals read member by member; a document with neither an expression nor both ends is refused.


## 45. How a built expression composes

* **Question.** Each builder (`Tempo.new/1`, `Tempo.every/2`, `Tempo.selection/1`, `Tempo.one_of/1`, the `new` functions of `Tempo.Interval`, `Tempo.Duration` and `Tempo.IntervalSet`) makes a whole expression in one call from keyword parts. Nothing refines an expression a step at a time: every week, then on Mondays, at nine, from June, ten times, in Paris. How does a pipeline of steps compose?

* **Context.** Asked for by the user as the one key feature Tempo lacks (2026-10-14), before a sweep that removes every expression built by string manipulation. The options were (1) refinement verbs on the one struct, each taking an expression or a result (`{:ok, _}`, `{:error, _}`) and returning a result, an error passing through to the end, every step's result an expression built as its text reads; (2) the same verbs returning the bare expression and raising on a part that cannot be built; (3) verbs that gather a plan, made into an expression by a final `build/1`, the steps not themselves expressions.

* **Decision (2026-10-14).** Option 1.

* **State.** Built. `Tempo.Builder` (`lib/tempo/builder.ex`) holds the steps: `every/1`, `on/3` (with `:nth` and `:within`), `at/2`, `lasting/2`, `starting/2`, `until/2`, `times/2`, `ending/2`, `in_zone/2`, `in_calendar/2`, `weeks_beginning/2`, `in_years/3`, `except/2`, `with_metadata/2` and `all_of/1`. A recurrence is rebuilt through `Tempo.every/2` from its own options with the one changed (`Tempo.Build.every_options/1`), a start, an end, a count and years each given once; a selection is merged into a recurrence's rule or a value's, and a time given to a positioned selection closes it first. `test/tempo/builder_test.exs` holds each pipeline to the text it reads as, seventeen of RFC 5545's examples among them, and `test/tempo/holiday_builder_test.exs` builds a rule of each of the 290 shapes `tempo_holidays` makes for its 208 territories. Building it found five defects, fixed: the occurrences of a recurrence with no rule did not carry its metadata; `Tempo.in_zone/2` took no fixed offset; a set whose member is a recurrence with an open start did not read (every holiday set of its territories, 375 of 3,695 rules, which now all read back as they were written); and `Tempo.every/2` and the RRULE reader left an until out of its start's zone and calendar.

## 46. Where the builder's verbs live

* **Question.** The verbs read as English words (`every`, `on`, `at`, `starting`, `until`, `times`), and `Tempo.at/2` and `Tempo.on/2` already place one value on another. Where are they?

* **Context.** With decision 45. The options were (1) a module the caller imports, `Tempo.Builder`, so the verbs are short English words beside `Tempo`'s functions without colliding with them; (2) in `Tempo`, under names that do not collide.

* **Decision (2026-10-14).** Option 1.

* **State.** Built: `Tempo.Builder`, meant to be imported.

## 47. What the builder's verbs refine

* **Question.** Do the verbs refine recurrences and selections only, or any expression?

* **Context.** With decision 45. A value holds a selection as a recurrence does (`2026Y6ML1KT9HN`, the Mondays of June 2026 at nine), so one verb can refine both. The options were (1) the verbs refine any expression where they have a meaning: `~o"2026-06" |> on(:monday) |> at(hour: 9)` as `every(:week) |> on(:monday) |> at(hour: 9)`, values, spans, sets and recurrences alike; (2) recurrences and selections only, values and spans kept to `Tempo.new/1` and `Tempo.Interval.new/1`.

* **Decision (2026-10-14).** Option 1.

* **State.** Built: `on/3` and `at/2` refine a value, a recurrence and the members of a set; an interval is refused, with `Tempo.select/3` named.

## 48. Test code that generates the text of an expression

* **Question.** With no expression to be built by string manipulation or interpolation (asked by the user, 2026-10-14), what of the test code that writes text on purpose: the matrix's corpus (`test/support/matrix/selections.ex`, `shapes.ex`, `calendar_census.ex`), which writes each entry as ISO 8601 text from data so a reference can work out its answers without calling Tempo, and whose values the operations' tests read from that text; the grammar's generator and mutator, which hold the reader to the grammar; `rrule_measure_test.exs`, which writes 162 RRULEs from parts; and the iCalendar and JSCalendar tests, which assemble their documents from fragments?

* **Context.** The sweep of the four projects found no expression built from text in any library, guide, livebook or README; it rewrote the reader's two re-reads of text it had assembled and six test sites that built values from text. The options were (1) generated text only where reading text is what is tested: the grammar's generator and mutator stay; the matrix and census build each value from parts and hold the reader by reading the writer's text back; the RRULE measure builds its rules with `Tempo.RRule.from_rule/2`; the iCalendar and JSCalendar documents are written whole; (2) everything from parts, the grammar's generator included, the reader held to literal texts and round trips alone; (3) as 1, with the calendar documents left as they are, a document of another format being that format's input.

* **Decision (2026-10-14).** Option 1.

* **State.** Built. The matrix's generated values are built from parts: `Tempo.Matrix.Shapes` holds each shape as what a unit holds and builds with `Tempo.new/1`, `Tempo.Interval.new/1` and `Tempo.every/2`; `Tempo.Matrix.Selections.value/1` builds each selection with `Tempo.selection/1` and `Tempo.on/2` (all 294 equal to what their old text read to); the census gives its forms, values with no year and shapes as parts its test builds; `test/tempo/matrix_written_test.exs` holds the reader to the writer's text of every value built. The RRULE measure takes its generated rules as the map `Tempo.RRule.from_rule/2` takes, reading text only for the standard's examples, an `UNTIL` at UTC read on the start's clock; the JSCalendar tests make each document as data and encode it, and the iCalendar tests write theirs whole. Building the matrix from parts needed two builders, added: `Tempo.new/1` takes a group (`group: {2, [month: 3]}`) and `:qualifications`; and found one defect, fixed: a recurrence whose start's year is a set (`R3/{2026,2028}Y6M15D/P1D`) was written but not read.

## 49. The builder's steps for qualifications

* **Question.** `Tempo.new/1` takes `:qualifications`, and `Tempo.Builder` had no step for them. How does a pipeline mark a value uncertain or approximate?

* **Context.** Asked with decisions 50 and 51, finishing the builder. The reader marks every unit of a value for a mark after it (`2026-06-15?`) and one unit for a mark on it (`2026Y6?M`); an interval's marks are on its ends; `?` and `~` together are `%`. The options were (1) `uncertain/2` and `approximate/2`, marking the whole value or the units named, the two together `%`, a set's members each, and an interval refused with the instruction to mark its ends before joining them; (2) one step, `qualified(step, mark, units)`; (3) as 1, with an interval's ends marked in place by an option.

* **Decision (2026-10-15).** Option 1.

* **State.** Built: `Tempo.Builder.uncertain/2` and `approximate/2` (`Tempo.Build.qualifying/3`), held to the reader's forms in `test/tempo/builder_test.exs`.

## 50. The builder's step for a group

* **Question.** How does a pipeline say "the second three months of 2026" (`2026Y2G3MU`)?

* **Context.** With decision 49. The options were (1) `grouped(step, nth, length)`, `nth` a number, a list or a range; (2) the same as `group/3`; (3) no step, groups kept to `Tempo.new/1`.

* **Decision (2026-10-15).** Option 1.

* **State.** Built: `Tempo.Builder.grouped/3` (`Tempo.Build.grouping/3`), its span held to `Date`.

## 51. The builder's steps for unspecified units, masks, margins and significant digits

* **Question.** Which of the rarer unit shapes have steps?

* **Context.** With decision 49. The options were (1) `some(step, unit)` for an unspecified unit (`2026Y6MX*D`), with masks, margins and significant digits left to `Tempo.new/1`'s held forms; (2) as 1, named `unspecified/2`; (3) steps for all four.

* **Decision (2026-10-15).** Option 1.

* **State.** Built: `Tempo.Builder.some/2` (`Tempo.Build.unspecifying/2`).

## 52. The errors of `Tempo.Event.date/3`

* **Question.** `Tempo.Event.date/3` returned bare reasons (`{:error, {:unknown_event, name}}`, `{:invalid_zone, zone}`, a resolver's own reason) where every other public function returns an exception. Which should it return?

* **Context.** Found in the 2.0 release review. The reasons come from the computation and from `Tempo.Event.Resolver` implementations, which return `{:error, reason}`. The options were (1) to name the error in `date/3` and leave the behaviour as it is; (2) to change the behaviour so a resolver returns an exception; (3) to leave it.

* **Decision (2026-10-15).** Option 1.

* **State.** Built. `date/3` returns a `Tempo.InvalidDateError` with `unit: :event` and the reason, as the reader already reported an unknown event, a `Tempo.ZoneError` with reason `:unknown` for a zone after an `@` that is none, and an exception a resolver returns as it is.

## 53. A workday predicate that cannot answer

* **Question.** `Tempo.workday?/2` and `weekend?/2` returned `{:error, exception}` for a value that names several days or a territory that is none. Decision 39 has predicates raise. Which do they do?

* **Context.** Found in the 2.0 release review. The options were (1) raise, as the other predicates do; (2) keep the error, as an exception to the rule.

* **Decision (2026-10-15).** Option 1.

* **State.** Built: both raise the error, and a non-expression raises `:not_an_expression`. `Tempo.Workdays`'s own functions, which are no API, keep returning it for the workday functions that use them.

## 54. Truncating to a season or a traditional month

* **Question.** `Tempo.trunc(~o"2026-06-15", :season)` answered the month, and a Hebrew date truncated to `:traditional_month` its ordinal month. What should they answer?

* **Context.** Found in the 2.0 release review. The options were (1) a named error unless the value is written in the unit; (2) compute the season or the traditional month. A season of 21 to 24 has months in the territory in force (decisions 19, 20 and 22), so option 2 is open for a season without new work in Calendrical.

* **Decision (2026-10-15).** Option 1.

* **State.** Built: `trunc/2`, `round/2` and `at_resolution/2` return `Tempo.ConversionError` with reason `{:not_written_in, unit}`, and extending a value to either unit is the same error, since a year begins in neither. Found with it and fixed: `at_resolution/2` appended a unit on another axis to the value (`2026Y6M1W`, `2026Y34M1D`, and `2026Y1K`, every Monday of 2026), and now names the period of that unit the value starts in, as `trunc/2` does; a weekday or a day of the year extended to the clock skipped the hour and the minute; a year extended to a quarter or a century to a decade raised `KeyError`.

## 55. A clock for tests

* **Question.** 1.6 documented `Tempo.Clock.Test` for pinning the current time in a test. 2.0 had dropped it, leaving a test to write a clock module and `Process.put({Tempo.Clock, :clock}, MyClock)`. Should 2.0 have one?

* **Context.** Found in the 2.0 release review: the removal had no changelog entry, and the migration guide counted the module as engine. The options were (1) restore `Tempo.Clock.Test` with its 1.6 API, so a 1.6 suite migrates unchanged; (2) add `Tempo.Clock.put/1`; (3) leave it and document the `Process.put` route.

* **Decision (2026-10-15).** Option 1.

* **State.** Built: `put/1`, `advance/1`, `reset/0` and `utc_now/0` as in 1.6. `put/1` also makes it the calling process's clock, so the 1.6 `config :ex_tempo, clock: Tempo.Clock.Test` is optional; a time asked or moved before one is pinned is a `Tempo.ClockError` with reason `:not_pinned`, where 1.6 raised a `RuntimeError`.

## 56. Rule expansion

* **Question.** Rule expansion is 2.7 to 9.7 times 1.6.4's time after the 2026-10-15 work on the set operations. How is it made faster without making the engine harder to read?

* **Context.** `Tempo.Expand` and `Tempo.Select` pass `%Tempo{}` values from step to step, and each step places the value on the line again: an occurrence of a weekly rule places about 25 values, which ask the zone about 100 times. The options were (1) carry the span each candidate was found at along with it, inside `Expand` and `Select`, the algorithms as they are; (2) a second path for rules that are pure Gregorian day arithmetic, compiled to tests of a day number, beside the general engine; (3) stop for 2.0.

* **Decision (2026-10-15).** Option 1.

* **State.** Built, each change commented where it is made. `Tempo.Expand.placed/2` gives each value with the extent finding it gave (a reading of a clock that keeps one offset), and an hour's minutes are found under the hour's extent rather than the hour placed again; `Tempo.Select` takes that extent to judge a candidate, keeps the extent a next container was found with, and looks for no container past the period's end; the walk places its first start once, and a span picked whole keeps the extent the walk gave it. Weekly MWF went from 22.2 to 16.8 ms, last weekday from 37.8 to 30.3, hourly from 9.0 to 7.3, yearly from 1.94 to 1.68: 4 to 8 times 1.6.4. What is left is `Tempo.Select.in_period/3` answering values without their extents, so the walk places what it picks again; carrying them out would thread `{value, extent}` through every picking, rolling and positioning step of `Select`.

## 57. Extents threaded through all of `Tempo.Select`

* **Question.** Decision 56 left `Tempo.Select.in_period/3` answering values without their extents, so the walk placed what it picked again. Threading `{value, extent}` through every picking, rolling and positioning step of `Select` was built and measured. Is it kept?

* **Context.** It made hourly and yearly rules 10 to 13% faster, last weekday and weekdays 2 to 4%, daily and weekly not measurably. The readability assessment found the algorithm as easy to follow as before, but `Select` harder to change safely: its picking pipeline carried pairs and a few steps plain values, two helpers took either, and the rule that a carried extent is what `Tempo.Spans.extent/1` gives was kept by hand in six places, where a forgotten one gives a wrong position near a change of the clock. The options were (1) revert it and keep decision 56's first round; (2) keep it with one constructor for a pair and a test holding every carried extent to `Spans.extent/1`; (3) keep it as it is.

* **Decision (2026-10-15).** Option 1.

* **State.** Reverted before it was committed. `Select` answers values; decision 56's carrying stays inside `Expand.placed/2`, `Select`'s judging of a candidate and its containers, and the walk. Further work on rule expansion starts from the zone: about 100 questions of it in each weekly occurrence, for skipped days, readings shown twice and steady offsets.

## 58. `Tempo.Spans` split along its sections

* **Question.** `Tempo.Spans`, budgeted at 500 lines as the meaning of any expression, had grown to 2,452: repeat rules, recurrences, exclusions, children and readings beside the meaning. Is it split?

* **Context.** Found in the review of the redesign against the 2.0 it replaced (2026-10-15). Each section was a module's job; every change of the performance work landed there.

* **Decision (2026-10-15).** Yes, one module for each job, with no change of behaviour.

* **State.** Built: `Tempo.Spans` keeps the meaning (frames, extents, `spans/2`, written spans, plural ends and sets, placing in a window, windows, members), 1,225 lines; `Tempo.Recurrence` has the occurrences of the `:every` form and the rule walk, 851; `Tempo.Exclusions` what a set or a rule leaves out, 148; `Tempo.Children` law 6 and the readings, 363. Each function another module calls is public with a `@doc` and a `@spec`; each module keeps its own `conversion/2`.

## 59. One home for a reading the clock shows twice

* **Question.** How a reading a zone's clock shows twice is found and written was implemented in `Tempo.Zone`, `Tempo.Expand`, `Tempo.Select` and `Tempo.Spans`. Is it brought to one place?

* **Context.** Found in the same review: the proposal's one classifier of a change of the clock, where 2.0 had three.

* **Decision (2026-10-15).** Yes, in `Tempo.Zone`, which the others call.

* **State.** Built: `Tempo.Zone.at_showing/3` gives a value, a container or a frame the shift of the second showing where the reading at a UTC tick is one, and `second_showing_of/2` the shift of a wall reading's second showing. `Expand`, `Select` and `Spans` call them, and their eight helpers for it are gone.

## 60. The module budgets restated

* **Question.** The budgets of the proposal's module map (section 5.3) are exceeded: the core is about 2.6 times its budget, `Spans` 4.9. Is the code held to them, or are they restated?

* **Context.** Found in the same review. Some of the excess is documentation and scope the budgets did not foresee (the builder, conditional holidays, named errors throughout).

* **Decision (2026-10-15).** Restated after 58 and 59, against the code as it then stands, each module's measured size with the reason it exceeds its first budget.

* **State.** Done: section 5.5 of `plans/architecture-redesign.md`, each budget the module's size rounded up to the next fifty lines, which a review holds the code to.

## 61. A zone asked once for each stretch of one offset

* **Question.** `Tempo.Zone` answers an offset at a tick from what it keeps in the process, sampled six days apart, and a weekly rule's occurrence asks it about 100 times. Is the zone asked for a stretch of one offset instead?

* **Context.** Found profiling rule expansion by layer (2026-10-15): the zone was 11 to 22% of a rule's time. A zone's offset changes a few times a year; `Calendar.TimeZoneDatabase` answers at an instant and gives no bounds, so the stretch's ends are found as `Zone` already finds a change, by halving.

* **Decision (2026-10-15).** Yes.

* **State.** Built inside `Tempo.Zone`, its callers unchanged. Sampled stretches of one offset next to each other are kept as one, as a walk comes to them, and the two last grown are kept (the offsets before and after a change, which a walk near one asks on both sides of); a question of a tick, of the days about a wall reading or of a span within one is answered by comparing integers. The stretch's ends are where the samples are, not the change itself, so nothing is halved to find them. A question of the zone went from 53 to 45 ns, of the days about a wall reading from 98 to 45, of a span's one offset from 109 to 41. Weekly MWF went from 17.5 to 13.6 ms, last weekday from 29.8 to 26.9, weekdays from 3.84 to 3.64; hourly and daily are unchanged, and yearly went from 1.52 to 1.69 ms, a walk that jumps a year at a time missing the stretch it keeps at each step, and walking the hours of a day the clock springs forward from 2.1 to 3.1 µs, every question near the change missing too. `Zone` is 613 lines, its budget raised to 650 (section 5.5).

## 62. An engine value that carries its position

* **Question.** A value is held as its units as written, and each question of it (its resolution, whether it is plain or has a year, which units are of the date and which of the clock, its extent) walks them again: 35 to 50% of a rule's time. Is a value inside the engine held with its frame, extent and resolution reckoned once, written as units only when it is handed back?

* **Context.** The same profile. Decision 56 carried an extent along one path; decision 57 weighed the cost of a second representation in `Tempo.Select`. The options were (1) a short design and a prototype on one path, measured, before deciding; (2) after 2.0.

* **Decision (2026-10-15).** Option 1.

* **State.** Designed and prototyped: `plans/carried-position.md`. A daily occurrence is about a quarter placing values and a fifth building them, so a second representation through the engine has a ceiling of about a quarter, at the cost decision 57 declined. The prototype builds plain recurrences with the rule walk's builder (`occurrence_at/4`), the first start placed once and each next start kept: 36 to 50% faster, one builder where two were in use. The design recommends keeping it, and a rule for review in place of a second representation: a step that finds a position hands it to the next step that needs it, within its module.

## 63. What is kept of decision 62

* **Question.** The design and prototype of decision 62 (`plans/carried-position.md`) measured a second representation of a value through the engine at a ceiling of about a quarter of an occurrence, and found plain recurrences built by a builder that placed their unchanging first start twice an occurrence. What is kept?

* **Context.** The options were (1) keep the prototype, build no second representation, and hold the design's rule in review: a step that finds a position hands it to the next step that needs it, within its module; (2) keep the prototype and build the second representation; (3) revert the prototype.

* **Decision (2026-10-15).** Option 1.

* **State.** The prototype is kept: plain recurrences are built with the rule walk's builder, 36 to 50% faster. The rule is stated in `plans/carried-position.md` for reviews to hold.

## 64. Comparing where two expressions begin

* **Question.** 1.6's `Tempo.Compare.compare_endpoints/2` ordered two values by where each begins, and a consumer (`agenda`) orders session starts, a cutoff against a day, and a hold's expiry with it. `Tempo.compare/3` breaks a tie of starts by the ends, so a reading at nine and the day it begins are not the same. How does 2.0 compare where two expressions begin?

* **Context.** Found porting `agenda` to 2.0 (2026-10-15). The options were (1) a `:by` option of `compare/3`, `by: :start`; (2) a function of its own, `compare_starts/2`; (3) none, a consumer comparing the instants of `Tempo.Interval.instants/1`.

* **Decision (2026-10-15).** Option 1.

* **State.** Built: `Tempo.compare(a, b, by: :start)`, the default `:start_and_end`; a `:by` it does not take is an `ArgumentError`. `test/tempo/compare_test.exs`. 1.6's `to_utc_seconds/1`, used to group by where values begin, is the same sorter (migration guide).

## 65. Where at least n members of a set overlap

* **Question.** 1.6's `Tempo.IntervalSet.overlapping(set, at_least: n)` gave the time n members cover at once, which `agenda` uses for a resource's concurrency. Is it in 2.0?

* **Context.** Found porting `agenda`. The options were (1) in Tempo, on the sweep; (2) in `agenda`.

* **Decision (2026-10-15).** Option 1.

* **State.** It was already there: `Tempo.IntervalSet.covered(set, at_least: n)`, with members that only meet not overlapping, as 1.6's did; the migration guide lists it. The survey that found the gap matched names, not meanings.

## 66. 1.6's quarter and half shorthand

* **Question.** 1.6 read `2026Y2Q` as the second quarter and `2026Y1H` as the first half, its own shorthand for ISO 8601-2's `34M` and `40M`. 2.0 read neither, and the migration guide did not say so. Are they read?

* **Context.** Found porting `agenda`, whose tests and 1.6's own holidays guide wrote `~o"2026Y3Q"`. The options were (1) not read, the migration guide and `agenda` writing the standard's form; (2) read as 1.6 did, as Tempo's own extension, written back as the standard's.

* **Decision (2026-10-15).** Option 2, in lower case as Tempo's designators are, since neither is a standard's: `q` and `h`.

* **State.** Built: `2026Y1q` to `2026Y4q` read as the quarters (`33M` to `36M`) and `2026Y1h`, `2026Y2h` as the halves (`40M`, `41M`, held as groups of six months), each written back as the standard's; a quarter or a half the year has not is a `Tempo.ParseError`. The conformance guide lists them with Tempo's extensions, the grammar guide has their productions, and the migration guide says that 1.6's `2Q` is now `2q`.

## 67. A set operation with several operands

* **Question.** 1.6's `union/3`, `intersection/3` and `difference/3` took a list as the second operand, combining the first with each in turn, an empty list imposing nothing. 2.0 took two expressions and refused a list, and the migration guide did not say so. Does 2.0 take a list?

* **Context.** Found porting `agenda`, whose planner intersects the free time of everyone a session needs in one call. The options were (1) a list as the second operand, as 1.6; (2) a one-argument form over a list; (3) none, a consumer folding with `Enum.reduce/3`.

* **Decision (2026-10-15).** Option 1.

* **State.** Built: the list is taken one operand after another with the same options, the `:metadata` function applying at each step; an empty list leaves the first operand as it is; an operand that is no expression stops the operation with its error. `test/tempo/set_operation_operands_test.exs`. The migration guide maps 1.6's `metadata: :left` and `{:merge, fun}` to `:first` and the function itself.

## 68. A floating window beside zoned availability, in agenda

* **Question.** Agenda's `busy:` claims, `Agenda.only_during/2` and a session's `window:` are combined with a resource's free time by Tempo's set operations. Availability imported from a VAVAILABILITY in UTC (`Z`) is zoned, and a floating window or claim beside it is a `Tempo.FrameError` (`:floating_and_zoned`), where `Agenda.free(resource, within: window)` takes a floating window because Tempo's `:within` reads it on the expression's clock. Should agenda read its window-like arguments as `:within` does?

* **Context.** Found porting `agenda` onto 2.0: three VAvailability tests wrote floating windows against UTC hours. The options were (1) law 4: a caller states the frame, and the tests write `Z`; (2) a session's window and `only_during/2` read on the resource's clock as `:within` is, `busy:` held strict, which needs a public Tempo function to place a floating window on another expression's frame.

* **Decision (2026-10-15).** Option 1.

* **State.** Built in agenda: the three tests write their windows and claims in UTC beside hours imported in UTC, and `Agenda.from_ical/1`'s doc says a claim, a refinement or a session's window combined with imported hours is on their line, and a `within:` window alone may be floating.

## 69. A sentence about a span in a calendar ISO 8601 cannot name, in agenda

* **Question.** Agenda writes spans into sentences (`Agenda.Reconciliation.explain/1`, `Agenda.Arrangement.explain/1`, a ledger entry's default name) with `Tempo.to_iso8601!/1`. A span of a calendar with no IXDTF name, a fiscal calendar's, cannot be written (`Tempo.Iso8601EncodeError`), where 1.6 wrote it without its calendar. How is such a span written in a sentence?

* **Context.** Found porting `agenda`'s timesheets livebook: open hours selected from a fiscal quarter made `explain/1` raise. The options were (1) write such a span in the Gregorian calendar, so a sentence names its times in one calendar; (2) `explain/1` returns `{:error, exception}`. `Tempo.to_string/2` was no option: Localize writes a fiscal date of July to December with its fiscal year and its Gregorian month (recorded in Localize's TODO.md).

* **Decision (2026-10-15).** Option 1.

* **State.** Built in agenda: `Agenda.Written.span/1` (internal) writes a span as `Tempo.to_iso8601/1` does, and one of a calendar ISO 8601 cannot name in `Calendar.ISO`; `Agenda.Reconciliation.explain/1`, `Agenda.Arrangement.explain/1`, a hold's default name and a refusal's message use it. Tested by hours of a fiscal quarter explained as `2026Y8M10DT9H/T17H`.

## 70. Which functions have a `!` form

* **Question.** The CHANGELOG and the migration guide say every function that can fail has a `!` form. 51 public functions return `{:ok, value}` or `{:error, exception}` with none: `to_date/1`, `shift_zone/2`, `members/2`, `complement/2`, `Tempo.IntervalSet.coalesce/2` among them. Which have one?

* **Context.** Found porting `agenda`. The options were (1) a `!` form for every constructor, conversion, parser and set operation, and the claim reworded to say so; (2) a `!` form for all 51; (3) the claim reworded only.

* **Decision (2026-10-15).** Option 1.

* **State.** Built: 31 `!` forms. In `Tempo`, from the table of raising forms, which takes a default for a last argument a function defaults (so `union!/3`, `intersection!/3` and `difference!/3` now take options): `to_date!`, `to_time!`, `to_naive_datetime!`, `to_datetime!`, `to_elixir!`, `to_week_start!`, `shift_zone!`, `in_zone!`, `walk!`, `members!`, `today!`, `now!`, `parse_duration!`, `symmetric_difference!`, `complement!`, `members_overlapping!`, `members_outside!` and `members_in_exactly_one!`. Beside their functions: `Tempo.Duration.to_unit!` and `to_microseconds!`, `Tempo.IntervalSet.slots!`, `coalesce!` and `covered!`, `Tempo.ICal.parse!`, `parse_file!`, `from_ical!` and `available!`, `Tempo.JSCalendar.parse!` and `from_jscalendar!`, `Tempo.RRule.from_rule!` and `Tempo.Workdays.new!`. Left without one, as queries and workday arithmetic: `days_in_month/1`, `Tempo.Event.date/3`, `Tempo.Interval.instants/1`, `Tempo.IntervalSet.relation_matrix/2`, `Tempo.LeapSeconds`, `Tempo.Territory.resolve/1`, the workday functions, and `try_map/2`, whose raising form is `map/2`. `test/tempo/not_an_expression_test.exs` found `Tempo.JSCalendar.parse/2` returning the `jscalendar` library's bare reason (`:invalid_json`), which its `!` form could not raise; it returns an `ArgumentError` naming it. The claim is reworded in the CHANGELOG, the migration guide, the README and `Tempo`'s moduledoc.

## 71. A decade or a century followed by other units

* **Question.** The reader read `202J2026Y`, `202J6Y`, `20C26Y` and `20C3J`, which ISO 8601-2 does not write (a decade and a century are written alone, §4.3.5, §4.3.6). A year after a decade was an absolute year, but one outside it (`202J2035Y`) failed only where it was used, and `Tempo.to_interval(~o"20C3J")` did not finish. What do these mean?

* **Context.** Found raising coverage on `Tempo.Expand`. The options were (1) a year or the units a year holds after a decade or a century, a year checked to be one it names, a decade after a century refused; (2) a year after one read as a place within it; (3) a decade and a century read alone only.

* **Decision (2026-10-15).** Option 1.

* **State.** Built: `Tempo.Validate` refuses a decade after a century (`:after_a_century`) and a year its decade or century does not name (`{:out_of_range, year, years}`), with `Expand.years_of/2` the years each names. A year under its decade is found by its number, not counted from the end, so `-12J-125Y` is the year -125. `test/tempo/decade_century_test.exs`; the grammar guide says so.

## 72. An interval with no year in a :within window

* **Question.** `:within` places a value with no year, and set operations placed an interval with no year in their window, but `Tempo.to_interval/2` and `Tempo.members/2` left one as written (`T22/T02` within `2026-06-01` stayed `T22/T02`). Should they place it?

* **Context.** Found raising coverage on `Tempo.Spans`. The options were (1) place it as a value is, from each start the window holds; (2) a named error; (3) document that it is not placed.

* **Decision (2026-10-15).** Option 1.

* **State.** Built: in a window on the line, each start the window holds (selected as a value with no year is) runs to the first reading of its end within one turn of the cycle the ends differ on, so `5K/2K` within two weeks is each Friday to the Tuesday after, and `12M/2M` within `2026` is December 2026 to February 2027. A window with no year places nothing. `test/tempo/placing_test.exs`, and an example on `Tempo.to_interval/2`.

## 73. A table of each zone's changes in place of samples six days apart

* **Question.** `Tempo.Zone` read the zone database at points six days apart, kept what it learned in the process dictionary, and reasoned that no zone's offset changes twice between two samples. The review of 2026-10-15 (`plans/reference-architecture-review.md`, section 3.1) found the state hidden and the reasoning broken by what `tz` answers for America/Scoresbysund on 2024-03-31 (an hour at -02:00 between two changes an hour apart, which is `tz`'s compilation and not IANA's data, but is what the database Tempo is given says). How should a zone's clock be read?

* **Context.** Elixir's `Calendar.TimeZoneDatabase` answers an offset at a point and gives no period's bounds, which is why the sampling existed. The options were (1) sample more finely, which no spacing makes exact; (2) a table of each zone's changes, built from the database's own list of periods where it has one and by sampling where it has none, kept for every process and searched by halving, as every other ecosystem's zone type is (Java's `ZoneRules`, Temporal's time zones, Rust's `chrono-tz`); (3) ask the database's wall-clock API for gaps and folds, whose limits are the changes, which still needs samples to find them.

* **Decision (2026-10-15).** Option 2. `Tempo.Zone.Table` holds a zone's changes as two tuples, the ticks ascending and the offset in force from each, in `:persistent_term` by database, data version and name. `Tempo.Zone.Transitions` is the one question Tempo asks beside the behaviour, a database's list of its changes and where its rule-made periods begin; it is known for `tz` (which generates the list but does not publish it: TODO.md, upstream) and configured for another. Where the list ends, or there is none, the table is grown by sampling six days apart with each change found to the second by halving, the assumption that a rule-made period changes once at most between two samples stated once there, and tested against every zone of the vendored database (`zone_table_test.exs`). Before any zone's standard time a sampled table begins in 1800. Every question of a named zone is a search in the table: the offset at a tick, the stretches of one offset about a wall reading (one, two for a fold, none for a gap, found by which stretch the reading's moment lies in), the first change in a span. `steady_offset/4` answers any span, not two days. A zoned value's `DateTime` is placed by Tempo's extent and shown on the zone's clock there, where it was placed again by the database's reading of the wall clock. The rule that no offset exists before year one is gone: the table answers the database's first period (local mean time) there, as `DateTime` does. `Tempo.Recurrence` carries the start of a rule's next period in the walk's own accumulator, where it kept it in the process; no `Process.get/2` or `Process.put/2` remains under `lib/tempo/core`.

* **State.** Built the same day. `Tempo.Zone` is 494 lines (260 of code) from 613 (349), with `Tempo.Zone.Table` 277 (175) and `Tempo.Zone.Transitions` 99 (42) beside it. Held by `zone_table_test.exs`: every change of every zone the database lists has the database's offset a tick before it and at it; a table grown past the list finds the changes where the database makes them (five zones, ten years); a database that lists nothing gives by sampling what the list gives; and America/Scoresbysund is read tick by tick and wall reading by wall reading as the database reads it, its day of two changes added to the clock-change measure. The benchmark (`bench/against_1_6_bench.exs`, 2026-10-15) is slower on rule expansion than with the samples kept in the process: weekly Monday, Wednesday, Friday 17.6 ms where it was 12.9, the last weekday of the month 32.3 where it was 26.2, hourly 8.3 where it was 5.5, weekdays 4.8 where it was 3.3; relating, comparing, the set operations and the walks are unchanged. Measured with Benchee: a question of the table costs about 250 ns (the configured database read as Erlang reads it, 120 ns; the data version, 15 ns; the persistent term, 70 ns; the search, 40 ns) where a hit in the process dictionary cost 55 ns, and a weekly rule asks the zone 45 times an occurrence (`Tempo.Zone.Table.of/3` is called 45 times for each: 19 for whether a clock keeps one offset through an extent, 23 for the offsets at a wall reading, the rest for the offset at a tick). The cost is the number of questions, which is the review's item on one positioned currency through the engine (`plans/reference-architecture-review.md`, sections 3.2 and 4.3 A) and not the table's; a table held in the frame an expression is read in would ask once for each frame reckoned, about 21 times an occurrence, and was left for that work. The exactness and the end of hidden state were taken at that price.

## 74. One positioned span type through the engine

* **Question.** A span the engine had built from positions it held was handed on as a `%Tempo{}` of two value ends and placed again by the next step, and four shapes carried a position beside a span in four modules (`plans/reference-architecture-review.md`, sections 3.2 and 4.3 A). Decision 63 declined a second representation of a *value* through the engine. Is the span given one?

* **Context.** Measured on 2026-10-15: a union of two sets of 100 placed each member span four times, a relation of two values placed each twice, and a weekly rule reckoned a value's frame 21 times an occurrence. The options were (1) one struct, `Tempo.Placed`, the written span with its two positions, made by `Tempo.Spans` for every span it denotes and read by every engine module that took a span; (2) the four shapes as they were; (3) decision 62's representation of a value, declined.

* **Decision (2026-10-15).** Option 1. It is not what decision 63 declined: a value keeps its units, and `Tempo.Expand` and `Tempo.Select` still hand a candidate's extent on as decision 56 built it; what changes is that a *span* is never placed twice.

* **State.** Built. `Tempo.Spans.placed/2` is the engine's reading of an expression, each span a `%Tempo.Placed{start, stop, span}` made where the span is made (a value's one span, a written span resolved, an occurrence of a recurrence, a member of a set merged in order, a span cut around an exclusion, a conditional member judged), an open end's position `nil`; `Tempo.Spans.spans/2` is `placed/2` with the places left off, for the public layer. `Tempo.Algebra` takes an operand's placed spans as the sweep's edges; `Tempo.Recurrence` carries occurrences and periods as placed spans and hands a placed period to `Tempo.Select.in_period/3`, whose `:extent` option is now its own; `Tempo.Children`'s readings, `Tempo.Conditions` and `Tempo.Exclusions` read positions from the placed span. The benchmark: relating two values 2.46 to 1.40 µs and comparing them 2.54 to 1.46, a union of two sets of 100 366 to 303 µs, an intersection 481 to 419, a difference 468 to 429; rule expansion unchanged (weekly MWF 17.6 to 18.3 ms, within its run-to-run spread), its placings being of values in `Tempo.Expand` (eight extents an occurrence) and its 45 questions of the zone an occurrence coming from there, which decision 63 leaves as they are. Memory per relation halved and per set operation fell by a sixth; per rule occurrence it rose by about a tenth, the placed struct beside each occurrence. Two defects the change found, fixed and held by `test/tempo/placed_test.exs`: a sequence that ends with a member (a recurrence with a count) lost that member where it was merged with another's spans, the merge reading a halting stream's last element as its end (`{R3/2026-06-01/P1M,2027}` had three spans, not four), in `Tempo.Spans.merged/1` and `Tempo.Algebra`'s cursor alike; and a recurrence whose start names several values (`R3/2026Y6M{1,15}D/P1M`) gave the first span's two values and no repeat of them, a match of one span against several falling through, where it is now each value's series merged in the order of time (under a rule the start is truncated to the cadence's unit, as before, and a start that still names several periods is refused by name). The totality fixture caught the second as the refactor changed what it answered.

## 75. Day labels by arithmetic within a period

* **Question.** `Tempo.Expand` asked the calendar for every day of a span to learn the day's label: the date of each day for its day of the month, the date and the year's span for its day of the year, the date and then the day of the week for its weekday; `Tempo.Walk` asked the date of every day it walked. Are the labels counted within the period instead?

* **Context.** `plans/reference-architecture-review.md`, section 4.3 D. The calendar modules were 8% of a weekly rule's profiled time and 16% of a monthly one's. A day of the year is by definition a count from the year's first day, and a weekday runs round the week (the calendar contract's law 4), so both are arithmetic from one question. A day of the month is a label, and a calendar that leaves days out as it changes (England, September 1752: the 1st, the 2nd, then the 14th) does not count them, nor does one whose month begins mid-way (England, March 1751: the 25th to the 31st). The options were (1) count where the labels count the days, asked of the calendar once a month by its first and last day's labels, and ask day by day where they do not; (2) leave the readings as they were; (3) assume labels count days, which the probe of section 8.2 of the plan shows false.

* **Decision (2026-10-15).** Option 1, with the week's length asked of the calendar and never assumed.

* **State.** Built: `Tempo.Calendar.month_of_day/2` answers the month a day falls in with its span, its first day's label and whether its labels count its days, and `year_of_day/2` the year's span; `Tempo.Expand` reads the three labels from them, and `Tempo.Walk` dates each day it walks from the month it keeps from the day before. The calendar modules are now 5% of the weekly rule's profiled time and 4% of the monthly one's; the benchmark's times are within their run-to-run spread (weekly MWF 17.6 ms, last weekday 33.0, the days of a year walked 113 µs), the readings replaced having been cheap in themselves. What the calendar is still asked an occurrence is the placing of values (`Tempo.Calendar.iso_days/4` eleven times, `valid_date?/4` eleven, the validation inside `Calendar.ISO.date_to_iso_days/3` of dates the calendar itself produced), which is decision 63's ground. `Tempo.Calendar` is 533 lines (311 of code), `Tempo.Expand` 1099 (742), `Tempo.Walk` 281 (183). The reform calendars' tests (`other_calendars_test.exs`) hold the fallback: September 1752 walks as the 1st, the 2nd and the 14th to the 30th.

## 76. A compiled day-number matcher for plain rules

* **Question.** Rule expansion was two to six times slower than the published 1.6.4, which had a weekday fast path beside its resolver, where 2.0 has one selection engine for every rule (decision 36's `Tempo.Select`), and the review of 2026-10-15 put the remedy at a rule compiled once into a test of a day number, the engine kept as the meaning (`plans/reference-architecture-review.md`, section 4.3 C). Is it built, and what does it cover?

* **Context.** Built after decisions 73 to 75, which changed what it costs. A rule whose parts are whole numbers and lists of months, days of the month and days of the week, with or without positions among what they pick, and whose period is a day or coarser, is a predicate on a day number: the weekday is one question of the calendar for a period's first day and then counted round the week; a day of the month is counted from the month's first label where the month's labels count its days (decision 75); a position is an index into the days that pass. The options were (1) the matcher in front of the engine, taken only where a rule is plain and a period is one it can test, proved equal to the engine by the measures; (2) the engine alone; (3) the matcher as the meaning of plain rules, two meanings where there was one.

* **Decision (2026-10-15).** Option 1.

* **State.** Built: `Tempo.Matcher` (284 lines, 178 of code) compiles a rule's parts once, in `Tempo.Recurrence`'s walk, to the months, the days counted from either end, the weekdays and the positions it tests and the readings of the clock it names; in a placed period it walks the period's days a month at a time, the calendar asked once a month and once a period, each day that passes given each reading, a reading the zone's clock skips left out, the positions applied, and each occurrence placed once as the engine places one. It leaves to the engine every other rule (a nested selection, a set of them, a day of the year, a mask, a range it cannot count, an event, a roll, a skip, a period finer than a day), a period in which a month does not count its days (England, September 1752), and a period on a fixed offset written beside a shift; the engine's look-ahead past periods that pick nothing is unchanged. The measures hold it to the engine: `rrule_measure_test.exs` (192 rules from three starts), `rfc5545_examples_test.exs`, `cron_test.exs` and the rule tests, and the conformance fixtures are unchanged; `matcher_test.exs` holds what compiles. The benchmark: weekly Monday, Wednesday, Friday 17.7 to 3.3 ms, the last weekday of the month 33.0 to 4.0, weekdays 4.9 to 3.8, daily 0.25 to 0.19; yearly (a nested selection) and hourly (a period of an hour) go to the engine and are unchanged at 1.75 and 8.4 ms. Against 1.6.4 the weekly rule is 3.9 times faster and the monthly 6.5 times, where they were 1.4 and 1.3 times slower; the daily rules are at 1.1 to 1.2 times 1.6.4, their cost now the period's own placing in the walk (`occurrence_at/4`) and the occurrence's writing, which are the value placings decision 63 leaves. `Tempo.Recurrence` is 940 lines (624 of code) and `Tempo.Select` 1058 (706), with `positions/2` public for the matcher.

## 77. `tz` as a dependency, asked where no database is configured

* **Question.** Tempo asked only the `Calendar.TimeZoneDatabase` the application configured, under `:ex_tempo` or `:elixir`, and under Elixir's own default, which knows only UTC, refused every named zone as `:no_database`. Every guide, the README and the livebooks told the reader to add `tz` and set it first, `tempo_holidays` requires it, and `tz` is the community's choice over `tzdata` (the user, 2026-10-16). Should Tempo require it?

* **Context.** The options were (1) `tz` a dependency, asked where neither `:ex_tempo` nor `:elixir` names a database, a database configured asked as before, and Tempo setting no global database; (2) `tz` a dependency and `Calendar.put_time_zone_database/1` called at start, which sets the application's `DateTime` behaviour from a library; (3) as it was, `tz` for dev and test only. Option 1 costs an application without `tz` one compile of the IANA data; one on `tzdata` carries both, which agree. It makes the transition table (decision 73) exact by default, since the `tz` adapter is then always present, and makes the request to `tz` for a public periods function one from a dependent package.

* **Decision (2026-10-16).** Option 1.

* **State.** Built: `{:tz, "~> 0.28"}` in every environment; `Tempo.Zone.database/0` reads Tempo's setting, else Elixir's where it is other than `Calendar.UTCOnlyTimeZoneDatabase`, else `tz`'s database; Elixir sets its UTC-only default in its own application env, so that default is not read as a choice, and a UTC-only database chosen on purpose is set under `:ex_tempo`; `:no_database` is now the refusal for a database configured that knows only UTC, its message saying so (`zone_database_test.exs`). The README's database section, the iCalendar guide and the booking tutorial say `tz` comes with Tempo and that `:ical` reads Elixir's own setting, which an application still sets to import a `TZID`; the tutorial's install line, which named `~> 3.0`, names `~> 2.0`.

## 78. Translating Tempo to Rust, Zig and Roc

* **Question.** Can Tempo be translated to Zig, Rust and Roc keeping the design and the public API as closely as possible, passing the same tests and conformance, with documentation that serves every port; the Rust idiomatic and safe, and ICU assumed for words and calendars in place of Localize and Calendrical?

* **Context.** `plans/translation-assessment.md`, from a census of `main` at `508e981` and the state of ICU4X 2.3, ICU4C 78.3, Zig 0.17 and Roc on 2026-10-16. The design is already written for ports (`guides/architecture.md`, the grammar, the conformance fixtures). ICU4X answers the core of the calendar contract for 16 of the census's 26 calendars, and not quarters, the weeks of a month, the bounds over all years, the cycle of years, solar terms, the weeks of any calendar but ISO's, astronomy or a locale's words. Nine questions were put to the user one at a time, each with a recommendation (the plan's section 8).

* **Decision (2026-10-16).** Rust first; Zig reassessed after its 1.0 and Roc after its 0.1. Beside the Rust port, a calendar crate that implements the contract over ICU4X and answers what ICU4X does not, with the eight calendars ICU lacks that are arithmetic on the Gregorian or Julian calendar, and an astronomy crate for equinoxes, solstices, new moons and solar longitude, with a hemisphere table; the lunisolar and observational calendars wait for a consumer. `parse/2` reads ISO 8601 only until ICU4X reads a locale's words. `#![forbid(unsafe_code)]` in the port's own three crates; a dependency's `unsafe` reviewed when it is added. Words for intervals, relative times and durations behind a feature marked unstable. Years −9,999 to 9,999 placed (ICU4X's `Date::try_new`), the rest read and written but refused by name when placed, so `Y12026` and `Y-61000/-2000` are expected differences. `jiff` for zones. Predicates return `Result<bool, Error>`. The Elixir suite run against the Rust core through Rustler while the engine is ported, then retired. The guides' examples and the census's walks and selections exported as text fixtures before the port begins.

* **State.** To build: the answer fixtures first (`TODO.md`, Open), then the port (`TODO.md`, Blocked on them).

## 79. A selection of a value no period has

* **Question.** A selection that names a value no period has (`L40DN`, `LT25HN`, `L60WN`, `L6M40DN`): does it select nothing, or is it refused?

* **Context.** Found on 2026-10-16 when the calendar census's selections (`Tempo.Matrix.CalendarCensus.selections/1`, worked out apart from the library and held by no test since the redesign) were measured against Tempo for the conformance fixtures: 985 selections, 800 agreeing, 143 of the differences this one. The census, written before the redesign, passes such a value over and selects nothing; Tempo's validator refuses it as it refuses `2026Y6M40D`, an `InvalidDateError` out of range. A value some periods lack (`L31DN`) passes over the periods without it either way.

* **Decision (2026-10-16).** Refuse by name: a selection is checked as a value is, as RFC 5545 bounds `BYMONTHDAY` to 1–31. The census changes to expect the refusal.

* **State.** Built: the census's selections expect the refusal for a month, a day, a day of the week, a week or an hour past every calendar's last, and `census.json` holds it as `no_such_value`; a position or a day of the year past the period's still selects nothing.

## 80. A day of the week, in a calendar whose week does not begin on Monday

* **Question.** In a calendar whose week begins on another day (`Calendrical.NRF`, Sunday), does `K` in a selection name the nth day of the calendar's week, as it does in a week date, or the day of the week counted from Monday?

* **Context.** Found with decision 79: 15 NRF selections differ. `2026Y20W3K[u-ca=nrf]` is the week's third day, a Tuesday, as decided on 2026-10-05 and held by the census, but `2026Y20WL3KN[u-ca=nrf]` selects the Wednesday, the selection engine reading `K` as the day of the week from Monday. In a calendar whose week begins on Monday the two readings are one.

* **Decision (2026-10-16).** The nth day of the calendar's own week, in a selection as in a value, so that a written unit has one meaning; RFC 5545's named weekdays (`WE`) are numbered for the calendar in `Tempo.RRule`'s lowering.

* **Decision revisited (2026-10-16).** Put again with its full reach: nine calendars of the census begin their weeks on another day (Sunday: Hebrew, the three Islamic, Coptic, the two Ethiopic, NRF; Saturday: Persian), as does any expression written `[u-fw=…]`, and decision 14 had a day of the week on its own numbered from Monday (`Tempo.day_of_week(~o"2026-06-21[u-fw=sun]")` was 7). The user chose the nth day of the expression's week everywhere: a week date, a day of the week on its own, a selection, a rule, in every calendar and week start. It supersedes that part of decision 14. A day named from outside Tempo (RFC 5545's `BYDAY`, cron's field, CLDR's weekend, the builder's `:monday`) is numbered in the expression's calendar; a selector of one calendar applied in another names the same days.

* **State.** Built: `Tempo.Calendar.day_of_week/4` asks the calendar's own numbering (`day_of_week(…, :default)`), beside `iso_weekday/4`, `first_weekday/1` and the two conversions; `Tempo.day_of_week/2`, `Tempo.Workdays`, `Tempo.RRule`, `Tempo.Select.weekdays_in/3`, `Tempo.Builder`, `Tempo.Explain`; the census's oracle numbers a day as the calendar does. `tempo_holidays` numbers its weekdays from Monday and is to follow.

* **Followed through (2026-10-16).** A day of the week of one calendar placed on a value of another is the same day there in `on/2` and `at/2` too, as in `select/3` and `to_calendar/2` (the user: "Same day everywhere"); a month and a day are the other's units, as written. `Tempo.selection/2` builds a selection in a calendar (`[u-ca=hebrew]`), and the builders take a day by its name, numbered in the expression's calendar.

## 81. The weeks of a rule in another calendar

* **Question.** A rule with `RSCALE` (RFC 7529) and `BYWEEKNO`: are its weeks the calendar's own, or RFC 5545's (weeks from `WKST`, Monday by default, week 1 the first with four days) counted over that calendar's year?

* **Context.** `FREQ=YEARLY;RSCALE=HEBREW;BYWEEKNO=10;BYDAY=MO` is 9 November 2026 in Tempo, the Monday of the Hebrew calendar's own week 10 of 5787; RFC 5545's rule over the Hebrew year would give 16 November. Calendrical's `date_from_week_date/3` answers the second, and its documentation calls that the weeks RFC 7529 counts.

* **Decision (2026-10-16).** Follow RFC 7529 consistently: a rule's weeks are its calendar's weeks, as its day of the week is its calendar's day of the week (decision 80). Tempo's reading stands.

* **State.** Built: nothing changes in Tempo.

## 82. The time zone database Tempo asks, as public API

* **Question.** Decision 77 made Tempo ask `tz` where the application configures no time zone database, or only Elixir's UTC-only default. `tempo_holidays` held its own copy of the rule Tempo's README had given before, Tempo's setting else Elixir's, and refused to start under Elixir's default, so after decision 77 it refused a configuration Tempo reads. How does a companion learn the database Tempo asks?

* **Context.** The options were (1) a public `Tempo.time_zone_database/0` that returns it, the companion calling it and refusing only a database that knows only UTC; (2) each companion repeating decision 77's rule in its own code, which drifts as the first copy did; (3) the companion calling the hidden `Tempo.Zone.database/0`, an engine module no companion is agreed to call (decision 15 allows `tempo_network` the calendar adapter alone).

* **Decision (2026-10-18).** Option 1.

* **State.** Built: `Tempo.time_zone_database/0` in the Frames section of `Tempo`, documented with an example and returning `Tempo.Zone.database/0`, held in `zone_database_test.exs` under each source of the database (Tempo's setting, Elixir's default, none). `tempo_holidays` reads it for its start-up check and for its evening day-start, and refuses to start only where it is `Calendar.UTCOnlyTimeZoneDatabase`, which is now only where an application names that database for Tempo.

## 83. How long a quiet rule is walked

* **Question.** A rule that selects nothing for a while is ended once it has been quiet for a cycle of its calendar's years (400 Gregorian, 28 Julian, 210 Islamic civil, a thousand years in a calendar with no cycle). Is one cycle enough?

* **Context.** Not when the rule repeats by an interval its calendar's cycle does not divide. `FREQ=MONTHLY;INTERVAL=7;BYMONTH=2;BYMONTHDAY=29;BYDAY=FR` from March 2025 selects in every seventh month, and 4,800 months to a Gregorian cycle is no multiple of seven, so each cycle selects in other months than the last: Tempo answered that it never occurs, where it occurs on 29 February 2504. Six of 56 such rules and starts were answered wrongly against `Tempo.RRuleMeasure`, every one with an interval of seven months or seven years. The options were (1) walking until the rule's periods and the cycle come round together, the cycle times `n / gcd(n, u)` for an interval of `n` and `u` of its units to a cycle, counted from the calendar; (2) `n` cycles for every interval, as right but `n` times as long where one cycle is enough (a quarterly rule, three months to a cycle of 4,800); (3) one cycle, documented as a limit.

* **Decision (2026-10-25).** Option 1. A calendar with no cycle is walked its thousand years `n` times over. A rule that names times of day alone, walked two years for a zone's changes, is walked `n / gcd(n, u)` times as long for an interval of a clock unit, with `u` of them to a day.

* **State.** Built: `horizon/1` in `Tempo.Recurrence` counts the interval's units to a cycle from the calendar (`months_in_year_bounds/1` where every year has as many months, the days between two first days of a year a cycle apart, `days_in_week/1`), and walks the units it cannot count `n` cycles. The six rules and starts answer as the measure does, held in `rrule_test.exs`.

## 84. A quiet rule's look-ahead, in the units an interval selects in

* **Question.** A quiet rule looks ahead to where its parts next name a value and steps to that period. Where the value lies outside the first unit of a repeating interval, the unit RFC 5545's `INTERVAL` selects in, the step finds nothing and the rule looks ahead again from the next period, so a rule that never occurs visits every period of its horizon: about a second in the Gregorian calendar for `FREQ=MONTHLY;INTERVAL=3;BYMONTH=3,9;BYDAY=SA,SU` from January, and 94 seconds in the Persian calendar, whose every date costs about 30 µs. Should the look-ahead pass such values over?

* **Context.** Rules whose parts name nothing in the horizon already end in one look-ahead, in 16 to 60 ms. Decision 83 lengthens the horizon for some intervals, and with it the walk.

* **Decision (2026-10-25).** The look-ahead names only a value in the first unit of its period's interval, so a quiet stretch is passed in one look-ahead.

* **State.** Built: `first_selectable/3` passes over a named value outside its period's first unit, read from the units the value is written in where they are the period's own. The search carries its place among the periods from one year to the next, each period placed once from the start the one before carried, and reckons a value more than five periods on (`@periods_stepped_to`). A never-occurring quarterly rule takes 61 ms (306 before), every second month 79 ms (508), Islamic civil 78 ms (581), Julian 12 ms (84); with weekends named, 175 ms (1,000), of which 146 ms is finding the weekends. Persian, a horizon of 3,000 years at about 5 ms a year, takes 15 s (94).

## 85. A written end read as it is said

* **Question.** Law 9 reads an end written to a calendar unit through (`2026/2028` is three years) and one written to a clock unit as a boundary (`T09/T17` is eight hours, ending as five begins). A value written to a clock unit is the unit it names (`T14H` alone is the hour from 14:00), so as an end the hour counts as an instant where the year counts whole. Should every end be read the same way?

* **Context.** Found by the user on 2026-10-26, after 2.0.0 was published. The options were (1) keep law 9, each end read as it is said aloud; (2) every end read through, the clock's as the calendar's; (3) every end a boundary, as in 1.6. Option 2 was built and then withdrawn the same day: nine to five became `T09/T16`, which nobody says. ISO 8601 does not decide it. Part 1 defines an interval by two instants, both included unless otherwise stated, and gives no rule for an end of reduced precision. Part 2 reads date ends through in its grouped units (the first half of 2018 is `2018-01-01/2018-06-30`, and `2018Y9M25D/P8D` is `2018Y9M25D/2018Y10M2D`) and as boundaries in its repeat rules (a one-day occurrence is `2018-08-08/2018-08-09`). Every clock end in either part is a boundary.

* **Decision (2026-10-26).** Option 1, law 9 as published: dates through, times of day as boundaries. It is how each is said and the reading most of the standard's examples take. The two changes made while option 2 was built stay: the writer writes an end with a time of day from its hour (`2026Y1M5DT9H15M/T9H30M`, where 1.6 and the first 2.0.0 wrote `/T30M`), and a fraction of a second is truncated to its precision (`Scale.clock_at/2`).

* **State.** Option 2 reverted in Tempo, 2026-10-26; the writer and the truncation kept, their tests, the CHANGELOG and the migration guide updated. The companions are unchanged.

## 86. The ISO 8601 amendments

* **Question.** What ISO 8601-1:2019/Amd 1:2022 and ISO 8601-2:2019/Amd 1:2025 ask of Tempo, where they leave a choice: 24:00, a value's out-of-range parts, a negative day, canonical durations and the minute, expanded years, and the leap second.

* **Context.** The user bought both amendments on 2026-10-27; `plans/iso8601-amendments.md` sets each clause beside what Tempo did. One finding was no choice: an end written with no time shift takes its start's (Part 1 §5.5.1, already in 2019), which Tempo read as UTC.

* **Decision (2026-10-27).** D1: 24:00 is read at either end of an interval as the next day's first instant, is an error alone, and is written back as the next day's `T00`. D2: a value's out-of-range parts are refused, and carried with `overflow: :carry`. D3: a negative day counts back from the month's end (Part 2 §4.4.1.4), as before. D4: a canonical form for durations, a minute 60 seconds and years and months converting by the calendar's count, with `Tempo.Duration.compare/3` answering through it. D5: a sign and five or more digits is an expanded year; narrowed in building to a run with a `-` after it, since the standard's six-digit agreement reads a run alone of five as a decade. D6: second 60 stays an error, the 60-second minute stated as Tempo's nominal duration rule.

* **State.** Built 2026-10-27: the carried time shift, D1, D2, D4, D5, and the conformance guide for D3 and D6 (`plans/iso8601-amendments.md`).

## 87. An operand with no year and no window

* **Question.** A set operation on an operand with a year and one without (`~o"{6,7}K"`, `~o"12M25D"`, `~o"T09/T17"`) needs a `:within` window to place the second. Should an operation whose answer lies within the first take its stretch as the window, as an operand with no end already takes the other's stretch?

* **Context.** Asked by the user on 2026-10-28, writing the ANBIMA business-days example (`Tempo.difference(period, ~o"6K", within: period)`). The same session found that a window that is a range placed no operand with no year (the frame was read from `Spans.placed_in/2`, which places under one value only) and that a one-value window placed a wrapping span outside it (`12M/2M` in June); both fixed in `5ed8df8`.

* **Decision (2026-10-28).** An `intersection/3`, and a `difference/3` from the operand with a year and an end, place the operand with no year on that operand's stretch, as `:within` would. A `union/3`, a `symmetric_difference/3` and a `difference/3` from the operand with no year have no first member and no last, and still need a window. The member filters (`members_overlapping/3`, `members_outside/3`) are unchanged.

* **State.** Built 2026-10-28: `Tempo.Algebra.with_placing_window/4`, called by the set operations; `union/3`'s docs and the set operations guide.

## 88. The members of a set in a unit, in the order of time

* **Question.** A set in a unit (`{6,7}K`, `{15,1}D`, `{2027,2026}Y`) expanded to each member in the order written, member by member: `2026Y6M{6,7}K` was every Saturday of June and then every Sunday, and `2026Y6M{15,1}D` the 15th before the 1st. Should a set's values come in the order of time?

* **Context.** Found on 2026-10-28 placing the weekend by a window for the ANBIMA business days; the architecture guide (5.3a) wrote the order as written. The user: "Fix the older quirk too (date order)".

* **Decision (2026-10-28).** A set in a unit keeps the candidates any member names in their own order, which is the order of time, each once; a set in the first unit is sorted. A selection already ordered its picks by start, and is unchanged.

* **State.** Built 2026-10-28: `Tempo.Expand.select/2` and the first unit's literal values; the architecture guide 5.3a.

## 89. What Tempo asks of no calendar

* **Question.** The last calls Tempo made of Calendrical's own functions rather than of the calendar a value holds: its parser, the Easter computus, the names of the solar terms, a calendar resolved from its name, and the default calendar's solar terms answered by the Gregorian.

* **Context.** The TODO item "Every calendar call a callback, the rest of it" (the user, 2026-10-10: "all calendar calls in Tempo should be `calendar.some_callback`"), taken up on 2026-10-28 as "an architectural proof point we should validate". Calendrical already answers a solar term on every calendar (`solar_term/2`, the date of the term in any calendar); `Localize.Calendar.ISO` answers none, having no astronomy.

* **Decision (2026-10-28, the user).** No new callbacks for now. Easter is a question of the Gregorian and Julian churches, not of every calendar, and stays the event `(easter)e` that Calendrical computes; a solar term is asked of the calendar a value holds, and the default calendar's of the Gregorian, as decided on 2026-10-14; a question a calendar does not answer is an error. A locale's words for a date are read by Localize's parser, which Calendrical's only called. The grammar's words for the solar terms and a calendar named by an IXDTF `u-ca` value are resolved where they are read (global rule 10).

* **State.** Built 2026-10-28: `Tempo.Calendar.words/2` calls `Localize.DateTime.Parser.parse/2`; `test/tempo/calendar_surface_test.exs` reads the remote calls of every compiled module and holds Tempo to five calls into Calendrical, each with its reason, failing on any other and on any listed call no longer made.

## 90. No leap seconds

* **Question.** Whether Tempo keeps a table of UTC's leap seconds, counts them into a length (`Tempo.duration/2` with `leap_seconds: true`) and reports the ones a span holds (`Tempo.LeapSeconds`, `Tempo.Interval.spans_leap_second?/1` and `leap_seconds_spanned/1`).

* **Context.** [Resolution 5 of the 28th CGPM (2026)](https://www.bipm.org/en/cgpm-2026/resolution-5), adopted on 15 October 2026, makes UTC continuous from 20 May 2027: the difference from UT1 may grow to an hour, so no leap second is inserted again. The user, 2026-10-31: remove every reference to leap seconds, and ignore the 27 inserted from 1972 to 2016, "even though thats technically a breaking change".

* **Decision (2026-10-31, the user).** Tempo has no leap seconds, past or future. Every minute is sixty seconds, a second numbered 60 stays refused, and a length is the length on the clock, as POSIX time counts it.

* **State.** Built 2026-10-31: `Tempo.LeapSeconds`, `Tempo.duration/2` with options, `Tempo.Interval.spans_leap_second?/1` and `leap_seconds_spanned/1` removed; the guides' leap-second recipes removed; the conformance guide cites the resolution.

## 91. Day starts, in Calendrical

* **Question.** Where the maths of when a calendar day begins lives, and how Tempo and `tempo_holidays` reach it: a Hebrew or Islamic day placed on the UTC line, from the evening before to the evening of the day.

* **Context.** `tempo_holidays` projects such a day itself (`Tempo.Holidays.DayStart.project/3`), with Astro for sunset and its own evening clock, and the TODO item asked for it in Tempo. The user, 2026-11-01: "Calendar maths goes only in Calendrical. Astro maths goes only in Astro." Calendrical's `date_at/2` answers the other direction, an instant to its date, and disagrees with `tempo_holidays` on the evening's clock (a fixed offset against a zone's wall clock) and on where an Islamic day begins (Mecca alone against any place). `plans/day-start.md` sets it out.

* **Decision (2026-11-01, the user).** A day start is calendar-relative, as everything else is: "The user specifies the calendar … and the location is already implied", and the boundary is the calendar's too. (1) Calendrical gives `day_bounds/1` on each calendar that has `date_at/2`: `{:ok, {start, stop}}`, the UTC instants of the sunsets the day begins and ends at, at the calendar's own place (Jerusalem; Mecca for Umm al-Qura and RGSA; Cairo for the observational calendar, where it predicts each month's crescent), the inverse of `date_at/2` with `day_start: :sunset`. It takes no location, zone or boundary. (2) Tempo projects with `Tempo.day_start/1`, over it. (3) A day start of another place is another calendar, defined with its place (Deferred). This replaces the first form of the decision, the same day: `day_bounds/2` with `date_at/2`'s options, a `:time_zone` for an 18:00 evening, and a `:location` on the Islamic calendars.

* **State.** Planned 2026-11-01 (`plans/day-start.md`); Calendrical's `day_bounds/1` is built first, and Tempo's and `tempo_holidays`' wait on its release.

## 92. The Bengali date rules, in the 1987 Bangla calendar

* **Question.** Which calendar a `bengali-revised` date of date-holidays' grammar is read in, now that Calendrical has the Bangla calendar of Bangladesh.

* **Context.** The user, 2026-11-01, chose to build the Bangla Academy's 1987 rules, the 2019 revision and the composite of the two (`Calendrical.Bangla.Revised1987`, `Calendrical.Bangla.Revised2019`, `Calendrical.Bangla`), named `bangla`. date-holidays computes the rules with `date-bengali-revised`, which keeps the 1987 rules, and writes Bangladesh's national days in them: Victory Day, 16 December, is `bengali-revised 9-2`, 2 Poush. The 2019 revision moved it to 1 Poush, so the same rule in the composite falls on 17 December from 16 October 2019.

* **Decision (2026-11-01).** `bengali-revised` names `Calendrical.Bangla.Revised1987`, written `[u-ca=bangla-1987]`: the rules are dates of the calendar their dataset writes them in, and each national day falls on the Gregorian day it is kept on in every year.

* **State.** Implemented in v2.4.0, on Calendrical 2.5.

## 93. Two ISO values ordered by their written units

* **Question.** Whether `Tempo.compare/3` must place both values on the line to order them, at 2.1 µs a comparison where 1.6.4 took about 0.2 µs by comparing fields.

* **Context.** A profile of comparing a month and a day (`bench/against_1_6_bench.exs`) found the cost spread thin over placing each operand (`Spans.placed/2`, about 1 µs each), agreeing their frames and sorting their spans, with no single place to make cheaper. Two values of `Calendar.ISO` on one line, each written from its year down, are ordered by their units: a unit one writes and the other does not is read at its first (month 1, day 1, hour 0), so `2026-06` begins with `2026-06-01T00` and ends after it.

* **Decision (2026-11-05).** `Tempo.compare/3` asks `Tempo.Order` first. It orders two values of `Calendar.ISO` with no zone, no qualification and one time shift (or none), each written in units from the year to the second, by those units; anything else (a zone, another calendar, a week or ordinal date, a mask, a fraction of a second, a span or a set) is placed as before. A property test holds the two to the same answer for every pair it draws, by start and by start and end. The order of a calendar's months is the calendar's to answer, and is assumed only of `Calendar.ISO`; every other calendar is placed through its own module.

* **State.** Implemented. Comparing a month and a day is 136 ns, from 2.1 µs; two zoned days are placed, about 5.3 µs.

## 94. Occurrences stay a lazy stream

* **Question.** Whether a recurrence's occurrences, made one at a time by `Stream.unfold/2` and a pipeline of `Stream` stages, should be made by a loop into a list where the caller takes a bounded number.

* **Context.** Profiled on 2026-11-05 (`MIX_ENV=dev`, `:tprof`), the stream machinery (`Stream` and `Enumerable`) is 4.6% of the time of the daily rule of thirty, 4.4% of the weekday rule of 520 and 9.9% of the hourly rule of 720, and 11.7% of the daily rule's memory. Asking the zone is 34 to 41% of the time and 34% of the memory of the same rules.

* **Decision (2026-11-05, the user).** Declined. A loop would recover at most a tenth, for a second way of making occurrences beside the lazy one an endless rule needs. The zone is asked first (`TODO.md`, "The zone asked in the engine").

* **State.** Declined; the stream is unchanged.

## 95. A frame resolved once an operation, and no `:persistent_term` written at runtime

* **Question.** How the engine stops paying for a zone's table on every question of it, about 220 ns where the search in a table in hand is 39 ns and a rule asks 14 times an occurrence (34 to 41% of a rule's time); and where a zone's table and a calendar's first weekday are kept once `:persistent_term` may not be written at runtime.

* **Context.** Each question reads the configured database (two application env reads, 84 ns) and finds the table in `:persistent_term` (86 ns). `Tempo.Zone.Table.of/3` writes a zone's table there on its first question and again each time it grows, and `Tempo.Calendar.first_weekday/1` writes each calendar's answer on first use; every such write is a system-wide GC. A table is built from the database's listed periods in about 25 µs, and grown past their end (2032 for `tz`) by sampling in about 42 ms, so it cannot be built anew for each operation. The engine's frames (`%{calendar, zone, shift, frame}`) are rebuilt from values where they are used (`Spans.frame_of/1`), so a resolved table has no carrier today.

* **Decision (2026-11-05, the user).** "We can assume that the timezone database is stable for any given operation", and "Go with option 1, threading": an operation resolves its zone's table (and its calendar's first weekday) once and hands them on with a resolved frame, beside the values, through the engine, which decisions 57 and 63 had declined for a value's position. "Dynamic use of persistent_term is not permitted": no runtime `put` or `erase` (the global rule 14); the two writes are removed. `plans/resolved-frame.md` sets out the work.

* **State.** Planned 2026-11-05.

## 96. The time zone database is Tempo's for as long as it runs

* **Question.** Where the tables of each zone's offset changes are kept, now that `:persistent_term` may not be written at runtime (decision 95), and whether the engine must carry a resolved frame to stop paying for a zone's table on every question.

* **Context.** Every zone name Localize knows (601, canonical and aliases) is listed by `tz` but four; reading all their changes and building their tables takes about 20 ms and 764 KB. The tables reach the end of `tz`'s list, September 2032 at the earliest; past it `tz` makes a zone's periods from its rules at about 32 µs a question, and a table grown by sampling takes about 42 ms a decade a zone, too long to build for every zone at startup. An ETS read copies a table out (787 ns for America/Chicago).

* **Decision (2026-11-05, the user).** "Lets consider the time zone database stable for the life of Tempo. Therefore we can build a static lookup table and put it in persistent_term", and "if, for some reason, a user needs to change tz database they will have to restart Tempo and thats ok". `Tempo.Supervisor`, Tempo's supervision tree, reads the configured database as it starts and builds the table of every zone it lists, by Localize's names, once, in `:persistent_term`; a question takes the static table where its tick is within it. A question past a table, of a zone with no listed changes, or of a database that lists none, is answered by a table built and grown in an ETS table owned by `Tempo.Zone.Store`, the tree's one process. A host supervises the tree itself with `runtime: false` (rule 12). This supersedes decision 95's resolved frame, which the static tables make unneeded for most of its gain.

* **State.** Implemented 2026-11-05. A zone question is 139 ns, from 220; the daily, weekday and hourly rules are 16 to 20% faster. A database configured, or a zone update to the database package, after Tempo starts is Tempo's once it restarts.

## 97. Where a calendar step lands on a change of the clock

* **Question.** `Tempo.shift/3` moves a zoned value's date by the calendar and keeps its reading of the clock, and adds the units of the clock as elapsed time. Where the step lands on a reading the zone's clock skips, or shows twice, which moment is it? The behaviour was built but not recorded; reviewing [elixir-lang/elixir#16051](https://github.com/elixir-lang/elixir/issues/16051), where `DateTime.shift/3` counts a day as twenty-four elapsed hours, found it undocumented.

* **Context.** A value written to a reading the clock skips is refused (`Tempo.ZoneError`, `:gap`), and a rule leaves such a reading out (decision 36), because a selection asks which moments have that reading and the answer is none. A shift asks where a value moves to, and refusing it would make `shift(~o"2026-03-28T02:30[Europe/Amsterdam]", day: 1)` an error for a valid value and a valid duration. The options were (1) read the landed reading by the offset before the change, so it comes out after the gap by its length (02:30 is 03:30), and a reading shown twice at its first showing; (2) refuse a step onto a gap; (3) land on the moment the clock goes forward (03:00). Java's `ZonedDateTime.plusDays` and Temporal's default `"compatible"` disambiguation take option 1, as RFC 5545 §3.3.5 reads a local time that does not occur.

* **Decision (2026-11-06, the user).** Option 1. A calendar step that lands on a reading the clock skips is read by the offset before the change; one that lands on a reading shown twice is its first showing, as a value written to it is. A value written with a shift takes the zone's shift where it lands. A day the zone leaves out altogether (Pacific/Apia, 30 December 2011) is stepped over.

* **State.** Implemented, now documented on `Tempo.shift/3` and in `guides/falsehoods.md` and `guides/design-decisions.md`. The review also found that a shift by clock units onto a second showing, and `Tempo.from_elixir/2` of a `DateTime` there, gave the first showing; fixed in `6ce98621` with tests in `shift_test.exs` and `interop_test.exs`.

## 98. The static zone tables reach 2100 for `tz`

* **Question.** The static zone tables (decision 96) end where `tz`'s compiled list ends, September 2032 at the earliest. A question past it went to the ETS store, which copies the zone's grown table out at each read, so the yearly rule of fifty years and the last weekday of 240 months became slower than before decision 96 (3.9 and 6.5 ms, from 1.7 and 4.3). How are dates past the list served?

* **Context.** `tz` makes a zone's periods past its list from the zone's rule, three years at a time, with `Tz.TimeZoneDatabase.generate_dynamic_periods/3`, which is `@doc false`. The options were (1) extend each static table through 2100 with that function as Tempo starts; (2) make the store hold a grown table so that a read copies less; (3) both; (4) accept the regression.

* **Decision (2026-11-06, the user).** Option 1. `Tempo.Zone.Transitions.Tz` lists a zone's rule-made changes with its compiled ones through the start of 2101, asking the generator every second year from the rule's first (an answer holds the year asked and the next whole, and only the last change of the year before), once for each rule, start and offset, which the 193 zones with a rule share as 43. The transitions callback takes a list of zones so that they can be shared. The function is guarded as `Tz.PeriodsProvider` is: a `tz` without it, or one where it fails, lists what it compiles and the store serves the rest. The gap is part of [mathieuprog/tz#45](https://github.com/mathieuprog/tz/issues/45).

* **State.** Implemented 2026-11-06. The build is about 40 ms and 1.17 MB, from 20 ms and 764 KB. The yearly and last-weekday rules take 1.4 and 3.0 ms, 2.0 and 4.5 MB, from 3.9 and 6.5 ms, 12.2 and 22.1 MB; the last weekday is now 0.35 times 1.6.4's time. `zone_table_test.exs` holds every listed change of every zone to `DateTime`, and six zones of both hemispheres to two changes a year and `DateTime`'s offset monthly through 2100.

## 99. Nested selections of days compiled by the matcher

* **Question.** The matcher (decision 76) left every rule with a nested selection to the engine, among them the commonest yearly rules: the fourth Thursday of November (`[month: 11, selection: [day_of_week: 4, instance: 4]]`), the first and last Sunday of April and October (a set of selections). The yearly rule of the benchmark took 1.4 ms for fifty years, 4.5 times 1.6.4. Can the matcher take them?

* **Context.** The engine reads such a rule in three steps (`Tempo.Select`, ISO 8601-2 §12.1): the parts before the nested selection pick the months it is made in, or the period where there are none; each nested selection picks days in each of them, its positions counted there; the parts after pick within each day. The options were (1) compile the shape in which the parts before are months, each nested selection is days of the month and of the week with positions, and the parts after are readings of the clock, in a period of a month or a year; (2) compile nested selections of any parts; (3) leave them to the engine.

* **Decision (2026-11-06).** Option 1, the shape every RRULE of `BYMONTH` with a counted `BYDAY` and every holiday rule of a counted weekday make. A window, parts other than months before, positions or other parts after, or a period of a week or a day, stay the engine's, as does a period that does not begin and end with a month (a month at its edge would be cut, and its positions counted in part of it).

* **State.** Implemented 2026-11-06 in `Tempo.Matcher`: each month's days are filtered by each selection's tests, positioned in the month or the period with `Select.positions/2`, joined in time order, and given the readings of the clock as a plain rule's days are. `matcher_test.exs` holds eight such rules to the engine in four years and four Marches of Chicago, among them readings the clock skips and shows twice; the measures and the RRULE fixture's yearly rules pass unchanged. The benchmark's yearly rule is 0.61 ms and 0.95 MB, from 1.4 ms and 2.0 MB, 1.9 times 1.6.4; the plain rules are unchanged, measured against the previous matcher side by side.

## 100. Readings of the clock in an hour or a minute compiled by the matcher

* **Question.** An hourly or minutely rule (`FREQ=HOURLY`, its start giving it minute 59) went to the engine in every period: 7.4 ms for 720 occurrences in Chicago, 8 times 1.6.4, a quarter of it questions of the zone (22 an occurrence) and the rest the engine's general selection of one reading in an hour. Can the matcher take it?

* **Context.** In an hour whose offset does not change, a reading of minute `m` is the hour's start and `m` minutes of elapsed time. Where the offset changes within the period, or a reading in it is shown a second time, the reading is not, and the engine's handling of showings (decision 36) is the meaning. The options were (1) compile a rule of readings of the clock alone in a period of an hour or a minute, taking a period where the zone's offset holds through it and the two days before (no backward change of the clock is longer than a day), and leaving any other to the engine; (2) compile it and answer showings in the matcher too; (3) leave it to the engine.

* **Decision (2026-11-08).** Option 1. The units up to the period's are tests (`BYHOUR` in an hourly rule), the finer ones the readings, named from the next unit down without a gap and one at least. A period that does not begin on its unit of the wall clock, or is not written as a date of months and days, is the engine's, as are positions, days and a period of a second.

* **State.** Implemented 2026-11-08 in `Tempo.Matcher`: one question of the zone a period, and each reading placed by elapsed ticks. `matcher_test.exs` holds four rules of hours in every hour of eight days (Chicago, Lord Howe's half-hour change, Kathmandu, a floating and a fixed-offset day) and three of minutes in the minutes of four hours about a change, the second showing among them, to the engine, extents and written spans both. The benchmark's hourly rule is 2.7 ms and 3.9 MB, from 7.4 ms and 11.9 MB, 3.0 times 1.6.4. The comparison found that the engine selected nothing in a span at a fixed shift of an hour or more ahead of UTC, its containers made from the span without the shift its ends carry; `Tempo.Select.container_at/4` now gives them the frame's shift (`fixed_offset_test.exs`).

## 101. The `Tempo.Intervallic` protocol is one function giving an expression

* **Question.** What shape has a protocol by which a caller's struct stands for the time it covers? The 1.x note proposed `from/1` and `to/1`, the ends of an interval.

* **Context.** 2.0 has one struct whose form is a value, a span or a set; a booking may be a day, an interval or a set of nights. The options were (1) one `to_tempo/1` returning `{:ok, expression}` or `{:error, exception}`, as the library's functions return; (2) the two ends, which say only a span.

* **Decision (2026-11-08, the user).** Option 1. The protocol falls back to `Any`, whose implementation returns a `Tempo.ConversionError` with reason `:not_an_expression`, so that `to_tempo/1` never raises; an implementation that returns anything but an expression or an exception is refused with the same error.

* **State.** Implemented in `lib/tempo/protocol/intervallic.ex`; the API reads an operand through `Tempo.Operand`, a `%Tempo{}` passing with no dispatch.

## 102. The protocol is accepted where two expressions are compared or combined

* **Question.** Which functions take a value that implements `Tempo.Intervallic`?

* **Context.** Relations and set operations take two things a caller already holds, where a copy is friction; a function that transforms a value answers a `%Tempo{}` whatever it is given. The options were (1) where two expressions are compared or combined; (2) every public function.

* **Decision (2026-11-08, the user).** Option 1: `Tempo.relation/2`, the eight predicates, `Tempo.compare/3` (so `Enum.sort(bookings, Tempo)`), `union/3`, `intersection/3`, `difference/3`, `symmetric_difference/3`, `members_overlapping/3`, `members_outside/3`, `members_in_exactly_one/3`, `Tempo.Allen`, and `Tempo.IntervalSet.new/2` and `relation_matrix/2`. Other functions take a `t:Tempo.t/0`, which `to_tempo/1` gives.

* **State.** Implemented; `test/tempo/intervallic_test.exs`.

## 103. A caller's struct is found again through metadata

* **Question.** How does a caller get their own struct back from an answer, the bookings that overlap a slot?

* **Context.** The operations that keep members keep each member's metadata. The options were (1) the implementation puts what it likes in the expression's metadata; (2) Tempo stores the original value under a fixed key; (3) nothing is carried.

* **Decision (2026-11-08, the user).** Option 1, with no new mechanism. A set operation's result carries its first operand's metadata, as for any expression.

* **State.** Implemented; the moduledoc and `guides/interop.md` show a booking that puts itself in the metadata.

## 104. Elixir's date and time structs implement the protocol

* **Question.** Should `Tempo.overlaps?(~D[2026-06-15], ~o"2026-06")` work, where it returned `:not_an_expression`?

* **Context.** `Tempo.from_elixir/2` already reads each of Elixir's structs as one expression. The options were (1) `Date`, `Time`, `NaiveDateTime`, `DateTime` and `Date.Range` implement it as `from_elixir/2` reads them; (2) only `%Tempo{}` and the caller's structs.

* **Decision (2026-11-08, the user).** Option 1. Elixir's `Duration` does not: a length is no span of time.

* **State.** Implemented. A struct is read in its own calendar, `Calendar.ISO` for Elixir's, and a set operation answers in its first operand's.

## 105. A set's members are its members with what its exclusions cover taken out

* **Question.** What are the members of a set written with an exclusion (`{2026-06,2026-07,^2026-06-15}`, `{2017Y..2022Y,^2020Y}`), as `Tempo.members/2`, `Tempo.IntervalSet.members/1`, `count/1`, `first/1`, `Enum` and `Tempo.to_string/1` give them?

* **Context.** Reviewing `Table.Reader` for a set (TODO) found that every one of those gave the excluded entry as a member (`{2017Y..2022Y,^2020Y}` had two members, the range and 2020), that `duration/1`, `count/2`, `shift/2`, `trunc/2`, `round/2`, `at_resolution/2`, `extend/1`, `bounded?/1` and `explain/1` raised `FunctionClauseError` on any such set, and that a member cut by a finer exclusion was written to its own resolution, so June less the 15th was written as June twice; the engine's own spans were cut right, and relations answered correctly. The totality corpus had no set with an exclusion. The options were (1) a member no exclusion touches as written, one an exclusion covers left out, and one it falls inside the pieces either side of it, as spans; (2) the entries written without `^`, unchanged, the exclusions applying only to spans.

* **Decision (2026-11-08, the user).** Option 1, which matches the architecture's spans of a set and gives a table of a set true rows. A member an exclusion touches is read as its own members (law 6) first, so `{2017..2022}Y` less 2020 is the five years as written; a piece is written to the finer of the member's resolution and the exclusions' (`Tempo.Exclusions`).

* **State.** Implemented 2026-11-08: `Tempo.Exclusions.members/4` and the finer piece model, `Spans.members/2`, `IntervalSet.members/1` and `first/1`, `Parts.bounded?/1`, `Measure`'s resolution, `Explain`. `test/tempo/set_exclusion_test.exs`; the corpus has a `set_exclusion` class, and every totality group passes with it.

## 106. A shift moves a set's exclusions; a rewrite keeps them as written

* **Question.** When a set with exclusions is shifted, truncated, rounded, extended or written at another resolution, what becomes of its exclusions?

* **Context.** An exclusion says which time the set does not cover. The options were (1) a shift moves every member and every exclusion by the same duration, and a rewrite of the members leaves each exclusion as written; (2) every operation applies to members and exclusions alike, so June less the 15th truncated to the month would leave nothing.

* **Decision (2026-11-08, the user).** Option 1.

* **State.** Implemented in `Tempo.Shift` (`shifted_entry/2`, `rewritten_entry/2`); `set_exclusion_test.exs`.

## 107. A bounded plural expression is a table of its members

* **Question.** Which expressions does `Table.Reader` read as a table, and what are its columns?

* **Context.** The 2.x implementation was for the `Tempo.IntervalSet` struct, dropped in the redesign; every expression is now a `%Tempo{}`, so the protocol is implemented for `Tempo` and must say which forms are tabular. Kino calls `Table.Reader.init/1` on what it is asked to show, so an expression that answers rows is offered as a table. The options were (1) the `{:all, members}` form alone; (2) every plural expression (law 6: one whose `Enum` yields members, not children) that is bounded; (3) every expression, a singular one as a table of one row.

* **Decision (2026-11-08, Claude, for the user's review).** Option 2. A set, a one-of set, a recurrence with an end and a value with a list are each read by `Tempo.members/2`, so the line law 6 draws is the one that gives them all; a single value or span is one thing, not a table, and one with no end has rows that never end. The columns are `:from` and `:to`, a member's interval ends as the reader reads them (law 9), then each metadata key the members carry in the order it first appears, `nil` where a member has none; a key named `:from` or `:to` is left out.

* **State.** Implemented 2026-11-08 in `lib/tempo/protocol/table_reader.ex`, on the optional `table` package; `test/tempo/table_reader_test.exs`.

## 108. An offset its zone disagrees with is refused, critical or not

* **Question.** What does the reader do with an offset that the zone after it gives differently at that reading, as `2020-01-15T12:00-02:00[America/Sao_Paulo]` written before Brazil dropped daylight saving in 2019, where the zone now gives `-03:00`?

* **Context.** Found 2026-11-16 comparing Tempo with Jiff. Tempo refuses the critical form (`[!America/Sao_Paulo]`, `Tempo.ZoneError` `:inconsistent`) and reads the elective form as the instant its offset names (14:00 UTC), but arithmetic reads it again by its reading and the zone, so `Tempo.shift(value, hour: 1)` gives `13:00-03:00`, 16:00 UTC. RFC 9557 section 3.4 says an application MUST act on the inconsistency when the zone is critical and MAY when it is not. Jiff rejects by default; Temporal's `offset` option is `"reject"` by default, with `"use"`, `"prefer"` and `"ignore"`. The options were (1) refuse it, critical or not; (2) an option of Temporal's kind, refusing by default; (3) keep reading it by its offset and make arithmetic hold to that instant.

* **Decision (2026-11-16, the user's).** Option 2, superseding decision 33: refuse it by default, critical or not, with an `:offset` option on `Tempo.from_iso8601/2` and `Tempo.new/1` as Temporal's: `:reject` (the default), `:use` (the moment the shift gives, written on the zone's clock with the shift the zone has there), `:prefer` (a shift the zone does not have dropped, the reading read by the zone) and `:ignore` (every shift beside a zone dropped). Asked because decision 33 had kept leniency so that a stored meeting stays readable after a zone's rules change; the option keeps it readable.

* **Found while building.** Tempo's own writer gives the end of an hour a shift the zone does not show there: Paris's summer hour on the night its clock goes back is `02:00+02:00/03:00+02:00`. An end written to a clock unit is a boundary, so it agrees with its zone where the zone has the shift just before it, as well as where a value at that reading would.

* **State.** Built 2026-11-16 in `Tempo.Offset` (the check and the resolution), called by `Tempo.Validate` and before validation by the reader and `Tempo.new/1`; `test/tempo/zone_validation_test.exs`. A builder of intervals or sets takes values already built, so a caller resolves each with `Tempo.new/1`.

## 109. A reading the clock skips or shows twice, resolved as the caller says

* **Question.** Should a caller be able to say what a reading means that its zone's clock skips (02:30 as New York springs forward) or shows twice (01:30 as it falls back), and with what default?

* **Context.** Found 2026-11-16 comparing Tempo with Jiff. Reading, `Tempo.new/1` and `Tempo.in_zone/2` refused a skipped reading and took the first showing of a repeated one; `Tempo.shift/3` landed as Temporal's `compatible` does (decision 97); rules and selections leave a skipped reading out and take the first showing (decision 36). Jiff and Temporal take one option, `compatible` by default, with `earlier`, `later` and `reject`. The options were (1) the option with today's defaults, (2) the option with `compatible` as the default everywhere, which reads a mistyped time in a gap as another time (law 7).

* **Decision (2026-11-16, the user's).** Option 1, named `:disambiguation` after Temporal's, with `:compatible`, `:earlier`, `:later` and `:reject`, on `Tempo.from_iso8601/2`, `Tempo.new/1`, `Tempo.in_zone/3` and `Tempo.shift/3`. With none, reading and building refuse a skipped reading and take a repeated one's first showing; a shift lands as `:compatible`. Rules and selections are left as decision 36 has them. `Tempo.shift/3` refuses `:disambiguation` with `:skipping`, whose walk through free time lands as `:compatible` does.

* **State.** Built 2026-11-16: `Tempo.Zone.resolved_at_wall/3` resolves a reading by a mode; `Tempo.Disambiguation` resolves an expression's readings before validation for the reader, `Tempo.new/1` and `Tempo.in_zone/3`, after `:offset`; the shift engine carries the mode in its frame to where a calendar step lands (`Tempo.Spans`). A `:gap` error and the new `:fold` error carry the two offsets either side of the change and name the option. A day, or an hour only part of which is skipped, is a period and is left as it is. `test/tempo/disambiguation_test.exs`.

## 110. Rounding to an increment, and which way

* **Question.** How does a caller round to the nearest quarter hour, or up to the next one, and which increments are allowed?

* **Context.** Found 2026-11-16 comparing Tempo with Jiff, which rounds with an increment and a mode. `Tempo.round/2` rounded to the nearest whole unit, half way going on, and `Tempo.trunc/2` took the unit a value starts in. The options were (1) a duration of one unit in place of the unit, or (2) an `:increment` option, as Temporal's `roundingIncrement`; for direction, (a) `:rounding` with `:nearest`, `:later` and `:earlier`, (b) `:mode` with `:half_up`, `:up` and `:down`, or (c) none; for increments, (i) one that divides the next coarser unit, counted from its start, years by any number from year 0, days and weeks by one, or (ii) the clock's units only.

* **Decision (2026-11-16, the user's).** Options 1, (a) and (i). `Tempo.round/3` and `Tempo.trunc/2` take a unit or a duration of one unit (`~o"PT15M"`, `~o"P3M"`, `~o"P5Y"`); `Tempo.round/3` takes `rounding: :nearest | :later | :earlier`, `:nearest` the default and as before.

* **State.** Built 2026-11-16 in `Tempo.Shift.trunc/2` and `round/3`, which take `{unit, increment}`; the API checks the increment (`ArgumentError` naming the ones allowed). In a named zone the multiples are readings of its clock: the next is stepped on the zone's clock without the zone and read there as `:compatible` reads one, so a two-hourly boundary on the night the clock goes back is 02:00, and one the clock skips is read after the change. `test/tempo/round_increment_test.exs`.

## 111. The units a difference is written in

* **Question.** How does a caller ask for the time between two values in hours, days or months together, and rebalance a duration in hand, as `PT1380M` to `PT23H`?

* **Context.** Found 2026-11-16 comparing Tempo with Jiff, whose `since` and `until` take a largest and a smallest unit. `Tempo.duration/2` counted in one unit, the finer of the two values' resolutions; `Tempo.Duration.canonical/2` rebalanced every chain to its top (`PT1500M` to `P1DT1H`, `P36D` to `P5W1D`). The options were (1) `:largest` and `:smallest`, or (2) a `:units` list; for what is below the smallest, (a) truncate, or (b) take `:rounding` now; for a duration in hand, (i) `:largest` on `canonical/2`, or (ii) a new `balance/2`.

* **Decision (2026-11-16, the user's).** Options 1, (a) and (i). With no options both functions are as they were.

* **State.** Built 2026-11-16. `Tempo.Measure.between/3` counts the calendar's units by stepping `Tempo.Shift.shift/3` from the start (a guess from each unit's average length, adjusted until one more would pass the end), in the start's zone, and the clock's as the elapsed time left, a fraction of a second kept to its precision; weeks only where `:largest` or `:smallest` is a week, as Temporal counts them; a calendar unit between values with no year is `:needs_a_year`. `canonical/2` stops each chain at `:largest`, and refuses one finer than a month for a duration with months. `test/tempo/difference_units_test.exs`.

## 112. A Gregorian year filter on a date of another calendar

* **Question.** date-holidays 4.0.1 writes Ethiopia's and Eritrea's feasts as Julian dates kept in some Gregorian years (`julian 01-06 in odd years`, `julian 08-29 every 4 years since 1901`). A rule of another calendar is a recurrence in that calendar's years (one expression, one calendar), so which years does such a filter count?

* **Context.** Asked 2026-12-17 for tempo_holidays' move to date-holidays 4.0.1, whose 3.38.0 rules for these feasts were Gregorian. `Tempo.DateRule.parse/2` brought a `since` and a `prior to` into the calendar's years and refused a year filter or a cadence on another calendar. The options were (A) count the calendar's years from the fixed offset at which the date falls in a Gregorian year, refusing a date whose Gregorian year moves, or (B) keep the Gregorian years as a second expression, the recurrence intersected with them, exact for any calendar but no longer a plain recurrence.

* **Decision (2026-12-17, the user's).** Option A.

* **State.** Built 2026-12-17 in `Tempo.Reader.DateRule.Expression`: for a Julian, Bangla or Islamic month and day with no step, the offset of the date's own year from the Gregorian year it falls in is checked in every year of the rule, years 1 to 9999 for an open end (1, as `Calendrical.Julian` has no year 0); where it is fixed, the ranges move by it and an even or odd filter flips for an odd offset. A date whose Gregorian year moves (`julian 12-25`, any Islamic date) is refused by name. A Persian date (each year found from its equinox, a hundred times slower to check), a Hebrew or lunisolar date, a stepped date and a leap-year filter keep the error that they are not read yet. All 45 Ethiopian and Eritrean fixture dates of date-holidays 4.0.1 match. `test/tempo/date_rule_test.exs`.

## 113. A set's metadata on its occurrences

* **Question.** A set's occurrences carried its metadata beneath their own when the set was held as a member of another set, and not when it was converted itself. `Tempo.Holidays.holiday(:US, "Christmas Day")` is the set of the day and its observed day, named in the set's metadata; converted on its own, 2027-12-24 carried only `%{substitute: true}`, where inside `holidays(:US)` it carried the name.

* **Context.** Found 2026-12-18 by the tempo_holidays session after `holiday/3` was changed to return a single match itself. The options were (A) a set's metadata beneath each occurrence's, however the set is reached, as a recurrence's is; (B) as it was; (C) tagging each member in tempo_holidays.

* **Decision (2026-12-18, the user's).** Option A, in Tempo.

* **State.** Built 2026-12-18 in `Tempo.Spans.placed/2` for a set, listed or read from a stream, with exclusions or without; the merge it made for a member set alone is gone. A set built with `Tempo.IntervalSet.new/2` and `:metadata` gives its members that metadata when converted, `Tempo.to_calendar/2` among them, and the iCal guide's imported events carry the calendar's properties (`name`, `prodid`, `scale`, `version`) beneath their own. `test/tempo/recurrence_set_test.exs` holds a set converted on its own and one held as a member.

## 114. A member dropped where another starts

* **Question.** date-holidays keeps one holiday per name and start, and tempo_holidays gives 98 same-name, same-day pairs across its fixtures where date-holidays gives one (New South Wales' Anzac Day as `04-25` and `04-25 and if saturday then next monday`, Malaysia's Chinese New Year, Spain's 2 January 2023). Should Tempo have a condition that drops an occurrence another member's gives, when it drops one, and may it wrap a member that is already conditional?

* **Context.** Asked 2026-12-18 by the tempo_holidays session for the user. `keep_when/2` and `move_when/2` already read the other members, by metadata or through an expression; in both, "falls on" is an overlap. The options for the match were (A) the same start, as date-holidays compares, or (B) an overlap, as the other two conditions read. A condition on a conditional member resolves the inner one against no other members, so an inner `:falls_on` map sees nothing; the options were (A) to document and refuse that, or (B) to resolve a nested condition against the outer set.

* **Decision (2026-12-18, the user's).** `Tempo.RecurrenceSet.drop_when/2`, the same start (A), and nesting documented and refused for a metadata map (A).

* **State.** Built 2026-12-18: `drop: [falls_on: what]` in `Tempo.Conditions`, `drop_when/2` in `Tempo.RecurrenceSet`. The three constructors raise `ArgumentError` for a member whose condition reads metadata. `test/tempo/recurrence_set_test.exs` holds the New South Wales case over 2028 and 2020, a set with conditional members as `:falls_on`, a condition wrapped, and the refusals; the holiday cookbook shows Anzac Day.

## 115. A span of one period is written as that period

* **Question.** `Tempo.to_interval(~o"2026Y12M25D")` is the span of the day and was written `2026Y12M25D/2026Y12M25D`, and an hour `2026Y6M15DT10H/T11H`; a user expects the shortest form, `2026Y12M25D`. How is a span of one period written?

* **Context.** Asked 2026-12-18 from tempo_holidays' materialised days. The options were writing it as the period (`plans/architecture-redesign.md` section 5 planned `inspect/1` so, never built); returning the value from `to_interval/2`, which revises the law that a value and its span are different expressions; the shortened end `2026Y12M25D/25D`; and a start and a duration, `2026Y12M25D/P1D`, which reads back as another form.

* **Decision (2026-12-18, the user's).** Print only, and in `inspect/1` only: it shows the period; `Tempo.to_iso8601/1` writes the span in full and `to_interval/2` returns it as before. What is shown reads back as the value, with the same extent but not `==` to the span. Narrowed from `to_iso8601/1` as well when tempo_sql was found to store `to_iso8601/1` text (`Tempo.SQL.Meta.encode_interval/1`), which would have read back a stored one-period span as a value.

* **State.** Built 2026-12-18: `Tempo.Writer.inspected/1`, which the `Inspect` implementation calls, shows a span as its start when its start is one the reader takes (`Tempo.Validate`) and its spans are that one span, as the whole expression and as a member of a set or an exclusion. A recurrence's interval is shown in full (`R/2023Y9M3D` is not a recurrence), as is a span over an hour the zone's clock skips (`T02/T04` on a spring change), a span whose ends are qualified differently, and any span longer than its start. `test/tempo/inspect_test.exs` holds each case.

## 116. A `:matching` option for `drop_when/2`

* **Question.** tempo_holidays asked (2026-12-18) for `drop_when/2` to drop an occurrence only where the one starting with it holds the same values under given metadata keys, so a substitute day is not dropped for a holiday's own day of its name, as date-holidays names it apart (Malaysia's Chinese New Year 2023, Kazakhstan's Nauryz 2026, Spain's `substitutes` entries; 28 conformance checks).

* **Decision (2026-12-18, the user's, on the contract tempo_holidays proposed).** `matching: [keys]`: the same start and the same value under each key, by `Map.take/2`, so a key neither holds is the same in both and a key held as `nil` is not the same as one absent. `[]` or no option drops wherever one starts, as in 2.9. The member's occurrences are compared with its own metadata and the `:metadata` given to `drop_when/2`; the occurrences of `:falls_on` with theirs. A `:matching` that is not a list raises an `ArgumentError`, as an option the function does not take does (decision 39).

* **State.** Built 2026-12-18: `Tempo.Conditions` judges a drop against the starts and the matched values of the occurrences it falls on, and merges a conditional member's metadata beneath each occurrence's before judging it. Tests in `test/tempo/recurrence_set_test.exs` cover Kazakhstan 2026, Malaysia 2023 and New South Wales 2020 and 2028.

## 117. The metadata of an observed day

* **Question.** tempo_holidays asked (2026-12-18) for `Tempo.DateRule.parse/2` to say what an observed day carries. Every observed day was `%{substitute: true}`; date-holidays marks one a substitute only where the day was moved and its entry is written `substitute: true`, naming the others as the holiday itself. With `drop_when/2`'s `matching: [:substitute]` (decision 116), Madrid's Community Day on 3 May 2021 and 2027 was still one day where date-holidays keeps two; 81 unflagged entries in 18 territories of date-holidays 4.0.1 have observed days.

* **Decision (2026-12-18, the user's).** `observed_metadata: map`, the metadata each observed day carries, `%{substitute: true}` by default; anything but a map is `{:error, %ArgumentError{}}`, as the reader's other options are. It applies to the observed days of the rule read, a `substitutes` rule's and a conditional rule's base among them. A `:replaced_by` entry takes no form of it: such an entry only takes weekdays from the date it stands in for, and its own observed days are those of the entry read as a rule of its own.

* **State.** Built 2026-12-18 in `Tempo.Reader.DateRule.Expression` (`role_metadata/3`), released in 2.10.0; tests in `test/tempo/date_rule_test.exs`.

## 118. A plural `:within` window

* **Question.** `Tempo.to_interval(~o"R/../P1Y/FL12M25DN", within: ~o"{2026..2030}Y")` was refused with `:unbounded`, naming the recurrence. A plural window placed a value with no year on each of its periods and bounded `complement/2`, but a recurrence with no end refused it in every function that takes `:within`, and a bounded recurrence or a dated set was given it unfiltered: `R5/2026-12-25/P1Y` within `{2026,2028}Y` gave all five occurrences. The documentation said `:within` is singular. Found by the user, 2026-12-18.

* **Decision (2026-12-18, the user's).** A plural window is accepted everywhere: it bounds a search by the stretch of its members, from its first member's start to its last member's end, and keeps what overlaps one of its members, those that meet or overlap joined. `{2026..2030}Y` is `2026/2030`; `{2026,2028}Y` gives Christmas 2026 and 2028. A window with no members or no end is refused at the public API (`Tempo.Options.check/3`) with a `Tempo.ConversionError` naming the window (`:empty_window`, `:unbounded_window`), never the expression it bounds.

* **State.** Built 2026-12-18: `Tempo.Spans.window_extent/1` gives a plural window's hull, `window_extents/1` its members' joined extents, and `windowed/2` and a set's `overlapping/3` keep what lies in one of them; a singular window takes the path it took. Tests in `test/tempo/within_test.exs`.


## 119. The first day of the week from a locale or territory

* **Question.** `Tempo.to_week_start/2` took only a day number, and `Tempo.day_of_week/2` only a day name or `:default`, so a caller who wanted weeks as a locale defines them called `Localize.Calendar.first_day_for_locale/1` and passed its answer on. Asked by tempo_holidays for "the first two consecutive holiday-free weeks in April 2027 in Australia, weeks as the locale defines them", 2026-12-19.

* **Decision (2026-12-19, the user's).** Both take `:territory` and `:locale`, `:territory` first, and a locale's `-u-fw-` and `-u-rg-` keys count. `to_week_start/2` also takes a day by name, and with neither option (`to_week_start/1`) takes the configured `:default_territory`'s weeks, and failing that the current locale's: the chain Tempo's other territory options follow. `day_of_week/2` with neither option keeps counting from the expression's own weeks, the number its `K` is written with, so nothing changes for a caller who gives none. A locale or territory that is none is `{:error, _}` from `to_week_start/2` and raised by `day_of_week/2`, whose answer is a bare day, as a day name that is none already was.

* **State.** Built 2026-12-19: `Tempo.Calendar.first_day/1` resolves the day, asking Localize for each. Tests in `test/tempo/week_start_test.exs` and `test/tempo/territory_test.exs`.

## 120. The members lying within another expression

* **Question.** `Tempo.members_overlapping/3` keeps the members of one expression that touch another and `Tempo.members_outside/3` those that touch none of it, but nothing kept the members lying wholly inside it, so "the weeks of April with no holiday in them" took a complement and then `members_outside/3`. Asked by tempo_holidays, 2026-12-19.

* **Decision (2026-12-19, the user's).** `Tempo.members_within/3` keeps the members of the first expression every instant of which is in the second, whole and with their metadata, as `within?/2` asks of two spans. The second is the time it covers: members that meet or overlap are one stretch, so a member may lie across two of them.

* **State.** Built 2026-12-19: `Tempo.Algebra.members_within/2`. Building it found that a member with no year crossing the year's end, placed as two pieces, was judged by each piece alone in `members_overlapping/3`, `members_outside/3` and `members_in_exactly_one/3`, so one overlapped only in January was missed; all four now judge a member by both pieces. Tests in `test/tempo/set_operations_test.exs`, held to `Tempo.Matrix.Sets.members_within/2`.

## 121. What a selection picks in a period it does not tile

* **Question.** `Tempo.select(~o"2027-04-01/2027-04-24", ~o"{1..-1}W")` gave the two whole weeks and left out the partial ones, while 26 to 30 April gave 26 to 30 April. tempo_holidays asked for one rule, 2026-12-19.

* **Decision (2026-12-19, the user's).** The rule stays, and is documented in `Tempo.select/3` and the selection guide: a value is picked where it lies wholly within a period, and a period lying within one value is itself picked where that value is. The second half is what makes a selection a filter of a finer period (an hour of a Monday, asked for Mondays). `Tempo.members_within/3` (decision 120) is the answer to "the weeks lying in the free time".

## 122. A selector counts in its own weeks

* **Question.** `Tempo.select(~o"2027-04[u-fw=sun]", ~o"1K")` gives the Mondays, though `Tempo.day_of_week/1` numbers Sunday 1 in that base. tempo_holidays read the day-of-week documentation as saying the selector should be read in the base's weeks, 2026-12-19.

* **Decision (2026-12-19, the user's).** A selector is an expression of its own calendar and means what it says there, as a set operation brings its second operand to the first's calendar without changing what it means: `~o"1K"` is Monday in any base, and `~o"1K[u-fw=sun]"` is Sunday. Reading an unsuffixed selector in the base's weeks was declined: it changes every existing selection, and `[u-fw=mon]` is stored as the default, so an unwritten Monday cannot be told from a deliberate one. `Tempo.select/3`, `Tempo.day_of_week/2`, `Tempo.to_week_start/2` (whose conversion keeps days, not labels) and the selection guide say so.

## 123. The sweep's proofs are deferred

* **Question.** Proving the set-operation sweep with Lynx (`plans/formal-verification.md`, pick 2) means proving facts about Elixir's `Enum.flat_map/2`, `Enum.group_by/2`, `Enum.sort_by/2` and `Enum.reduce/3`, which Lynx does not model and which call the sweep's closures through its dispatcher. A closure-free core sorting with `:lists.sort/1`, which Lynx models, would make the proofs about Tempo's code alone, at the cost of a library refactor. Asked 2026-12-19, starting S1.

* **Decision (2026-12-19, the user's).** Deferred: the sweep keeps its code and stays held by the exhaustive matrix and the generated property tests of `test/tempo/set_operations_test.exs`. Allen's laws (A1 to A4) stand. Revived by a reason to refactor the sweep anyway, or by Lynx modelling `Enum`.

## 124. A span of one period as an Elixir value

* **Question.** The day a recurrence falls on in 2027 is a span of one day, shown by `inspect/1` as `~o"2027Y11M25D"` (decision 115), but `Tempo.to_date/1` refused it with `:not_an_elixir_value` while the value it is shown as converts. Found writing a Thanksgiving example, 2026-12-19.

* **Decision (2026-12-19, the user's).** `Tempo.to_date/1`, `to_time/1`, `to_naive_datetime/1` and `to_datetime/1` take a span of exactly one period, of any resolution, as the value it is shown as. The test is `inspect/1`'s, moved from the writer to `Tempo.Spans.one_period/1` so the two cannot drift apart. `Tempo.to_elixir/1` is unchanged: a span of one day is the `Date.Range` of it (decision 12), and a span of one clock unit stays an error.

## 125. Workdays and holidays are two expressions

* **Question.** `Tempo.workdays/2` returns a `%Tempo.Workdays{}`: a territory, its weekdays, its weekend and, with `:except`, its days off. It is the one answer of the API that is neither a `%Tempo{}` nor a duration (law 1), it inspects as a raw struct, and it joins two facts that are separate: which days of the week are worked, and which dates are not. Can the workdays and the holidays be kept apart? Found writing an ANBIMA business-day example, 2026-12-21.

* **Context.** In 1.x `Tempo.workdays/1` returned the territory's weekdays as a day-of-week selector, and `Tempo.weekends/1` still returns its weekend so (`~o"{6,7}K"`). The struct came with `:except` (6a88525d, in 1.x) and 2.0 kept it for every call. Taking holidays out of weekdays is already set algebra: `Tempo.select(~o"2026-02", Tempo.workdays(:BR))` less Brazil's ANBIMA holidays by `Tempo.difference/2` is February's 18 business days, the answer the struct gives, and over 2026-01-02/2026-12-31 it is 249, as `Tempo.count_workdays/2` answers. What one difference cannot say is stepping: the next business day, or two after a date, where the period is not known ahead. The selection grammar's `:roll` rolls by the locale's weekdays alone and never took days off.

* **Options.** (a) Keep the struct and give it an `Inspect` implementation; it still is not a `%Tempo{}`, and a holiday set inside it still inspects as a struct. (b) Separate them: `Tempo.workdays/1` answers the weekdays as a selector, and holidays are given where they are used, by set difference or an `:except` option on the workday functions. (c) As (b), and `Tempo.select/3` also takes a set with exclusions as a selector, so `{weekdays,^holidays}` is one selector.

* **Decision (2026-12-21, the user's).** Option (b).

  1. `Tempo.workdays/1` (and `workdays!/1`) answers `{:ok, selector}`, the territory's weekdays as a day-of-week value numbered from Monday, as `Tempo.weekends/1` answers its weekend: `~o"{1..5}K"` for `:BR`, `~o"{1..4,7}K"` for `:SA`. A run of three or more days is built as a range, as those are written; the CLDR list as it comes would show `~o"{1,2,3,4,5}K"`. It takes no options; `:except` goes.

  2. Holidays are given where they are used. `Tempo.workday?/3`, `add_workdays/4`, `next_workday/3`, `previous_workday/3`, `nearest_workday/3`, `roll_to_workday/3` and `count_workdays/3` take `except: holidays`, a `t:Tempo.t/0` with spans, as `:except` is today. Their workdays argument is a territory, `nil`, or a day-of-week selector (one `workdays/1` answers, or one built, such as a four-day week `~o"{1..4}K"`); the weekend is the days of the week it leaves out. `Tempo.weekend?/2` takes the same.

  3. `Tempo.select/3` with workdays selects the weekdays; holidays come off with `Tempo.difference/2`. A base with no end selects to a stream, which no difference takes: the caller filters it with `Tempo.workday?(&1, :BR, except: holidays)`. The user chose the filter over a `:except` on `select/3` (2026-12-21).

  4. `Tempo.Workdays` becomes engine (`@moduledoc false`); its struct is internal, and `Tempo.Workdays.new/2` and `new!/2` leave the public API.

  5. The change is breaking and ships in 2.12.0, not a 3.0.0: the user's call, as Tempo has very few users yet. The CHANGELOG opens 2.12.0 with `### Breaking changes`.

  6. Downstream: tempo_holidays' NSW school terms (`lib/tempo/holidays/school_terms/nsw.ex`, the one `Tempo.workdays(:AU, except: public_holidays)`) and its user guide give the holidays where they step; Agenda only selects with `Tempo.workdays(:AU)` and is unchanged. In Tempo, `guides/holidays.md`, `guides/workdays-and-weekends.md`, `guides/selection.md`, `guides/enumeration-semantics.md` and `guides/migration.md` change with it.

* **State.** Built (2.12.0). A selection over a span with no end no longer stops where days off with no end begin, as the struct's did; a filtered stream walks on, so a caller bounds it.

## 126. A member a set operation leaves whole is as written

* **Question.** Every set operation answered a member it did not cut as that member's span: `Tempo.difference/2` of a selection's days less a holiday gave one-day spans, which `inspect/1` shows as days (decision 115) but which are not `==` to the days and write as `2027Y1M25D/2027Y1M25D`. The member-preserving companions (`union/3`, `members_outside/3` and the rest) did the same. How does a set operation answer a member it leaves whole? Found by tempo_holidays porting to decision 125, 2026-12-21: NSW development days came back as spans where 0.6.0 gave days.

* **Context.** The engine placed every value as an anonymous span (`Tempo.Placed`) and lost the value. Decision 105 already keeps a member no exclusion touches as written. The options were (1) every set operation hands back a member it leaves whole as written, only a member it cuts becoming spans; (2) only the member-preserving operations do, the instant-level ones answering spans; (3) as it was, callers converting with `Tempo.to_date/1`, which tempo_holidays declined as a helper around a library gap.

* **Decision (2026-12-21, the user's).** Option (1). Tests that assert what time an operation answers compare by time (`Tempo.equal?/2`, member by member where members matter); tests of this decision compare literally, as doctests do.

* **State.** Built. `Tempo.Placed` carries `written`, the value a span is the whole of, set by `Tempo.Spans.as_placed/1` and kept through `Placed.update_span/2`; `Tempo.Algebra.written/3` gives a result opened at a value's start and closed at its end, on the result's own calendar and zone, as that value with the result's metadata; the member-preserving operations and `union/3` give `Placed.member/1`. A written span left whole stays a span. `test/tempo/set_operations_test.exs` holds it, and fails with either path switched off.

## 127. The holidays-in-workdays call is deprecated, not removed

* **Question.** Decision 125 removed `Tempo.workdays/2`. Published tempo_holidays 0.6.0 requires `ex_tempo ~> 2.10` and calls `Tempo.workdays(:AU, except: holidays)`, and hex will not take a tempo_holidays that requires `~> 2.12` until Tempo 2.12 is published, so a fresh install would break in between. How does 2.12.0 treat the old call?

* **Context.** The options were (1) keep `workdays/2` and `workdays!/2` deprecated, answering the old struct, which the workday functions and `select/3` still take; (2) remove them and retire 0.6.0; (3) call the release 3.0.0.

* **Decision (2026-12-21, the user's).** Option (1), replacing point 4 and the breaking part of point 5 of decision 125: 2.12.0 breaks nothing.

* **State.** Built. `Tempo.workdays/2` and `workdays!/2` carry `@deprecated`, answer `%Tempo.Workdays{}`, and check their options; `Tempo.Select` keeps the struct as a selector, its days off taken out and an endless selection ended where days off with no end begin (`Tempo.Workdays.off_from/1`). `test/tempo/workdays_test.exs` holds what 2.11 wrote. Removal waits for a major release.

## 128. A conditional member is shown as the call that builds it

* **Question.** A conditional member (`Tempo.RecurrenceSet.keep_when/2`, `move_when/2`, `drop_when/2`) and a rule read in another calendar have no ISO 8601 text, so `inspect/1` showed them, and any set holding one, as the raw struct. A holiday set with Carnival in it printed as forty lines of struct. How is one shown?

* **Context.** Elixir shows a value with no literal as the call that builds it: `MapSet.new([1, 2])`. The options were (1) the call; (2) a `#Tempo<…>` form, which does not read back; (3) the struct, as before.

* **Decision (2026-12-21, the user's request; the form Claude's).** Option (1): `Tempo.RecurrenceSet.drop_when(~o"…", falls_on: ~o"…", matching: [:substitute])`, `Tempo.to_calendar!(~o"…", Calendrical.Hebrew)`, and a set holding one as `Tempo.RecurrenceSet.new!([…], except: […])`. Evaluated, each is the value shown. Metadata is not shown, as for every `~o` value. A set made unwritable another way, by hand, is still its struct.

* **State.** Built in `lib/tempo/protocol/inspect.ex`; `test/tempo/inspect_test.exs` holds each form and reads it back.

## 129. A value with a list, cut by a set operation, is that value narrowed

* **Question.** `Tempo.difference(~o"{1..7}K", ~o"{5,6}K")` gave five values, `~o"{1K,2K,3K,4K,7K}"`, where `Tempo.workdays(:SA)` gives one, `~o"{1..4,7}K"`: equal in time, not `==`. A set operation reads a value with a list as its entries, and decision 126 hands each back whole. What does an operation answer when it keeps some entries of one such value?

* **Context.** A span an operation cuts is handed back with its ends moved. The options were (1) the value with its list narrowed to the entries kept, when every member of the answer is a whole entry of one operand's value with a list; (2) the entries one by one, as before.

* **Decision (2026-12-21, the user's).** Option (1), for every bounded set operation and either operand. Every entry kept is the value as written; some kept are written with runs of three or more as a range, as `workdays/1` writes its days (`Tempo.Unit.runs/1`, now shared). An answer holding a piece of an entry, or a member of no one such value, is a set as before, and so is one whose members carry different metadata.

* **Found with it.** A result opened by two members at one position, the year and January in `intersection(~o"2026", ~o"2026Y{1,3}M")`, was judged whole by one edge only and written `2026Y/1M`; every edge opening and closing a result is now kept (`openers`, `closers`), so January is January (decision 126 made whole).

* **State.** Built: `Tempo.Algebra.narrowed/2`, applied to each bounded answer in `Tempo`. `test/tempo/set_operations_test.exs` holds it, and fails with either change taken out.

## 130. The two ends of a cut span are written to one resolution

* **Question.** Each end of a span a set operation or a window cuts was written at the resolution of the operand end standing there, so January less the 15th was `{2026Y1M/14D,2026Y1M16D/2026Y1M}`: January through the 14th, the 16th through January. The same time, but not as anyone would say it. How are the two ends of a cut span written?

* **Context.** Decision 105 already writes a piece an exclusion cuts to the finer of the member's resolution and the exclusion's. The options were (1) both ends at one shape: the coarser of the two operand ends' shapes where both positions read back in it, else the finer; (2) always the finer; (3) each end as its operand's, as before. Option 2 wrote an hour slot whose end came from a minute operand as `T15H0M/T16H0M`, where option 1 keeps it the hour `T15H` (decision 115).

* **Decision (2026-12-21; the user chose one resolution, Claude the coarser-first refinement, for the user's review).** Option 1, for every span an operation makes and every span or open end a window cuts. Each end keeps its own model, its shift and calendar, and takes the one shape. Two shapes on different axes, a month and a week, meet at the day, with any clock units either has. A clock end stays a boundary (law 9), so the day less noon to one is `{2026Y6M15DT0H/T12H,2026Y6M15DT13H/16DT0H}`. A span written by the caller and handed back whole, converted to a calendar or moved to a zone keeps its ends as written.

* **State.** Built: `Tempo.Spans.written_evenly/4`, used by `Tempo.Algebra` for a result's ends and by the window cut and open-end placing in `Tempo.Spans`. `test/tempo/set_operations_test.exs` ("a span an operation cuts") holds it, and fails with it taken out.

## 131. A unit argument that is no unit is an ArgumentError everywhere

* **Question.** Decision 39 made a non-unit given to `trunc/2`, `round/2` or `at_resolution/2` an `ArgumentError`. `extend/2`, `walk/3` and `count/3` did not check, so `Tempo.extend(~o"2026-06-15", ~o"P2D")` answered `:no_finer_unit` for a value extended to the second, naming neither the argument nor the mistake.

* **Decision (2026-12-21, the user's).** They check as the others do: a `unit` that is no unit (`:bogus`, `"day"`, a duration) is `{:error, %ArgumentError{}}` naming it. A unit a span cannot step through (`:season`) keeps its `Tempo.ConversionError` with reason `{:no_walk, unit}`.

* **State.** Built; tested in `shift_test.exs`, `walk_test.exs` and `count_test.exs`. With it, the bang forms of `count/3`, `day_start/1` and the workday functions were added for pipelines (`Tempo.count!/2` ends one), each at every arity its function has.

## 132. A year or a month is said as itself

* **Question.** `Tempo.to_string/2` showed a value written coarser than a day as the unit below it: `~o"2026-06"` was "Jun 1 – 30, 2026" and `~o"2026"` "Jan – Dec 2026", while the span of one period `Tempo.to_interval/1` makes of each was "Jun 2026" and "2026". How is a year or a month said?

* **Context.** CLDR has formats for a year and for a year and month (`y`, `yMMM`, `yMMMM`), and Localize takes a date with no day. It numbers weeks by the locale's rules: en-US calls ISO week 53 of 2026 "week 1 of 2027". It numbers quarters by the month, which need not be the quarter of a calendar of thirteen months.

* **Decision (2026-12-21, the user's; the units shown for a quarter, a week, a season, a decade and a century, and the finer-field fallback, Claude's, for the user's review).** A year, a month and a day are said as themselves. A quarter is its months ("Apr – Jun 2026"; superseded by decision 135), a decade or a century its years, a week or a season its days. A format asking for a field the value lacks (`:yMMMd` for a month) shows the finer units it covers, as before; one asking for a field no date unit gives (`:Hm`) is Localize's error. `Tempo.explain/1` says a value through the same words.

* **State.** Built: `shown_unit/1` and `or_finer/2` in `Tempo.Format`. `test/tempo/format_test.exs` and `test/tempo/words_test.exs` (in four locales and four formats) hold it.

## 133. A value with no year and a list is the locale's list of its entries

* **Question.** `Tempo.to_string(~o"{1..5}K")` was `:needs_a_year`, and so was every value with no year and a list (`~o"{6,8}M"`) and every set of them (`~o"{1K,3K}"`); a day of the week alone (`~o"1K"`) was a Localize error. How are they said?

* **Context.** Localize wrote no day of the week without a whole date. It now does (1.14.4, unreleased): `%{day_of_week: 1}` is "Mon", two of them an interval through the locale's pattern ("Mon – Fri"), and one with a time "Mon, 9 AM".

* **Decision (2026-12-21; the user asked for the selector and for Localize to be fixed first, the shape is Claude's, for the user's review).** A value with no year and a list in its finest date unit is the locale's list (`Localize.List`) of its entries, a run of three or more as the interval of its ends, as `inspect` writes runs (decision 129): `~o"{1..4,7}K"` is "Mon – Thu and Sun". A run of a coarser unit is no span (`~o"{1..3}KT9H"` is three readings, not Monday 9 AM to Wednesday 9 AM), nor is a run of clock readings, so those entries are listed one by one, as is any other expression of several with no year (`~o"{T9H,T17H}"`, "9 AM and 5 PM"). A mask with no year stays `:needs_a_year`: it is some one of its values, which a list does not say.

* **State.** Built: `cyclic_list/3` and `listed_entries/1` in `Tempo.Format`, against Localize on a path dependency until 1.14.4 is released. `test/tempo/format_test.exs` holds it.

## 134. Values alike in all but one unit, answered by a set operation, are one value

* **Question.** A set operation answered members that differ in one unit as a set of values: the union of January and March of 2026 was `~o"{2026Y1M,2026Y3M}"`, equal in time to `~o"2026Y{1,3}M"` but not `==` to it. Decision 129 kept the list form only where an operand held it.

* **Context.** Proposal 2 of the expressiveness review (2026-12-21). The options were (1) one value with a list in the unit they differ in, for the set operations; (2) the same for `Tempo.IntervalSet.new/2` too; (3) sets, as before.

* **Decision (2026-12-21, the user's: "build proposal 2 for set operations").** Option 1, for every set operation that narrows (decision 129): the union, the intersection, the difference, the symmetric difference, the complement and the four `members_*` functions. Two or more plain values, alike in their units' keys, calendar, zone, shift, qualifications and metadata, differing in one unit whose numbers rise in the members' order, are the first with that unit's list, runs of three or more as ranges (`Tempo.Unit.runs/1`). Anything else stays a set; a set the caller builds is as built. Decision 126's example, a selection's weekdays less a holiday, is now `~o"2027Y1M{25,27..29}D"`.

* **State.** Built: `gathered/1` in `Tempo.Algebra.narrowed/2`. `test/tempo/set_operations_test.exs` holds it.

## 135. A quarter is said by its number, and a yearless week needs a year

* **Question.** `Tempo.to_string(~o"1q")` was `:needs_a_year` and `Tempo.to_string(~o"1W")` Localize's own error; the user asked for both. The survey also found that the week was left out of `~o"6M2W"` ("Jun"), `~o"6M2W3K"` ("Wed, Jun") and `~o"1W3K"` ("Wed").

* **Context.** Decision 132 said a quarter as its months because Localize worked a quarter out from a month. Localize now takes one held without a month (1.14.4, unreleased): "Q1", "1st quarter", "Q1 2026". CLDR has no interval formats for quarters, so two are "Q1 2026 – Q3 2026", and no format for a quarter with an era. It has no words for a week or a day of the year alone, and numbers weeks by the locale's rules.

* **Decision (2026-12-22, the user's).** A quarter is its number, with a year or without, in place of decision 132's months. A value with no year holding a week or a day of the year is `:needs_a_year`, never Localize's error and never said without that unit.

* **Claude's, for the user's review.** A span whose finer end is a quarter is said in quarters. A quarter before the year 1 is still its months. A quarter with no year beside another unit (`~o"33MT9H"`), and a yearless span whose ends are of different units (`~o"1K/2M"`), are `:needs_a_year`. A span in a format asking for a finer field shows the finer units, as a value does.

* **State.** Built: `worded?/1`, `said_whole?/1` and `end_unit/1` in `Tempo.Format`, against Localize on a path dependency until 1.14.4 is released. `test/tempo/format_test.exs` holds it.

## 136. A unit after a quarter is counted within it

* **Question.** `Tempo.to_string(~o"2026Y33M2M")` never returned, `~o"2026Y34M1M"` was an empty set, and `~o"2026Y34M15D"` an error. What is a month, a week or a day written after a quarter?

* **Context.** ISO 8601-2 settles it: §5.3 Example 4 makes `2018-34` equivalent to `2018-2G3MU`, and §5.4.2 counts the units after a group within it (Example 7, `2018Y2G3MU50D`, the 50th day of the second quarter). Tempo did so for a group but had a path of its own for a quarter, which took the calendar's numbers. The reader held a day in either to 31.

* **Decision (2026-12-22, from the standard).** As its group: `~o"2026Y34M1M"` is April, `~o"2026Y34M50D"` the 20th of May, `~o"2026Y34M1W"` the first week whole in the quarter. A number the quarter or the group does not hold is refused as it is read or built.

* **Claude's, for the user's review.** A clock time after a quarter, or after a group of days or longer, is that time on each of its days, as after a month (`~o"2026Y34MT9H"`); it was `:several` for a group. Hours in a group of hours count from zero, as the engine already held, so `~o"2018Y20GT12HU3H"` is 15:00. A month end after a start written to a quarter stays the year's (`~o"2026Y34M/6M"` ends in June), and after a month of the quarter is the quarter's (`~o"2026Y34M1M/3M"`).

* **Not done.** A unit after a season (`~o"2026Y25M2D"`) is still a `:season` error, and a day after a group of years (`~o"201J2G5YU3DT10H0S"`, §5.4.2 Example 8) selects nothing.

* **State.** Built: `within_group/3`, `weeks_of_quarter/2` and `gap/3` in `Tempo.Expand`, `counted_bounds/4` in `Tempo.Validate`, `ordered/1` and `inherited/2` in `Tempo.Unit`. `Tempo.Format` refuses an expression that is a member of itself, so none can loop. `test/tempo/sub_year_groupings_test.exs` holds it.

## 137. A whole year or month is counted by its calendar

* **Question.** `Tempo.count(~o"2026", :day)` stepped the year's 365 days to count them. Should Tempo have `days_in_year` and `months_in_year`, or should `Tempo.count/2` ask Calendrical?

* **Decision (2026-12-22, the user's).** `Tempo.count/2` asks. A value of a year alone is counted in months and days, and one of a year and a month in days, by `days_in_year/1`, `months_in_year/1` and `days_in_month/2`. No function is added.

* **Where the calendar's answer is not the count, the value is walked as before.** `months_in_year/1` is the number of the year's last month, so England's 1751, which began on 25 March, answers 12 and has 10: it is taken only where every month up to it has a first day. A month is asked only where its first day is a date, since `Calendrical.Julian` gives months to a year 0 it does not have. The days of a value in a named zone are walked, since Samoa's clock left out the 30th of December 2011.

* **Measured.** `Calendar.ISO`: the days of a year 16.5 to 0.16 µs, its months 4.8 to 0.64 µs, the days of a month 2.1 to 0.2 µs. Hebrew: the days of a year 47 to 1.4 µs.

* **State.** Built: `count_in_year/3` and `count_in_month/3` in `Tempo.Calendar`, `by_calendar/2` in `Tempo.Children`. `test/tempo/count_test.exs` holds each calendar of the census to what `Tempo.walk/3` steps.

## 138. A part counted in a quarter or a group is read as the calendar's

* **Question.** `~o"2026Y34M1M"` is April (decision 136), and `Tempo.month/1` answered 1 and `Tempo.days_in_month/1` January's 31. `Tempo.to_date(~o"2026Y34M1M15D")`, which reads those parts, was the 15th of January.

* **Decision (2026-12-22, the user's, for `month/1` and `days_in_month/1`).** A month counted in a quarter or a group is the calendar's month: 4, of 30 days.

* **Claude's, for the user's review.** The same is so of a day (`~o"2026Y34M50D"` is day 20 of month 5) and a week (`~o"2026Y34M1W"` is week 15), and of an hour or a minute in a group of the clock's (`~o"T3GT8HU0H"` is hour 16), since one rule read them all. With no year to place it (`~o"34M1M"`) such a part is `nil`. A week of a month (`~o"2026Y6M1W"`) is still 1, as written.

* **Not done.** `Tempo.new/1` refuses a week beside a group of months, as it does one beside a month, though both are read from text.

* **State.** Built: `held/3`, `counted/3` and `counts?/2` in `Tempo.Parts`, which `Tempo.Interop` reads its clock units through as well as its dates. A group's size was also dropped as an annotation there, so a day in a group had no month. `test/tempo/parts_test.exs` and `interop_test.exs` hold it.

## 139. An `UNTIL` is the last moment an occurrence may start in

* **Question.** `Tempo.RRule.to_string/1` wrote an `UNTIL` from the end's units as they stood: a week date gave `UNTIL=2026`, `~o"2026-06"` `UNTIL=202606`, `~o"2026Y34M1M15D"` the 15th of January, a Hebrew end a date in the Gregorian year 5786, and `T09` no minutes or seconds.

* **Context.** RFC 5545 §3.3.10 bounds a rule inclusively, and an `UNTIL` MUST be of its `DTSTART`'s type: a date, a date with local time, or one with UTC time where the start is in a zone or at UTC.

* **Decision (2026-12-22, the user's to fix; the shape Claude's, for review).** The `UNTIL` is the position the recurrence's own walk ends at, written in the Gregorian calendar. A start that is a date has a date. A start with a time of day, or a rule with one in its cadence or its parts, has a date with a time to the second, in UTC where the start is in a zone or at a shift: an end written to a date is that day's last second.

* **What no `UNTIL` can say is an error.** An end before the year 0 or past 9999 is `{:no_rrule, {:until, until}}`, one with no year `:needs_a_year`, and one that names several days the error its extent has.

* **Found.** An end written to a date beside a start at a shift was walked as a day of UTC (decision 140).

* **State.** Built: `typed/5`, `last_moment/1` and `until_part/4` in `Tempo.RRule`. `test/tempo/rrule_test.exs` holds it.

## 140. A recurrence's end takes its start's time shift

* **Question.** `~o"R/2026-01-01T00:30+02:00/P1D/2026-01-05"` held six days: its end had no shift, so the 5th was the 5th at UTC, which ends at 02:00 on the 6th where the recurrence starts. From 23:30 at `-05:00` it held four.

* **Decision (2026-12-22, the user's).** An end written with no time shift takes its start's, as an interval's end does (ISO 8601-1 §5.5.1). It is so of an end read from text, of `Tempo.every/2`'s `:until` and of an `UNTIL` read from an RRULE. An end with its own shift keeps it, and in a named zone the zone gives each its offset. A domain's end takes the shift its members have.

* **It is written.** The recurrence is written with the shift on its end (`R/2026Y1M1DT0H30MZ2H0M/P1D/2026Y1M5DZ2H0M`), as an interval is. Text stored without it reads as ending on the start's day.

* **Not done.** A floating start with an end at a shift (`~o"R/2026-01-01T09/P1D/2026-01-05T09Z"`) is accepted, where an interval of the two is a `Tempo.FrameError`.

* **State.** Built: `carried_bound/2` in `Tempo.Build`, used by the reader and by `bound_in_frame/2`. `test/tempo/recurrence_end_test.exs` holds it.

## 141. A value with no year is walked and counted through its days

* **Question.** `Tempo.count(~o"10M", :hour)` was 24, reported by the user on 2026-12-22. The walk of a value on a cycle took its children to be the unit asked for, however far down that was, so October by the hour was `10MT0H` to `10MT23H`, `10M15D` by the day was 31 values such as `10M15D1D`, and every count of minutes or seconds was 60.

* **Decision (2026-12-22, Claude's, for the user's review).** Such a value is walked down through its days, and each day by its clock. At a unit it is written to it is itself, or the coarser value it lies in (`10M15D` by the month is `10M`), as a value with a year is. What its year decides is `:needs_a_year` at every unit below: February has no count of days, so none of hours. A week with no year is refused as `Enum` refuses it.

* **Kept.** A day of the week or of the year at `:day` (`~o"6K"`), and a span with no year below its own unit (`~o"10M/11M"` by the day), are `:needs_a_year` errors as they were.

* **State.** Built: `cycle_days/3` in `Tempo.Children`. The clock units are counted from each day's extent, without their values.

## 142. A repeat of two ends as an RRULE

* **Question.** `Tempo.RRule.to_string/1` raised a `FunctionClauseError` for a recurrence whose first repeat was not a start and a duration: two ends (`R/2026-01-01T09/2026-01-01T10`), an open end, or a duration and an end. It raised an `ArithmeticError` for a range of weekdays (`L{1..5}KN`).

* **Decision (2026-12-22, the user asked, the shape Claude's for review).** A repeat of two ends is written as what it steps by, its length, in the coarsest clock unit that holds it, where a rule has the same starts: the step is no finer than the unit the start is written to, and one that selects is exactly one unit long. Otherwise it is `{:no_rrule, :two_ends}`. A recurrence counted back from its end is `{:no_rrule, :counted_back}`, and one with an open end is `:open`, as it is when walked. A range of weekdays is each of its days.

* **Found with it, and fixed.** The length of a first repeat was cut to whole seconds, so one shorter than a second stepped by nothing and `Tempo.members/1` never returned. It is exact.

* **Found.** A written duration finer than its start was exported though its starts are not the rule's (decision 143).

* **State.** Built: `rule_step/4` in `Tempo.RRule`, over `Tempo.Recurrence.step/1`.

## 143. A step that is no whole number of its start's unit has no RRULE

* **Question.** `R3/2026-01-01T09/PT90M` starts at 9, 10 and 12, since an occurrence is written to the unit its start is, and was written `FREQ=MINUTELY;INTERVAL=90;COUNT=3`, which from 9:00 starts at 9:00, 10:30 and 12:00.

* **Decision (2026-12-22, the user's).** It is an error, `{:no_rrule, {:start, unit}}`. The test is that the step is a whole number of the start's unit, not that it is coarser: 60 minutes from `T09` is a rule, 24 hours from a date is one but in a named zone, whose days are not all 24 hours, and a month from a week is none. A recurrence that selects is as it was, since its periods are aligned to the step.

* **How it was checked.** Every start of 21 against every step of 18, each rule read back from the exact start RFC 5545 has and its occurrences compared: what is refused is what differed.

* **Found.** A rule of years, months or weeks that names only a time of day selects it on every day, and was written as once a year, a month or a week (decision 145).

* **State.** Built: `whole_step?/3` in `Tempo.RRule`, which a repeat of two ends (decision 142) asks too.

## 144. A rule that steps by less than its start's unit begins in the first step of it

* **Question.** `Tempo.members/1` of `R5/2026-01-05/PT1H/FLT10HN`, `R5/2026-01/P1D/FL1KN` and `R5/T09/PT24H` never returned.

* **Decision (2026-12-22, the user asked for the fix; the form Claude's, for review).** A start wider than the step begins in the first step it holds, as one finer is truncated to its step: each period was written to the start's unit, so every hour of a day was its first. On a cycle each step is an occurrence, though it lands where the last did: nine o'clock a day on is nine o'clock again.

* **Found with it, and changed.** An hourly rule that names a day gave the day once, and is each of its hours (`R/2026-01-05T09/PT1H/FL1KN`), as it was where the start had minutes. A rule of several units passed over a month or a day that began between two of its steps: every second day of June from 5 January left June 2026 out.

* **Found.** An hourly rule of a day of the year from a start with minutes gave the first hour of the day alone (decision 146).

* **State.** Built: `first_period_of/2`, `each_landing/2`, `no_wider/3` and `runs_past?/3` in `Tempo.Recurrence`.

## 145. An RRULE names what a selection leaves out

* **Question.** `R/2026-01-05/P1Y/FLT10HN` is every day at ten, since a selection is made in the whole of its period. It was written `FREQ=YEARLY;BYHOUR=10`, which RFC 5545 §3.3.10 reads with the day and month of its start: once a year.

* **Decision (2026-12-22, the user asked for the fix; the form Claude's, for review).** `Tempo.RRule.to_string/1` names it. A time of day with no day is on every weekday (`BYDAY=MO,TU,WE,TH,FR,SA,SU`), which keeps the frequency, its interval and its positions; a minute with no hour is an error, since an occurrence of it is the minute of every hour. Where no rule can name it the error is `{:no_rrule, {:unnamed, unit}}`. A rule read with no start is written as it was read.

* **How it was checked.** Six starts, nine steps and 32 selections, each rule read by python-dateutil from the exact start and compared with Tempo's occurrences. What differs is the one case found in decision 144, and `BYWEEKNO` with no weekday, which dateutil reads as all seven days and RFC 5545 as the start's.

* **Found.** `Tempo.select/2` gives the 24 half-hours of a day for `T30M`, where a daily recurrence gave one occurrence that was all of them. Decision 146 makes them 24, so an unnamed hour or minute is written as every one rather than refused.

* **State.** Built: `day_named/4` and `times_named/3` in `Tempo.RRule`.

## 146. An hour or a minute left out of a selection is each of them

* **Question.** `R/2026-01-05/P1D/FLT30MN` was one occurrence a day that was 24 values, where `Tempo.select/2` of `T30M` in a day gives 24. `R/2026-01-05T09:15:30/PT1H/FL40ON` gave the first hour of its day alone, for the same reason: a day and a minute with no hour between.

* **Decision (2026-12-22, the user asked for the fix; the form Claude's, for review).** An hour or a minute left out between two parts that are named is each of the period's, and each is an occurrence: a count and a position count them. An RRULE names them all (`BYHOUR=0,…,23`), and `:unnamed` is left for a day.

* **What it asked of the reader.** An RRULE leaves out a time that is its start's (RFC 5545 §3.3.10). `Tempo.RRule.parse/2` took it for a daily rule alone, so `FREQ=MONTHLY;BYMONTHDAY=20;BYMINUTE=30` from nine was at 00:30. It takes the hour and the minute at every frequency, and midnight from a date.

* **Found with it, and changed.** A weekday a week takes from its start was written after the time of day, which was then lost (`P1Y/FL10WT10HN`). A selection of over 10,000 values in one period was cut to that many without a word; it is whole, and `Tempo.members/2` has its own named limit.

* **How it was checked.** 2,208 RRULEs RFC 5545 allows, from three starts, read by `parse/2` and by python-dateutil: 588 differed, and 6 do, each a rule with no parts from a start wider than its step, whose occurrences are written to the start's unit (decision 143). The exports of decision 145 were compared again.

* **By the standard.** A selection rule for minutes is a set of minutes within an hour (ISO 8601-2 §12), and takes no zero for an hour it leaves out: §7.10 has that of a written date and time.

* **Found, not changed.** The written value is by §7.10 half past midnight (`2018Y8M8DT30M`, its example), and Tempo reads it as the minute of every hour. Changed since, in decision 148, as the 6 rules are in decision 147.

* **State.** Built: `every_time/3` in `Tempo.Select`, `clock_of_day/1` in `Tempo.Matcher`, `with_times_of_start/2` and `times_named/3` in `Tempo.RRule`, and `no_finer_than_period/2` in `Tempo.Recurrence`, which leaves out of the look-ahead what every period holds.

## 147. An RRULE that steps by less than its start's unit begins in the first of its steps

* **Question.** `FREQ=HOURLY` from `2026-01-05` gave a day at each step, 5, 6 and 7 January: an occurrence is written to its start's unit, so 01:00 was written as the day again. `Tempo.RRule.to_string/1` refuses such a recurrence (decision 143).

* **Decision (2026-12-22, the user asked for the fix; the form Claude's, for review).** `Tempo.RRule.parse/2` writes the start to the unit the rule steps by: an hourly rule from a date begins at `T00`, a daily one from a month on its first day, and a weekly one from a month or a year, or a monthly or yearly one from a week, on the first day of it. A step that is a whole number of the start's unit keeps the start as given (`FREQ=HOURLY;INTERVAL=24` from a date), and a rule with parts was right already.

* **Why.** An RRULE counts from an exact start (RFC 5545 §3.8.5.3), and a date given for one begins at midnight. Refusing it was the alternative; a caller who gives a date for an hourly rule has said enough to answer.

* **Found with it, and changed.** A rule with a `:duration` opens a window from what it selects. An hourly one that selected nothing, or only a day or a month, opened it from the day, so `FREQ=HOURLY;BYDAY=MO` with half an hour's length was once a Monday. It is opened from the hour, in the written form too (`R/2026-01-05T09/PT1H/FLL1KN/PT30MN`).

* **How it was checked.** The 2,208 rules of decision 146 against python-dateutil: none differ, where 6 did. 58 are rules dateutil finds empty and 22 take Tempo over 2.5 s, as before. 288 rules start at the same moments with a duration as with none, where 35 of them did not.

* **State.** Built: `first_step/3` in `Tempo.RRule`, `picked_in/4` and `inherited_units/3` in `Tempo.Recurrence`.

## 148. An hour or a minute left out of a value is zero

* **Question.** `2018Y8M8DT30M` was half past every hour of the day, 24 values. ISO 8601-2 §7.10 has a component left out above the lowest written be zero where it can be, and its examples are `2018Y8M8DT30M0SZ`, 00:30:00, and `1985Y4M15DT15H10S`, 15:00:10.

* **Decision (2026-12-22, the user asked for the fix; the form Claude's, for review).** The reader and `Tempo.new/1` put the zero in the value, so `~o"2018Y8M8DT30M"` is `~o"2018Y8M8DT0H30M"`, `==` to `~o"2018-08-08T00:30"`. A list, a mask or a count from the end in the minute is of that hour (`T{0,30}M` is 00:00 and 00:30). A mark on the whole value is on the zero, and a mark on one unit is not.

* **What is not filled.** An end of an interval takes its start's hour first (§7.14.2: `T9H15M/T30M` ends at 09:30). A selection's minute is of each hour (decision 146). A group of minutes is counted in the day (`T20GT30MU`). A month, a week or a day has no zero, and is left out as written.

* **A minute with nothing coarser written is as written.** `T30M` alone is by the letter of §7.10 00:30. `Tempo.select/2` takes it as the half hour of whatever it is asked of, and the cookbook's `Tempo.select(hour, ~o"T-1M")` is the last minute of any hour, so it is kept; placed on a day with `Tempo.on/2` it is 00:30.

* **State.** Built: `Tempo.Unit.zeros_filled/1` and `Tempo.Build.zeros_filled/1`, which the reader, `Tempo.new/1` and `Tempo.Build.unspecifying/2` share.

## 149. A repeat rule's frequency is the cadence, and the interval before it the length

* **Question.** `R/2018Y1M1D/P1D/F3M` was read as every day: the reader took the cadence from the interval and set the `F3M` aside, and the writer had none to write. ISO 8601-2 §13.4.2 has `F3M` say how often the interval repeats, and the interval say when the first occurrence starts and how long each is.

* **Decision (2026-12-22, the user asked for the fix; the form Claude's, for review).** Read as the standard has it. The expression is the one `Tempo.RRule.parse/2` makes of a rule with a `:duration`: the cadence, and a selection that opens a window of the length. The length of an interval of two ends is the exact one (decision 142), and an interval written as a length and its end starts that long before it.

* **With no selection** an occurrence keeps its start's place in each repeat (§13.6.3): the day of the month in a rule of months, the weekday in one of weeks. It is written as the standard writes it, `R/2018Y1M1D/P1D/F3M`. With one it is written as a rule with a length already was, `R/2018Y8M8D/P1Y/FLL{3,8}M8DN/P1DN` for `R/2018-08-08/P1D/F1YL{3,8}M8DN`; the two read to one expression.

* **What changes.** `R/2018-01-01/P1Y/F1YL7M4DN` is a year from each 4 July, since its interval is a year; `P1D/F1YL7M4DN` is the day. A rule with no frequency (`P1Y/FL7M4DN`) is Tempo's own form, repeats by its interval and is as it was.

* **Written.** A unit of the clock follows a `T` (`FT15M`, `FT1H`), as in a duration, so that a minute is not a month. `F1H` and `F30S` are read too.

* **Built.** `Tempo.every/2` takes `select: [selection: [], window: length]`, and `Tempo.Builder.lasting/2` a recurrence with a start that selects nothing. With no start it is still an error.

* **How it was checked.** The examples of §13.5, §13.6.1, §13.6.2 and §13.6.3, as tests, save Example 1 of §13.6.3: it calls `1K` Sunday, where ISO 8601-1 has Monday, and gives the standard's dates with `7K`. Two of its own lists skip an occurrence or misprint a month (§13.6.1, Examples 2 and 3).

* **State.** Built: `repeated/1` in `Tempo.Reader`, `first_occurrence/1` and `place_of_start/2` in `Tempo.Recurrence`, `Tempo.Build.lasting/2`.

## 150. An interval keeps its length where its start is written to a wider unit

* **Question.** Found with decision 149. `Tempo.to_interval(~o"2018-01/P1D")` was the whole of January, and `~o"2018/P2M"` the whole of 2018: the end a duration gives was written to the start's unit, which cannot say it. The interval's own extent was right, so `Tempo.relation/2` and `Tempo.to_interval/2` disagreed.

* **Decision (2026-12-22, Claude's, for review).** The end is written to the start's unit where that names it (`2018-01/P31D` is January), else to the month where that does, else to the day: `~o"2018Y1M/1D"`. A week's end is a day of a week.

* **How it was checked.** 672 intervals, 21 starts by 16 lengths, each both ways: 205 changed their extent when resolved, and one does, `PT24H/T09`, a whole turn of a day with no date. None that kept its extent is lost.

* **State.** Built: `duration_end/5` in `Tempo.Spans`.

## 151. The end of an interval with no year is the first reading of it after the start

* **Question.** The user asked for `PT24H/T09` to be fixed, which had been reported as empty. It was not: `T9H/T9H` on its own is once round the clock, 24 hours. The intervals that were wrong were beside it. Placed by a `:within` window, `T09/T09` was empty, `T23/T24` was 25 hours, and `T00/T24` and `T09:30/T09` kept an end with no date. `Tempo.select/2` gave `1KT9H/1KT9H` a day where it is a week, and `25D/5D` a year where it is to the next 5th.

* **Decision (2026-12-22, Claude's, for review).** Decision 72's rule, held to everywhere: the end is the first reading of it after the start, a turn of the cycle being that of the interval's coarsest unit (the clock a day, a weekday a week, a day of the month a month, anything of the year a year). 24:00 is the next day's first instant. A reading the clock skips is where a shift lands it, and a 29th of February is the next there is. A placed interval is in the calendar and zone of the window.

* **A length before an end** (`PT12H/T09`) is the interval its readings make, `T21/T09`. It started three hours before midnight, off the clock, so that it walked from `T-3H` and did not overlap `T22`, and no window placed it. A window places it by its end and holds it where it holds its start; in a zone the length is elapsed time, so on the night of a change it starts at another reading.

* **A length of more than a turn** (`T09/PT25H`) cannot be said by two readings, and was cut to what they could say: an hour. It is kept as a start and a length, and is all of the clock, once, to a set operation. The other choice was an error naming the year it needs; its length, its walk and its place in a window are all known without one.

* **How it was checked.** Sixteen intervals, each beside the same one said another way, through 69 calls of the API: 434 of 1,104 answers differed, and those that do now are a zone's change of clock, a start at 24:00 (which is the next day's), and errors that name the interval as it was written. Every public function of one or two arguments was run over them for a raise.

* **State.** Built: `on_the_cycle/2`, `end_after/3`, `ends_within/4` and `past_a_turn?/3` in `Tempo.Spans`; `cut/2` in `Tempo.Algebra`; `covered/3` in `Tempo.Measure`.

## 152. What a window places is in the window's calendar and zone

* **Question.** `Tempo.to_interval(~o"T09", within: ~o"2026-06-15/2026-06-16[Europe/Paris]")` gave a set with no zone whose members were in Paris. It had no text (`:two_zones`) and `inspect` showed the struct. The user asked for it to be fixed. Six kinds of answer over nine windows and twenty-one expressions were each written, read back and compared, and the set's label was the least of what was wrong.

* **What was wrong.** A rule with no start (`R/../P1D/FLT9HN`) was read at UTC in a zoned window, and `Tempo.intersection/2` then labelled it with the zone: nine o'clock every day was 11:00 in Paris. `T09/T10` in a window at `+02:00` ended with no shift, and was three hours. An answer of `Tempo.select/2` from a rule kept the rule's zone and calendar inside a set in the base's. A New York day held the floating days either side of it, its edges being compared at UTC. A floating date beside a time of day (`{T09,2026-06-15}`) was accepted by an intersection with a zoned operand, where the date alone is refused.

* **Decision (2026-12-22, Claude's, for review).** One rule, which the engine already had for a rule beside another operand: what has no place of its own takes that of what it is beside.

  * A time of day, an interval of them and a rule with no start are on the window's clock, and the set of them is in its calendar and zone.

  * A window is read on the clock of what it bounds. A floating window beside a zoned expression was already; a zoned window beside dates with no zone is now, so its June is their June.

  * A selection is in its base's calendar and zone, and each answer is brought there. A rule with a start and no zone, from a zoned base, is a `Tempo.FrameError`, as it is in an intersection. The other choice was to read it on the base's clock, which law 4 does for no other pair.

  * A set of times and dates is on the line of its dates, and a rule written in a zone is on that zone's line, so either beside the other line is refused.

* **State.** Built: `beside/2`, `window_in/2` and `floating_date?/1` in `Tempo.Spans`, `dated_members/1` in `Tempo.Algebra`, `one_set/2` in `Tempo`, `occurrences_in/3` in `Tempo.Select`.

## 153. An interval selected at a reading the clock skips

* **Question.** `Tempo.select(~o"2026-03-29[Europe/Paris]", ~o"T02:30/T04")` gave an interval from 02:30, a reading Paris does not show that day; a `:within` window gave nothing, as `select/2` does for `~o"T02:30"` alone. Two tests held it to the interval.

* **First answer (2026-12-22, Claude's, never released).** Decision 36's rule: a reading the clock skips is no value, so an interval that starts at one is not selected. It made `select/2` agree with a window, and the window was wrong: `Tempo.difference/2` of the day and the interval left all of the day, though 03:00 to 04:00 passes that night and is taken. 2.12.0 did so too.

* **Decision (2026-12-22, the user's, on review).** The interval is what the clock shows of it. It begins as the clock comes back, 03:00, and keeps the end it was written with, or its length (`T02:30/PT2H` is 03:00 to 05:00). One the clock skips all of (`T02:15/T02:45`, `T02/T03`) is nothing. It is so in `select/2`, in a `:within` window, and so in the set operations, and of a day left out whole (`~o"30D/31D"` in Samoa's December 2011 is the 31st). A window holds it where it holds the moment the clock comes back.

* **Kept.** A time of day alone at a skipped reading is no value (decision 36), and an occurrence of a rule that starts at one is ignored, as RFC 5545 §3.3.10 has it. An interval that ends at one ends where a shift lands it (decision 151), 03:30, where `select/2` once wrote 02:30.

* **Found with it, and fixed.** On a day that begins at a skipped midnight (Santiago, Beirut), `T01/T00` selected ended at 01:00 the next day: a turn was stepped from where the clock came back. The end of one ending at a skipped reading is written as the selection's is, a week date beside a week date.

* **How it was checked.** 1,456 intervals over eight days in seven zones, selected and placed by a window, against the moments `DateTime` gives their readings: 642 of the 2,912 answers differed, and 3 did after, all on the night the clock goes back, which decision 157 settles.

* **State.** Built: `begun_after_skip/4`, `skipped_in/2` and `shown_stop/2` in `Tempo.Spans`, `skips/3` in `Tempo.Zone`.

## 154. A rule that selects nothing, and one that selects a great deal

* **Question.** `FREQ=MINUTELY;INTERVAL=2;BYDAY=MO;BYMINUTE=15` from midnight took 8.6 seconds to find that it has no occurrences, and the first six minutes of `~o"R6/2026-01-05/P1Y/FLT0SN"` took 4.2. The user asked for both to be fixed.

* **What was slow.** Three things. A walk looked for a reading its interval never comes to through every year of its horizon. It looked for a date no year has (30 February) through as many cycles of 400 years as the interval takes to come round: 5,200 years for every thirteenth month. A year's times of day were all made before the first was handed back.

* **Decision (2026-12-22, Claude's).** Three answers, none of which changes what a rule selects.

  * An interval of days or of a clock's unit moves round the day, or the week where a weekday is named, by a fixed step, so whether it comes to a reading is arithmetic, asked before the walk. In a named zone it is asked at each offset the zone has from the start on. An interval of months moves round the year alike (every second month from June never comes to March), in a calendar whose years all have as many. A part it cannot count is taken to be reached.

  * A search in which nothing at all has been named stops after one cycle of the calendar's years. Once a date is named the search goes on to the horizon of decision 83, for the interval to come round to it. The look-ahead of a cadence of days or longer looks for the dates a rule names and not for every time of each.

  * A rule of 2,000 or more times in a week, a month or a year is picked a day at a time, as it is asked for, and the days before a window are passed over. With fewer, the engine makes them all in a few milliseconds and picking by day cost up to a quarter more. Positions are found from the first days and the last. A range of positions from one end to the other still needs every time.

* **How it was checked.** 1,656 rules of times (six starts, twenty-seven rules, seven cadences, with a length and without, counted and in windows) and 111 intervals were answered before and after, and every answer that came back in time before is the same. The tests hold each module to the engine and to stepping through every place.

* **What it bought.** 8.6 s to under 15 ms, and 4.2 s to 10 ms. The first search for a date that does not exist in a named zone still takes about a second, once for each zone, as the zone's table is grown over the 400 years; after it, 11 ms. Ordinary rules take what they took (within 4%, the best of three runs of each version in turn).

* **State.** Built: `Tempo.Reached`, `Tempo.DayByDay`, `cycle/1` and `named_on/7` in `Tempo.Recurrence`, `offsets_from/2` in `Tempo.Zone`.

## 155. The end of a recurrence is on its start's line

* **Question.** `R/2026-06-15T09/P1D/2026-06-20T09Z` was accepted, where `2026-06-15T09/2026-06-15T10Z` is a `Tempo.FrameError`. The end was compared as though UTC were the start's clock.

* **Decision (2026-12-22, the user's to fix; the RRULE reading is Claude's, for review).** A recurrence is one expression, so an end with a shift on a start with none is the interval's error, read or built. An `UNTIL` in UTC beside a start with no zone is the exception: RFC 5545 §3.3.10 forbids it, calendars write it all the same on all-day events, and refusing it would refuse the event. Its reading is taken on the start's clock, which gives the occurrences it gave before, and the recurrence holds no shift.

* **State.** Built: `bound_on_line/2` in `Tempo.Validate`, `until_as_start/2` in `Tempo.RRule`.

## 156. A length that runs back makes no interval

* **Question.** `T09/PT-3H` read as an interval from nine to six, `T9H/T6H`, which is 21 hours, and `2026-06-15/P-3D` as one that ended before it started. ISO 8601-2 §4.4.1.9 and §11.3 allow a negative duration and do not say what an interval of one is.

* **Decision (2026-12-22, Claude's, for review).** It is an `IntervalEndpointsError`, "ends before it starts", as `2026-06-15/2026-06-10` is, for an interval and for the cadence of a recurrence. A length with parts of either sign is told by what it comes to: `P1DT-3H` is 21 hours and an interval, `P1M-40D` is not. The other choice was to read it as the three hours before nine, `T06/T09`, which is written `PT3H/T09`. A negative duration is still a length to shift by, and a selection's window still runs back from the date it is opened at (§12.10).

* **State.** Built: `runs_forward/4` in `Tempo.Validate`.

## 157. An interval on the night the clock goes back

* **Question.** On 2026-10-25 Paris shows 02:15 twice. `~o"T02:30/T02:15"` placed by a window ended at the second 02:15, 45 minutes on, and `Tempo.select/2` ended it at 02:15 the next day. The user asked for the two to be reconciled before the release, and whether it was `select/2` to change.

* **Context.** The offset does say which showing is meant, and Tempo writes it on a second one (`T02:15+01:00`), but `T02:15` in a selector has no offset. Decision 36 says what it is then: the first showing. A window kept to that for `T02:30/T02:30`, which it ended the next day, and not for `T02:30/T02:15`. Beside it, a period that holds the second showing and not the first gave the second for a time of day where the period ran into another day and nothing where it did not, and `select/2` left out an interval that starts there, which a window placed.

* **Decision (2026-12-22, Claude's, for review).** Decision 36, for each end of an interval as for a time on its own. An end is the first showing of its reading that comes after the start, so `T02:30/T02:15` ends the next day, as on every other night. Where the period holds only the second showing of the start, the interval starts there, and an end the clock still has to show that night is the second showing too: `T02:15/T02:45` in the second hour is its own half hour. A caller who means the 45 minutes writes both offsets, or a length (`T02:30/PT45M`).

* **What it changes in a rule.** `FREQ=HOURLY;BYHOUR=2` gives both hours of two o'clock, as `FREQ=HOURLY` does: `BYHOUR` limits an hourly rule (RFC 5545 §3.3.10), and both hours are its own. It gave the first alone. A daily rule is as it was, one occurrence a day.

* **How it was checked.** Every pair of twenty times of day on seven nights the clock goes back, selected and placed by a window, against `DateTime`: 2,660 intervals, in `test/tempo/clock_selection_test.exs`.

* **State.** Built: `said_from?/2` and `from_second_showing/3` in `Tempo.Spans`; `met_at_a_showing/3` and `shown_within/3` in `Tempo.Select`.

## 158. A window does not write what is asked for beneath a quarter or a week

* **Question.** `Tempo.select(~o"2026Y2q", ~o"15D")` is three days, while `~o"15D"` in that window and `Tempo.intersection/2` were 15 April alone: the window's units were written before the value, and decision 136 counts what follows a quarter within it. In a week the same writing made `2026Y25W15D`, no date, and raised. Of 713 pairs of a window and a value, 258 disagreed and 13 raised.

* **Decision (2026-12-22, the user's).** The window and the set operations take `select/3`'s meaning, before 2.13.0 is published. `2026Y2q15D` written as one value stays the quarter's 15th day (decision 136).

* **What went with it (Claude's, for review).** The window's units are written before a value only where the value means the same there; elsewhere it is selected. `select/3` finds a quarter, a season and a group of months in their year. A group of days, weeks or hours with no year is a `:group_of_what` error in `select/3`: a window counts it in whatever the window is written to, and which is right is open. A day of the week keeps its day in a window of other weeks, which decision 122 says of a set operation and which was not so; so do a selection's and a rule's. A base that is part of a day is answered as itself, not as its day. A winter asked for in a year is both of its parts there, the end of the one begun the year before and the start of its own.

* **State.** Built: `placed_under/4`, `written_under?/2` and `covering/2` in `Tempo.Spans`; `in_container/5` and `the_day/2` in `Tempo.Select`. Held by the matrix of windows and values in `test/tempo/placing_test.exs`.

## 159. A season is meteorological or astronomical, and its edges are months or days

* **Question.** The two kinds were told apart in their dates and lengths, and not everywhere: `~o"2026-25/2026-26"` was said as "Mar – Sep 2026", an interval from an astronomical season to a month was walked in months, and a meteorological season was said and cut in days.

* **Decision (2026-12-22, the user's).** "There are two types of seasons: Astronomical and Meteorological. The documentation and the implementation need to reflect that. Meteorological is month-aligned. Astronomical is day aligned." This replaces the season of decision 132, said in days whichever it was.

* **What was left (Claude's, for review).** `Enum` over one season of either kind yields its days, as over a quarter (decision 22); an interval of meteorological seasons yields its months. A quarter and a month cut together meet at the month, being whole months both. The day of an equinox or a solstice is its day in UTC, in every zone.

* **State.** Built: `Tempo.Season.unit/1`, asked by `Tempo.Format`, `Tempo.Children`, `Tempo.Measure`, `Tempo.Shift` and `Tempo.Spans`.

## 160. Two values are placed on one another in either order, and nothing is dropped

* **Question.** `Tempo.at(~o"10M", ~o"5D")` was `~o"10M5D"` and `Tempo.at(~o"5D", ~o"10M")` was `~o"10M"`, where the migration guide says either order. A unit both named was taken from one: `~o"10M5D"` on `~o"11M"` was `~o"10M5D"`. Of 561 pairs of values in both orders, 176 differed.

* **Decision (2026-12-22, the user's).** Either order gives one answer, and two values that name one unit differently are an error, before 2.13.0 is published.

* **What went with it (Claude's, for review).** A unit both name and agree on is written once. The rule holds beside a year too, so `~o"2026-01-04T09:30"` at `~o"T10:30"` is an error where the set operations guide said it took the new time. Two zones or two shifts that differ, two calendars where both begin with one unit of a date, and a date named by its month and by its week are errors. A unit that would change what another is counted in is refused: February of 2026 is not placed in a quarter, where it would be read as May. A group (`~o"1h"`), which was dropped, is kept, and so is a qualification of the finer value. An interval, a recurrence or a set takes the calendar and the zone of its placed parts. A month in a decade is `:needs_a_year`, where it raised. The metadata kept is the coarser value's.

* **Known.** With no year, a month past the end of a quarter (`~o"34M10M"`) was not refused, as it was not when read from text; decision 161 refuses it in both.

* **State.** Built: `Tempo.Compose`, `Tempo.Unit.place/1`. Held by a matrix of values in both orders in `test/tempo/placing_test.exs`.

## 161. What is built is what is read, and what no year has is refused

* **Question.** Three faults known before 2.13.0. `Tempo.new(season: [25, 26])` built a value whose text was refused, and so did a list of quarters or of groups. `~o"34M10M"`, the tenth month of a quarter, was read until a year was given. `Tempo.new/1` refused a week beside a month, which text reads (`~o"2026Y6M2W"`).

* **Decision (2026-12-23, the user's).** All three are fixed before 2.13.0 is published.

* **What went with it (Claude's, for review).** A list or a range in the month's place that is all seasons, all quarters, all quadrimesters or all halves is a list of that; one that mixes them, or holds a month, stays an error. A list of seasons has dates, each season's, in the order of time, where it was a `:season` error. With no year, a unit is held to 28 years of its calendar from 2000 and refused where none of them has it, so `~o"54W"`, `~o"34M120D"` and `~o"6M6W"` are refused, and `~o"53W"`, `~o"6M5W"` and `~o"34M4M[u-ca=hebrew]"` are read. A week after a month is held to the weeks of that month, so `~o"2026Y6M5W"` is refused as it is read. The day of a Hebrew year, once held to 366 with no year, is held to 385.

* **Left.** `Tempo.new/1` still refuses a month beside a day of the week or a day of the year: the first is a selection (`Tempo.on/2`), and the second names a date two ways. A list before the shorthand `q` or `h` (`{1,2}q`) is not read; it is written `{33,34}M`.

* **State.** Built: `months_named/1` in `Tempo.Reader.Value`, `any_holding/2` in `Tempo.Validate`, `Tempo.Season.dated/3`. Held by `test/tempo/build_test.exs`, `season_test.exs` and `sub_year_groupings_test.exs`.

## 162. A finer step moves the close of an end that is read through

* **Question.** An end written to a calendar unit is read through it (law 9), but `Tempo.shift/2` by a step finer than that unit moved where the end's period starts. `~o"2026-06-15/2026-06-17"` an hour on was 48 hours, not 72, and June to August a day on was 62 days, not 92. Agenda found it.

* **Decision (2026-12-23, the user's).** The step moves the end's close, so the interval keeps its length: `~o"2026-06-15T01/2026-06-18T01"` and `~o"2026-06-02/2026-09-01"`.

* **What went with it (Claude's, for review).** The same fault, and so the same rule, was in a recurrence's end (`R/2026-06-15/P1D/2026-06` a day on had no occurrences) and in `Tempo.at_resolution/2`, where June to August in days ended on the 1st of August. A recurrence's end holds what starts by it, so on the clock it is written as the last hour, minute or second an occurrence may start in before the close. An end that holds several values is moved by a month as each interval it names, where it was an error. A span of weeks keeps its days under a step with a month in it, as a span of days does.

* **A quarter.** A quarter moved by one or two months was the quarter it had been, and moved by an hour was that hour of each of its days. It is now the month, or the hour of its first day, and stays a quarter where a quarter begins. The period after a quarter is found where the quarter ends, since one of a Hebrew leap year holds four months.

* **Left.** A season has no move but by years (`:season_moved`), at an interval's end too. `Tempo.at_resolution/2` of a quarter at the month answers the quarter, as `trunc/2` does.

* **State.** Built: `moved_through/3` in `Tempo.Shift`. Held by `test/tempo/shift_test.exs`, and checked once over 9,120 spans, calendars, zones and steps.

## 163. An interval with several values at one end leaves out those that run backwards

* **Question.** `2015-02-27/2015-02-X8` and `~o"2018Y5M{1,20}D/2018Y5M11D"` had members that ended before they started. Their duration was wrong, their text was not read back, and an intersection with May gave the 20th to the 31st, days not in the interval. A recurrence of one stepped back without end. tempo_sql found it.

* **Decision (2026-12-23, the user's).** Those members are left out, as a date that does not exist is. Where none is left the interval is an `:order` error, as `2018-05-20/2018-05-11` is.

* **What went with it (Claude's, for review).** The error is given as the interval is read or built, by holding the earliest start or the latest end to the other end. An interval with no year is as it was, since its end runs on through the cycle. The value is kept as written, with the entries that make no member still in its list. No more than `Tempo.Limit.values/0` ends are passed over in search of the first that makes an interval; past that it is `:too_many_values`, as it was. An end with no place, a season in the Hebrew calendar, is the `:season` error, where `Tempo.members/1` raised.

* **Found with it.** A list on an hour a clock shows twice names each reading twice; decision 164 settles it.

* **State.** Built: `forward_of/3` in `Tempo.Spans`, `some_in_order/2` in `Tempo.Validate`, `Tempo.Expand.earliest/2` and `latest/2`. Held by `test/tempo/interval_test.exs`, and checked once over 1,152 pairs of ends against the interval written with each value alone.

## 164. A list of times on the night the clock goes back

* **Question.** `~o"2026Y10M25DT2H{0,50}M[Europe/Paris]"` had four members: 2:00, 2:50, 2:00 and 2:50. The second pair carried no time shift, so each was placed at the first showing again. `~o"2026Y10M{24,25}DT2H30M[Europe/Paris]"` gave the 25th twice. The user asked for it to be fixed before 2.13.1.

* **Decision (2026-12-23, Claude's, for review).** Decision 36, for a list as for a time on its own: each time it names is its first showing, once. `Tempo.select/2` of the same times in the day already answered so. The second showing is written with its time shift (`~o"2026Y10M25DT2H{0,50}MZ1H[Europe/Paris]"`). The other way, both showings with a shift on the second, would have made a list of one time differ from that time.

* **What is as it was.** A walk of the day has its 25 hours, and an hourly rule both hours of two o'clock (decision 157).

* **Found with it, and fixed.** In St John's to 2011 the clock went back from 00:01 to 23:01, and the 23:01 that ends the 6th was taken for 23:00 of the 7th: `~o"2010Y11M7DT{22,23}H[America/St_Johns]"` gave 23:00 before 22:00. An hour of the day before is no hour of a day's own.

* **State.** Built: `expand/2` and `on_its_date/5` in `Tempo.Expand`; `placed/2` still gives both showings, for a selection to choose from. Held by `test/tempo/clock_selection_test.exs`, which compares lists of times on ordinary days and nights the clock changes with the moments `DateTime` gives each.
