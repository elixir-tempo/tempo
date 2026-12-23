# Design Decisions

Tempo 2.0 was built against nine laws (one struct, resolution as meaning, half-open spans, one calendar and one zone to an expression, a named error where the laws give no answer). Most of what Tempo does follows from them. Where they did not settle a question, a decision was made, and this guide records those decisions: the question, the alternatives that were weighed, what Tempo chose, and why.

It is written for two readers. One is using Tempo and wants to know why it answers as it does. The other is designing a date and time library of their own, and meeting the same questions: what `BYDAY=2MO,2WE` means in ISO 8601-2, what a set operation does with a recurrence that never ends, what an offset written beside a zone that disagrees with it is. The alternatives are given in full because each is a design another library could reasonably choose.

The decisions are grouped by subject. Each is numbered as it is in the project's record, which also holds the context each arose in and the state of the code at the time.

## Setup — required for every example

```elixir
import Tempo.Sigils
```

## Sets and expressions with no end

A recurrence with no end (`R/2026-06-01/P1W/FL1KN`, every Monday from 1 June 2026) is a set with infinitely many members. Set operations and predicates need an answer for it that is exact, and that finishes.

### What a set operation answers when an operand has no end (decisions 9 and 21)

**The question.** What do `Tempo.union/3`, `Tempo.intersection/3`, `Tempo.difference/3` and `Tempo.symmetric_difference/3` answer when one operand, or both, has no end?

**The alternatives.**

* Refuse any operand with no end unless the caller gives a window (`:within`).

* Window the endless operand by the other operand, always.

* Leave the two kinds of endless operand (a recurrence, and a set read from a stream) to answer differently, as they did.

**Tempo's choice.** The result is as bounded as the mathematics makes it. With A endless and B bounded:

* `intersection` in either order, and `difference(B, A)`, lie inside B, so A is taken within B. That is exact.

* `union` in either order, `symmetric_difference`, and `difference(A, B)` are themselves endless. They are answered as endless sets in time order, which a caller bounds with `:within` or takes from with `Enum.take/2`. Windowing `difference(A, B)` by B would drop all of A after B ends.

* Of two endless operands, only `union` is answered. `intersection`, `difference` and `symmetric_difference` are a `Tempo.ConversionError` with reason `:unbounded` unless `:within` is given.

```elixir
iex> mondays = ~o"R/2026-06-01/P1W/FL1KN"
iex> {:ok, in_june} = Tempo.intersection(mondays, ~o"2026-06")
iex> Tempo.IntervalSet.count(in_june)
5
iex> {:ok, with_a_wednesday} = Tempo.union(mondays, ~o"2026-06-10")
iex> with_a_wednesday
...> |> Enum.take(3)
...> |> Enum.map(&Tempo.to_iso8601!/1)
["2026Y6M1D/2026Y6M1D", "2026Y6M8D/2026Y6M8D", "2026Y6M10D"]
iex> {:error, %Tempo.ConversionError{reason: :unbounded}} =
...>   Tempo.intersection(mondays, ~o"R/2026-06-02/P1W/FL2KN")
```

**Why.** Refusing every endless operand makes the common, well-defined cases (Mondays in June) need a window that adds nothing. Windowing always is silently wrong for half the operations. The rule that remains is the one that answers exactly what can be answered exactly, and says so where it cannot.

Two endless operands are the subtle case. It first seemed that a difference of two would be an endless set, each next member taking finite work. It is not: where one operand covers the other from some day on (every week, less every second day), no next member is ever found, and the search never ends. Every Monday and every Tuesday never meet, and an intersection of them would search for ever. A union alone always makes progress.

### What a predicate answers when an operand has no end (decision 26)

**The question.** What do `Tempo.within?/2`, `contains?/2`, `overlaps?/2`, `disjoint?/2`, `equal?/2`, `before?/2`, `after?/2` and `adjacent?/2` answer when an operand has no end?

**The alternatives.**

* Answer each by a table that needs no search, and refuse two endless operands without a window.

* Refuse any predicate with an endless operand without a window.

* Take the endless operand within the other's extent, as was done, and document it.

**Tempo's choice.** The table. With E endless and B bounded: `within?(E, B)`, `contains?(B, E)`, `equal?`, `before?(E, B)` and `after?(B, E)` are false, since what has no end does not fit in what has one. `overlaps?`, `disjoint?`, `within?(B, E)` and `contains?(E, B)` are decided within B, where taking E is exact. `after?(E, B)`, `before?(B, E)` and `adjacent?` are decided by where E begins.

```elixir
iex> Tempo.within?(~o"R/2026-06-01/P1W/FL1KN", ~o"2026-06")
false
iex> Tempo.overlaps?(~o"R/2026-06-01/P1W/FL1KN", ~o"2026-06")
true
```

**Why.** Taking the endless operand within the other was sometimes right and sometimes wrong: it said every Monday for ever was within June. Each predicate has an answer that needs no search, so none needs a window.

### Results across members that meet (decision 42)

**The question.** Where two members of an operand meet, is a result of an intersection or a difference one run across both, or a piece of each?

**The alternatives.**

* A result ends where the member it comes from ends, so each carries its own member's metadata; joining is asked for with `Tempo.IntervalSet.coalesce/1`.

* Maximal runs, each carrying the metadata of the member it began with.

* Maximal runs, split only where the caller asks for metadata.

**The choice.** A result ends where its member ends.

**Why.** A result that runs across two members carries one member's metadata over time the other covers: England and Australia share Christmas and Boxing Day in 2027, on the 27th and 28th, and as one run they were one two-day Christmas Day. The time covered is the same either way, and the question that wants it, a free-busy one, joins the pieces in one more step. It is the rule decision 38 gives a union: members that differ stay two.

### A member both operands of a union hold (decision 38)

**The question.** `Tempo.union/3` keeps members whole rather than merging the time they cover. Is a member both operands hold one member of the union, or two?

**The alternatives.**

* One member, where it is the same in span, written form and metadata; members that differ in any of those stay two.

* Two: the union is both operands' members, repeats included.

* One for any two members covering the same time, whatever their form or metadata.

**Tempo's choice.** The first.

```elixir
iex> {:ok, union} = Tempo.union(~o"2026-06", ~o"2026-06")
iex> Tempo.IntervalSet.count(union)
1
iex> {:ok, union} = Tempo.union(~o"2026-06", ~o"2026-06-01/2026-06-30")
iex> Tempo.IntervalSet.count(union)
2
```

**Why.** In set algebra the union of a set with itself is the set. Keeping members whole is what lets a union carry each member's metadata (two bookings of one hour are two bookings), so members that differ in form or metadata stay apart, and merging the time they cover is left to `Tempo.IntervalSet.coalesce/1`.

### The order of a selection by a list (decision 10)

**The question.** In what order does `Tempo.select/3` answer when its selector is a list, such as the 20th and the 5th of each month?

**The alternatives.** Time order with repeats removed; time order with repeats kept; the list's order, documented.

**Tempo's choice.** Time order, repeats removed, for a list of selectors and a list of integers alike.

```elixir
iex> Tempo.select(~o"2026-06/2026-07", [~o"20D", ~o"5D"])
{:ok, ~o"{2026Y6M5D,2026Y6M20D,2026Y7M5D,2026Y7M20D}"}
```

**Why.** The answer is a set, and every other set in Tempo is in time order with each member once. A list's order is how the caller happened to write it, not something the result should carry.

### An interval with no year in a window (decision 72)

**The question.** A `:within` window places a value with no year: `~o"6M"` within `2026/2027` is each June. What does it do with an interval that has no year, a night shift `T22/T06` or the run of Friday to Tuesday?

**The alternatives.** Place it as a value is placed; refuse it with a named error; or leave it as written, which is what it did, though set operations placed one in their window.

**The choice.** Place it as a value is: from each start the window holds, to the next reading of its end, running on through the cycle's end. A window with no year of its own places nothing.

```elixir
iex> Tempo.to_interval(~o"T22/T06", within: ~o"2026-06-01/2026-06-02")
{:ok, ~o"{2026Y6M1DT22H/2DT6H,2026Y6M2DT22H/3DT6H}"}
iex> Tempo.to_interval(~o"12M/2M", within: ~o"2026")
{:ok, ~o"2026Y12M/2027Y2M"}
```

**Why.** A window is documented to place an expression with no year, and an interval is one. Its end is the next reading after its start, so a night shift ends the morning after and December to February the February after.

An interval that ends at the reading it starts at goes once round (decision 151), and one written as a length before its end is placed by that end:

```elixir
iex> Tempo.to_interval(~o"T09/T09", within: ~o"2026-06-01")
{:ok, ~o"2026Y6M1DT9H/2DT9H"}
iex> Tempo.to_interval(~o"PT12H/T09", within: ~o"2026-06-01")
{:ok, ~o"2026Y6M1DT21H/2DT9H"}
```

What a window places is in the window's calendar and zone (decision 152), a rule with no start as much as a time of day:

```elixir
iex> Tempo.to_interval(~o"R/../P1D/FLT9HN", within: ~o"2026-06-01/2026-06-02[Europe/Paris]")
{:ok, ~o"{2026Y6M1DT9H,2026Y6M2DT9H}[Europe/Paris]"}
```

### A span of one period (decision 115)

**The question.** A day made an interval is the span of the day. How is it shown and written?

**The alternatives.** Its two ends, `2026Y12M25D/2026Y12M25D`; the end shortened, `2026Y12M25D/25D`; a start and a duration, `2026Y12M25D/P1D`; the period, `2026Y12M25D`; or a value returned in place of the span.

**The choice.** `inspect/1` shows the period, for the whole expression and for each member of a set. `Tempo.to_iso8601/1` writes the span in full, and `Tempo.to_interval/2` still returns it.

```elixir
iex> Tempo.to_interval(~o"2026-12-25")
{:ok, ~o"2026Y12M25D"}
iex> {:ok, christmas} = Tempo.to_interval(~o"R/2026-12-25/P1Y/FL12M25DN", within: ~o"2026/2027")
iex> christmas
~o"{2026Y12M25D,2027Y12M25D}"
```

**Why.** The shortest form is what a reader expects to see, and the span is the one its start makes as an interval, so what is shown, read and made an interval, is the span again. Text that is stored or exchanged must read back as the span itself, so `to_iso8601/1` keeps both ends. A recurrence's interval is shown in full, since a recurrence of a value is not one, and so is a span the reader would not take as a value, such as one over an hour the clock skips.

### A selector's own weeks (decisions 121 and 122)

**The question.** In a month whose weeks begin on Sunday, is `1K` Sunday or Monday? And what does a selection pick in a period it does not tile, such as the weeks of 1 to 24 April?

**The alternatives.** Reading a selector in the base's weeks, or in its own; and keeping only whole units, cutting every unit to the period, or keeping whole units and a period that lies within one.

**The choice.** A selector means what it says in its own calendar: `1K` is Monday in any base, and `1K[u-fw=sun]` is Sunday. A value is picked where it lies wholly within a period, and a period lying within one value is itself picked where that value is.

```elixir
iex> Tempo.select(~o"2027-04-01/2027-04-24", ~o"{1..-1}W")
{:ok, ~o"{2027Y14W,2027Y15W}"}
```

**Why.** A selector is an expression of its own, and every operation over two expressions keeps the second's meaning when it brings it to the first's calendar. Picking a period that lies within a selected value is what makes a selection a filter of a finer period: an hour of a Monday, asked for Mondays, is that hour. The members of one set lying wholly within another are `Tempo.members_within/3`.

### Workdays and holidays are two expressions (decision 125)

**The question.** Before 2.12.0, `workdays` with `:except` made one value of a territory's working week and its holidays, a struct that was no `t:Tempo.t/0` and printed as one. Can the two be kept apart?

**The alternatives.** Keeping the struct and giving it a shorter `inspect`; or answering the working week as a day-of-week selector and giving the holidays where they are used, by `Tempo.difference/2` on what a selection picks and as `:except` to the functions that step or count.

**Tempo's choice.** The second. `Tempo.workdays/1` answers the days of the week a territory works, as `Tempo.weekends/1` answers its weekend, and the workday functions take a territory or such a selector, with the holidays as `:except`.

```elixir
iex> Tempo.workdays(:SA)
{:ok, ~o"{1..4,7}K"}
iex> {:ok, weekdays} = Tempo.select(~o"2026-07", Tempo.workdays(:US))
iex> {:ok, open_days} = Tempo.difference(weekdays, ~o"2026-07-03")
iex> Tempo.IntervalSet.count(open_days)
22
iex> Tempo.add_workdays(~o"2026-07-02", 1, :US, except: ~o"2026-07-03")
{:ok, ~o"2026Y7M6D"}
```

**Why.** Which days of the week are worked and which dates are not are two facts, and Tempo already combines two expressions by set algebra. Every value is then one Tempo prints and reads, and the working week can be any selector a caller writes, a four-day week `~o"{1..4}K"` among them. A span with no end selects to a stream, which no set operation takes, so its holidays are filtered with `Tempo.workday?/3`. The older call, `workdays/2` with `:except`, is deprecated rather than removed, so code written for 2.11 runs (decision 127).

### A member a set operation leaves whole is as written (decision 126)

**The question.** A selection's days less a holiday came back from `Tempo.difference/2` as one-day spans: shown as days, but not equal to them and written `2027Y1M25D/2027Y1M25D`. How does a set operation answer a member it does not cut?

**The alternatives.** Every operation handing back such a member as written; only the member-preserving ones (`union/3`, `members_outside/3` and the rest) doing so; or spans throughout, converted by the caller.

**Tempo's choice.** The first. A member an operation leaves whole is the member as it was written, with the metadata the operation gives it; a member it cuts is spans.

```elixir
iex> {:ok, weekdays} = Tempo.select(~o"2027-01-25/2027-01-29", Tempo.workdays(:AU))
iex> Tempo.difference(weekdays, ~o"2027-01-26")
{:ok, ~o"2027Y1M{25,27..29}D"}
```

**Why.** Composition: what a selection gives, an operation gives back in the same form, so a result takes the next step (a conversion, an equality, a write and a read) as its operands would. The engine kept the spans' positions already; it now keeps the value each was made from beside them.

### Values alike in all but one unit are one value (decision 134)

**The question.** The union of January and March of 2026 was `~o"{2026Y1M,2026Y3M}"`: equal in time to `~o"2026Y{1,3}M"`, but not `==` to it. How does a set operation answer members that differ in one unit?

**The alternatives.** As a set of values, as before; or as one value with a list in the unit they differ in, runs of three or more as ranges.

**Tempo's choice.** One value, for every set operation, where the members are values alike in their other units, their calendar, zone and metadata, and their numbers rise in the order of time. Members that differ in more than one unit, or are spans, stay a set. A set built with `Tempo.IntervalSet.new/2` is as the caller built it.

```elixir
iex> Tempo.union(~o"2026-01", ~o"2026-03")
{:ok, ~o"2026Y{1,3}M"}
iex> Tempo.union!(~o"{1K,2K,3K}", ~o"{4K,5K}") == Tempo.workdays!(:AU)
true
```

**Why.** Composition: the working days built one by one are the value `Tempo.workdays/1` gives, as decision 129 made the week less its weekend that value. An answer reads as it would be written.

### A window does not write what is asked for beneath a quarter or a week (decision 158)

**The question.** `2026Y2q15D`, written as one value, is the quarter's 15th day, 15 April. What is the 15th asked for in the second quarter?

**The alternatives.** The quarter's 15th day, as a value written beneath it is; or every 15th in the quarter, as `Tempo.select/2` answers.

**Tempo's choice.** Every 15th. A value with no year means what it means on its own, the 15th of a month, whatever window it is looked for in, and a window, a selection and a set operation agree on it.

```elixir
iex> Tempo.select(~o"2026Y2q", ~o"15D")
{:ok, ~o"{2026Y4M15D,2026Y5M15D,2026Y6M15D}"}

iex> Tempo.to_interval(~o"15D", within: ~o"2026Y2q")
{:ok, ~o"{2026Y4M15D,2026Y5M15D,2026Y6M15D}"}

iex> Tempo.intersection(~o"2026Y2q", ~o"15D")
{:ok, ~o"2026Y{4..6}M15D"}
```

**Why.** What is written after a quarter is part of one expression, and ISO 8601-2 counts it within the quarter. A window is a second expression, and does not change what the first one says. A day of the week is held to the same rule: `1K` is Monday in a window whose weeks begin on Sunday.

### A quarter is said by its number, and a week needs its year (decision 135)

**The question.** `Tempo.to_string(~o"2026Y1q")` was "Jan – Mar 2026", and `~o"1q"` an error. A week with no year was left out: `~o"6M2W"`, the second week of June, was "Jun". How are they said?

**The alternatives.** For a quarter, its months, or CLDR's own words, "Q1" and "1st quarter". For a week or a day of the year with no year, a number in words, or an error asking for a year.

**Tempo's choice.** A quarter is CLDR's words, with a year or without. A week and a day of the year need a year. An interval of quarters is said by its two ends, and a format that asks for months shows the months.

```elixir
iex> Tempo.to_string(~o"2026Y1q")
{:ok, "Q1 2026"}
iex> Tempo.to_string(~o"1q", format: :long)
{:ok, "1st quarter"}
iex> {:error, %Tempo.ConversionError{reason: reason}} = Tempo.to_string(~o"6M2W")
iex> reason
:needs_a_year
```

**Why.** A quarter written is a quarter, and is said as one (law 3). The days of a week with no year change with the year, and CLDR numbers weeks by the locale's rules, so its words could name another week.

### A selector with no year is the list of its days (decision 133)

**The question.** How is a day-of-week selector, `~o"{1..4,7}K"`, said? It has no year, so it is no stretch of time.

**The alternatives.** An error asking for a year; every day by name; or the locale's list of its days, a run of three or more as a range.

**Tempo's choice.** The last, for any value with no year and a list in its finest date unit. Other expressions of several with no year are the list of their members.

```elixir
iex> Tempo.to_string(~o"{1..4,7}K")
{:ok, "Mon\u2009–\u2009Thu and Sun"}
iex> Tempo.to_string(~o"{6,8}M", format: :long)
{:ok, "June and August"}
```

**Why.** A selector is said as a person says it: "Monday to Thursday and Sunday". The list and the range are the locale's, from CLDR.

### A year or a month is said as itself (decision 132)

**The question.** `Tempo.to_string(~o"2026-06")` gave "Jun 1 – 30, 2026", and the year 2026 "Jan – Dec 2026". How should a value written to a year or a month be said?

**The alternatives.** As the units below it, as before; or as itself, "Jun 2026" and "2026", where CLDR has words for the unit.

**Tempo's choice.** As itself, for a year, a month and a day. A quarter is said by its number (decision 135), a decade or a century as its years, a week as its days, a meteorological season as its months and an astronomical one as its days (decision 159): a locale numbers its weeks by rules of its own, which need not be the expression's. A format that asks for a finer field than the value has, a month in `:yMMMd`, shows it as the finer units it covers.

```elixir
iex> Tempo.to_string(~o"2026-06", format: :long)
{:ok, "June 2026"}
iex> Tempo.to_string(~o"2026")
{:ok, "2026"}
```

**Why.** Resolution is meaning (law 3): a month written is the month, and is said as one. The value and the span of one period it makes as an interval (decision 115) now say the same words.

### The two ends of a cut span are written to one resolution (decision 130)

**The question.** January less the 15th is two spans. Each end used to be written as the operand end standing there, so the first span ran from January to the 14th and the second from the 16th to January. How should they be written?

**The alternatives.** Each end as its operand's; both at the finer of the two; both at the coarser where both ends can be written in it, else the finer.

**Tempo's choice.** The last. A span is said with both ends in one unit, "the 1st through the 14th", and a slot from three to four stays an hour rather than becoming minutes.

```elixir
iex> Tempo.difference(~o"2026-01", ~o"2026-01-15")
{:ok, ~o"{2026Y1M1D/14D,2026Y1M16D/31D}"}
iex> Tempo.difference(~o"2026", ~o"2026-06")
{:ok, ~o"{2026Y1M/5M,2026Y7M/12M}"}
```

**Why.** The written form is read aloud; an answer should read as a person would say it. The time covered is unchanged.

### A value with a list, cut by a set operation, is that value narrowed (decision 129)

**The question.** A set operation reads `~o"{1..7}K"` as seven days. What does it answer when it takes some of them away?

**The alternatives.** The value with its list narrowed to what is kept, or the days kept one by one.

**Tempo's choice.** The value narrowed, when every member of the answer is a whole entry of one operand's value with a list. A cut span is handed back with its ends moved; a cut list is handed back with entries taken out.

```elixir
iex> Tempo.difference(~o"{1..7}K", ~o"{5,6}K")
{:ok, ~o"{1..4,7}K"}
iex> Tempo.difference!(~o"{1..7}K", Tempo.weekends!(:SA)) == Tempo.workdays!(:SA)
true
```

**Why.** Composition: the working week is the week less the weekend, and the algebra gives exactly the value `Tempo.workdays/1` gives.

### A conditional member is shown as the call that builds it (decision 128)

**The question.** A member kept, moved or dropped by the other members of its set has no ISO 8601 text. How does `inspect/1` show it, and a set holding it?

**The alternatives.** The call that builds it, as Elixir shows a `MapSet`; a `#Tempo<…>` form, which does not read back; or the struct.

**Tempo's choice.** The call. A set holding one is shown as `Tempo.RecurrenceSet.new!/2`, and evaluating what is shown gives the value back.

```elixir
iex> Tempo.RecurrenceSet.drop_when(~o"R/../P1Y/FL12M26DN", falls_on: ~o"{R/../P1Y/FL12M25DN}")
Tempo.RecurrenceSet.drop_when(~o"R/../P1Y/FL12M26DN", falls_on: ~o"{R/../P1Y/FL12M25DN}")
```

**Why.** A value is shown as something a reader can read and paste back. Metadata is left out, as it is for every `~o` value.

### The first day of the week from a locale (decision 119)

**The question.** Weeks begin on Sunday in the United States and on Monday in Australia. How does a caller ask for weeks as a locale or territory defines them?

**The alternatives.** Asking Localize for the day and passing its number to `Tempo.to_week_start/2`; or `:locale` and `:territory` options on the week functions, defaulting to the current locale.

**The choice.** `Tempo.to_week_start/2` and `Tempo.day_of_week/2` take `:territory` and `:locale`, the territory first, and a locale's `-u-fw-` and `-u-rg-` keys count. `to_week_start/1`, with neither, takes the configured `:default_territory`'s weeks and then the current locale's. `day_of_week/2` with neither counts from the expression's own weeks, as it always has.

```elixir
iex> Tempo.to_week_start(~o"2026-06-21", locale: "en-US")
{:ok, ~o"2026Y6M21D[u-fw=sun]"}
iex> Tempo.day_of_week(~o"2026-06-15", locale: "en-US")
2
```

**Why.** The first day of the week is a convention of the people a calendar is for, which Tempo already takes from a territory or locale for weekends and workdays. The number `day_of_week/2` gives by default is the one an expression's `K` is written with, so it stays the expression's own unless a caller names another.

### A plural window (decision 118)

**The question.** A `:within` window may be written as a set, `~o"{2026,2028}Y"`, or as a value with a range in a unit, `~o"{2026..2030}Y"`. What does it bound?

**The alternatives.** Accept it, keeping what lies within one of its members; refuse it everywhere, as the documentation once said; or refuse it for a recurrence alone, as it had been.

**The choice.** Accept it everywhere. A plural window bounds a search by the stretch of its members and keeps what overlaps one of them, so a gap between members leaves out what lies in it alone. A window with no members or no end is refused, and the error names the window.

```elixir
iex> christmas = ~o"R/../P1Y/FL12M25DN"
iex> {:ok, days} = Tempo.to_interval(christmas, within: ~o"{2026,2028}Y")
iex> Tempo.IntervalSet.map(days, &Tempo.year/1)
[2026, 2028]
```

**Why.** A value with no year was already placed on each member of a plural window, and the same window bounding a recurrence differently was a defect: refused where it had no end, and ignored where it had one, which gave occurrences outside the window.

### The metadata of an observed day (decision 117)

**The question.** An observed day is marked `%{substitute: true}`. date-holidays marks one so only where its entry is written `substitute: true`, and names the others as the holiday itself, so Madrid's Community Day moved to Monday 3 May 2021 is not a substitute there. How does a reader of such a dataset say so?

**The alternatives.** Rewriting the metadata of the parsed expression afterwards; a boolean naming whether an observed day is a substitute; or the map an observed day carries.

**The choice.** `Tempo.DateRule.parse/2` takes `observed_metadata: map`, `%{substitute: true}` by default, so nothing changes for a caller who does not give it.

```elixir
iex> {:ok, community_day} = Tempo.DateRule.parse("05-02 if Sunday then next Monday", observed_metadata: %{})
iex> {:ok, in_2021} = Tempo.to_interval(community_day, within: ~o"2021")
iex> Tempo.IntervalSet.map(in_2021, &Tempo.metadata/1)
[%{}]
```

**Why.** What an observed day is called belongs to the dataset, and a map says it in the terms the rest of a set's metadata uses, where a boolean would fix the key. Rewriting the expression afterwards would have to find its observed members by their shape.

### A substitute day kept beside a holiday's own day (decision 116)

**The question.** A substitute day can fall on another holiday's own day of the same name, as Kazakhstan's first day of Nauryz, observed on Monday 23 March 2026, falls on the third day. date-holidays names the substitute apart and keeps both. How does `drop_when/2` tell them apart?

**The alternatives.** Leave it to the caller, who would have to split the member; an option naming the metadata keys whose values must also be the same; or comparing all the metadata.

**The choice.** `matching: [keys]`: an occurrence is dropped only where the one that starts with it holds the same value under each key, a key neither holds being the same in both. The default, `[]`, drops wherever one starts, as before.

```elixir
iex> own_day = Tempo.put_metadata(~o"2026-03-23", %{name: "Nauryz"})
iex> substitute = Tempo.put_metadata(~o"2026-03-23", %{name: "Nauryz", substitute: true})
iex> kept = Tempo.RecurrenceSet.drop_when(substitute, falls_on: own_day, matching: [:substitute])
iex> {:ok, holidays} = Tempo.RecurrenceSet.new([own_day, kept])
iex> {:ok, days} = Tempo.to_interval(holidays)
iex> Tempo.IntervalSet.map(days, &Tempo.metadata/1)
[%{name: "Nauryz"}, %{name: "Nauryz", substitute: true}]
```

**Why.** What makes two occurrences the same is the caller's to say, and a list of keys says it without comparing what differs by design, such as a source or a rank. Comparing all the metadata would keep every repeat whose rules carry different notes.

### A member dropped where another starts (decision 114)

**The question.** A holiday given by two rules, as New South Wales gives Anzac Day, falls twice on one day. How is it kept once, and what counts as the same day?

**The alternatives.** A condition that drops an occurrence where another member's starts when it does, as date-holidays keeps one holiday per name and start; the same condition by overlap, as `keep_when/2` and `move_when/2` read "falls on"; or rewriting the rules.

**The choice.** `Tempo.RecurrenceSet.drop_when/2`, by the same start. A condition may wrap a conditional member whose own `:falls_on` is an expression; one whose `:falls_on` is a metadata map is refused, since inside another condition it would see none of the set's members.

```elixir
iex> first = Tempo.put_metadata(~o"2026-04-25", %{name: "Anzac Day"})
iex> again = Tempo.RecurrenceSet.drop_when(~o"{2026-04-25,2026-04-27}", falls_on: first)
iex> {:ok, holidays} = Tempo.RecurrenceSet.new([first, again])
iex> {:ok, days} = Tempo.to_interval(holidays)
iex> Tempo.IntervalSet.map(days, &Tempo.day/1)
[25, 27]
```

**Why.** Two rules giving one holiday give the same occurrence twice, and the same start is what makes it the same: a holiday of several days that only overlaps another is a different holiday. Rewriting rules could not cover every case the data has.

### A set's metadata on its occurrences (decision 113)

**The question.** A set carries metadata of its own: a holiday's name on the set of its day and the day it is observed, a territory on a year of holidays. When the set is converted to its intervals, which of them carry it?

**The alternatives.** Each occurrence, beneath its own metadata, as a recurrence's occurrences carry the recurrence's; only the interval set the conversion returns; or each occurrence only when the set is held as a member of another set, which is what Tempo did.

**The choice.** Each occurrence, beneath its own, whether the set is converted itself or held as a member. The interval set returned keeps the set's metadata too.

```elixir
iex> christmas = Tempo.put_metadata(~o"2026-12-25", %{name: "Christmas Day"})
iex> {:ok, holidays} = Tempo.IntervalSet.new([christmas, ~o"2026-12-26"], metadata: %{territory: :AU})
iex> {:ok, days} = Tempo.to_interval(holidays)
iex> Tempo.IntervalSet.map(days, &Tempo.metadata/1)
[%{name: "Christmas Day", territory: :AU}, %{territory: :AU}]
```

**Why.** A holiday asked for by name is the set of its day and its observed day, and converted on its own its observed day carried only `substitute: true`, where the same holiday inside a year of holidays carried its name. An occurrence that keeps what it is called whichever way it was reached is what a diary merging metadata needs, and it is how a recurrence's occurrences already behave.

## Recurrence rules

Tempo reads RFC 5545's `RRULE` (and RFC 7529's extensions to it, and JSCalendar's rules, and cron) into the same recurrence an ISO 8601-2 repeating interval reads to. ISO 8601-2 and RFC 5545 do not say all the same things, and these decisions are where they part.

### Numbered weekdays of several days: `BYDAY=2MO,2WE` (decision 34)

**The question.** RFC 5545's `FREQ=MONTHLY;BYDAY=2MO,2WE` is the second Monday and the second Wednesday of each month. How is it held?

**The alternatives.**

* A set of selections, a Tempo extension, `L{1K2I,3K2I}N`: each selection is made in the period and their values are taken together, with `COUNT`, `UNTIL`, `BYSETPOS` and times of day applying to them all.

* A set of recurrences, one for each numbered weekday. It needs no new notation, but `COUNT` cannot be said (each member would count on its own), and the set is not one rule to write back.

* Refuse the rule.

**Tempo's choice.** A set of selections.

```elixir
iex> Tempo.RRule.parse("FREQ=MONTHLY;BYDAY=2MO,2WE")
{:ok, ~o"R/../P1M/FL{1K2I,3K2I}N"}
iex> Tempo.select(~o"2026-06", ~o"L{1K2I,3K2I}N")
{:ok, ~o"{2026Y6M8D,2026Y6M10D}"}
iex> Tempo.select(~o"2026-06", ~o"L{1,3}K2IN")
{:ok, ~o"{2026Y6M3D}"}
```

**Why.** ISO 8601-2 §12 allows one selection rule of a kind in a selection, and applies a position (`I`) last, over everything selected. So `L{1,3}K2IN` is the second of the Mondays and Wednesdays taken together, 3 June 2026, and not the second of each. No ISO 8601-2 selection says the RFC 5545 rule. The set of selections is the only alternative that reads every rule RFC 5545 allows and writes it back as it was read. `Tempo.selection(all: [...])` builds the same thing, and it also says "the first Monday and the last Friday" in code.

### Calendars, skipped days and week starts: `RSCALE`, `SKIP` and `WKST` (decisions 13, 14, 24, 27, 28, 29 and 80)

**The question.** Does Tempo read RFC 7529's `RSCALE` (the calendar a rule counts in) and `SKIP` (what becomes of a day a month lacks), and a `WKST` other than Monday where it changes which weeks are counted? And where does a week start live?

**The alternatives for the three parts.** Refuse all three; read `RSCALE` alone; build all three.

**The alternatives for the week start.**

* A property of the whole expression, written once at its end as `[u-fw=sun]`, BCP 47's key for the first day of the week, as the calendar and the zone are.

* A part of the rule alone, which ISO 8601 has no way to write, and which lets a rule disagree with its own expression.

* A calendar of Sunday weeks with a name of its own.

**Tempo's choice.** All three are read, and the week start is of the whole expression. A rule with `RSCALE` is in the calendar named, so its occurrences are dates of that calendar. A `SKIP` is a part of the selection, written `(forward)s` or `(backward)s` beside the day it moves. A significant `WKST` becomes the expression's week start, held as a Gregorian calendar whose weeks begin on that day.

```elixir
iex> Tempo.RRule.parse("FREQ=YEARLY;RSCALE=CHINESE;BYMONTH=1;BYMONTHDAY=1")
{:ok, ~o"R/../P1Y/FL1m1DN[u-ca=chinese]"}
iex> Tempo.RRule.parse("FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=29;SKIP=FORWARD;RSCALE=GREGORIAN")
{:ok, ~o"R/../P1Y/FL2M29D(forward)sN"}
iex> Tempo.RRule.parse("FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,SU;WKST=SU")
{:ok, ~o"R/../P2W/FL{3,1}KN[u-fw=sun]"}
```

**Why.** An expression is in one calendar, so a rule that counts in the Chinese calendar is a recurrence in the Chinese calendar, and its months are named as that calendar names them (`1m`, the first month; `5+m`, a leap month). A week start changes which weeks exist, which week is number 25, and what a two-week cadence steps over, so it belongs to the expression as its calendar does. Holding it as a calendar keeps the struct as it is: the engine already asks an expression's calendar every question about weeks. ISO 8601-2's selection had its own week start part (`nq`), and it was removed so that there is one way to say it. `WKST` that changes nothing is read and not kept. A day of the week is numbered from the day the expression's weeks begin on, in a week date, a selection and a rule alike (decision 80), so `TU,SU` in weeks that begin on Sunday is `{3,1}K`, and `5K` in the Hebrew calendar, whose weeks begin on Sunday, is a Thursday: one written `K` names one day in an expression.

### A day rolled to a weekday: cron's `W` (decisions 16, 17, 18 and 23)

**The question.** Cron's `15W` is the weekday nearest the 15th that does not leave the month. Rules by the day of the month could say `1W` to `27W`. From the 28th they cannot, since a 30th that is a Sunday rolls to Monday the 31st in a long month and back to Friday the 28th in a short one. Are `28W` to `31W` read, and what is a weekday?

**The alternatives.**

* Refuse them.

* A part of a rule that rolls a day to a weekday by a convention, so that every `nW` is one rule. It also serves a holiday observed on the nearest working day.

* Rules by the length of the month, with a condition for a leap year's February.

**Tempo's choice.** A part of the rule, written inside the selection beside the day it rolls: `31D(modified-nearest)r`. The conventions are `following`, `preceding`, `nearest`, and the three `modified-` forms, which turn back rather than leave the month. A weekday is a working day of the locale the rule is asked in, never a fixed Monday to Friday.

```elixir
iex> Tempo.Cron.parse("0 9 31W * *")
{:ok, ~o"R/../P1M/FL31D(modified-nearest)rT9H0MN"}
```

**Why.** One part that rolls is simpler than a family of conditional rules, and it is the operation holidays need as well. Working weeks differ: in some territories the week is Sunday to Thursday. A rule that hard-coded Monday to Friday would be wrong there, so the days come from the locale (the `:locale` option, or the territory in force).

### A cron expression with no start (decision 11)

**The question.** A cron expression has no start. What start does a rule read from one have?

**The alternatives.** No start, as an RRULE with no `DTSTART`; a fixed start (it was the first minute of 2000); the present moment.

**Tempo's choice.** No start. It needs `:from` or `:within` before it has occurrences.

```elixir
iex> Tempo.Cron.parse("0 9 * * 1")
{:ok, ~o"R/../P1M/FL1KT9H0MN"}
```

**Why.** A fixed start is an invented fact, and the present moment makes reading text depend on the clock. A rule with no start is what the text says, and it is the same as an RRULE read with none.

### How often a recurrence repeats and how long it lasts (decision 149)

**The question.** `R4/2018-01-01/P1D/F3M` has two durations, a day and three months. Which does it repeat by?

**The alternatives.**

* The interval's, as a recurrence with no rule does, the `F3M` being read and left out.

* The rule's, the interval being the length of each occurrence.

**The choice.** The rule's. A recurrence with no `F` frequency repeats by its interval, as before.

```elixir
iex> Enum.to_list(~o"R4/2018-01-01/P1D/F3M")
[~o"2018Y1M1D", ~o"2018Y4M1D", ~o"2018Y7M1D", ~o"2018Y10M1D"]
```

> *"A **day**, every **three months**, four times from the first of January."*

**Why.** It is what ISO 8601-2 §13 says of the two, and it keeps apart what an RRULE keeps apart: `FREQ` and `INTERVAL` are how often, and an event's `DURATION` is how long.

## Time zones and offsets

Tempo holds an hour, a minute or a day in a named zone as the time that zone's clock shows it, and a time shift written beside a zone (`+02:00[Europe/Paris]`) as saying which of two showings is meant. These decisions are where that rule met the edges of the time zone database.

### An hour a clock shows in two parts (decision 30)

**The question.** On 5 April 2026 the Chatham Islands' clock goes back from 03:45 to 02:45. It shows 02:00 to 03:00, then 03:00 to 03:45, then 02:45 to 03:00 a second time, then 03:00 to 04:00. What is the value of the hour from 02:00 at the second showing's offset, `T02+12:45`?

**The alternatives.**

* The part of the hour the clock shows at that offset: fifteen minutes, from 02:45.

* The sixty minutes from "02:00 at +12:45", which the clock never showed as 02:00, overlapping the hours before it.

* A walk of the day yields an interval for a partial showing, so that a walk of hours gives values and intervals.

**Tempo's choice.** The part the clock shows. A shift the zone never has within the unit is refused, unless `offset: :use` takes the moment it gives (decision 108).

```elixir
iex> {:ok, second_showing} = Tempo.from_iso8601("2026-04-05T02+12:45[Pacific/Chatham]")
iex> Tempo.duration(second_showing)
~o"PT15M"
```

**Why.** An hour in a zone is what the zone's clock shows of it, and the hours of a day should not overlap. Most zones change by whole hours at the start of an hour, where the question does not arise; Chatham's change at 03:45 by an hour is where "an hour is what the clock shows" and "a shift gives the moment" disagree, and the first is the law.

### A time of day the clock shows twice, or skips, within a period (decision 36)

**The question.** On 1 November 2026 Chicago's clock shows 01:30 twice, an hour apart. What does a selection of 01:30 in that day give, and what does a daily rule at 01:30 give that day? And on 8 March, when 02:30 is never shown?

**The alternatives.**

* One answer for selections and rules alike: a reading shown twice within the period is its first showing, as a value written `2026-11-01T01:30[America/Chicago]` is read.

* Every moment the clock shows it for a selection, and the first showing for a rule.

* Every moment the clock shows it, everywhere, so that a daily rule has two occurrences that day.

**Tempo's choice.** The first. A reading the clock skips is no value. An interval that starts at one is what the clock shows of it: from half past two to four begins at three on the night the clock goes from two to three (decision 153). Each end of an interval is a time of day too: from half past two to a quarter past two ends the next day, on the night two o'clock comes twice as on any other (decision 157). The second showing is kept only where a period holds it and not the first, as an hour of an hourly rule does, so an hourly rule still gives each hour that passes. A value with a list of times names each of them once, as the time written alone does (decision 164).

```elixir
iex> Tempo.members(~o"2026Y11M1DT1H{0,30}M[America/Chicago]")
{:ok, [~o"2026Y11M1DT1H0M[America/Chicago]", ~o"2026Y11M1DT1H30M[America/Chicago]"]}
iex> {:ok, half_past_one} = Tempo.selection(hour: 1, minute: 30)
iex> Tempo.select(~o"2026-11-01[America/Chicago]", half_past_one)
{:ok, ~o"{2026Y11M1DT1H30M}[America/Chicago]"}
iex> {:ok, hourly} = Tempo.RRule.parse("FREQ=HOURLY;COUNT=4", from: ~o"2026-11-01T00:30[America/Chicago]")
iex> Enum.map(hourly, &Tempo.to_iso8601!/1)
["2026Y11M1DT0H30M/T0H31M[America/Chicago]", "2026Y11M1DT1H30M/T1H31M[America/Chicago]", "2026Y11M1DT1H30MZ-6H0M/T1H31MZ-6H0M[America/Chicago]", "2026Y11M1DT2H30M/T2H31M[America/Chicago]"]
```

**Why.** It is how Tempo already reads a value written to that time, and it is what RFC 5545 §3.3.5 says of a local time that occurs twice. Having a selection answer one way and the same selection inside a rule another would make one written form mean two things. On a time that does not occur RFC 5545 contradicts itself: §3.3.10 says such instances "MUST be ignored", and later that they are read by the offset before the gap. Tempo follows the first, which needs no invented time.

### Where a day's step lands on a change of the clock (decision 97)

**The question.** A day after 02:30 on 28 March 2026 in Amsterdam is 02:30 on the 29th, a reading the clock skips as it goes forward. A day after 02:30 on 24 October is 02:30 on the 25th, which the clock shows twice. Which moments are they?

**The alternatives.**

* Read the landed reading by the offset before the change: half past two becomes half past three, and a reading shown twice is its first showing.

* Refuse the step onto a skipped reading.

* Land on the moment the clock goes forward, three o'clock.

**Tempo's choice.** The first. Years, months, weeks and days step the calendar and keep the reading of the clock; hours, minutes and seconds are elapsed time.

```elixir
iex> Tempo.shift(~o"2026-03-28T02:30[Europe/Amsterdam]", day: 1)
{:ok, ~o"2026Y3M29DT3H30M[Europe/Amsterdam]"}
iex> Tempo.shift(~o"2026-10-25T21:30[Europe/Amsterdam]", day: -1)
{:ok, ~o"2026Y10M24DT21H30M[Europe/Amsterdam]"}
```

**Why.** A selection asks which moments have a reading, and of a skipped reading the answer is none (decision 36). A shift asks where a value moves to, and refusing it would fail a valid value and a valid duration twice a year. Java's `ZonedDateTime.plusDays` and JavaScript Temporal's default disambiguation answer the same way, as RFC 5545 §3.3.5 reads a local time that does not occur. Elixir's `DateTime.shift/3` counts a day as twenty-four hours instead, so a day back from 21:30 on 25 October is 22:30 there.

### Saying how to read a skipped or repeated reading (decision 109)

**The question.** A value written to a reading the clock skips is refused (decision 36), one written to a reading it shows twice is its first showing, and a shift lands Temporal's way (decision 97). A caller who means half past two on the morning New York springs forward, or the second half past one as it falls back, has no way to say so. Should they?

**The alternatives.**

* Leave it: a skipped reading is an error to correct, and a written shift names a showing.

* Take Temporal's `disambiguation` option, with its `compatible` default, everywhere.

* Take the option on reading, building, placing in a zone and shifting, and keep each one's default as it is.

**Tempo's choice.** The third. `:disambiguation` is `:compatible`, `:earlier`, `:later` or `:reject`, on `Tempo.from_iso8601/2`, `Tempo.new/1`, `Tempo.in_zone/3` and `Tempo.shift/3`. With none, reading and building refuse a skipped reading and take the first showing of a repeated one, and a shift lands as `:compatible` does.

```elixir
iex> {:error, %Tempo.ZoneError{reason: :gap}} =
...>   Tempo.from_iso8601("2026-03-08T02:30[America/New_York]")
iex> Tempo.from_iso8601("2026-03-08T02:30[America/New_York]", disambiguation: :earlier)
{:ok, ~o"2026Y3M8DT1H30M[America/New_York]"}
iex> {:error, %Tempo.ZoneError{reason: :fold}} =
...>   Tempo.from_iso8601("2026-11-01T01:30[America/New_York]", disambiguation: :reject)
```

**Why.** What cannot be is refused, never silently another value (law 7), so a reading the clock skips stays an error unless the caller says what it means; the option lets them say it, in the words Temporal uses. The error names the two offsets and the option, so the way out is in the message. Rules and selections are not given the option: they ask which moments have a reading, and of a skipped one the answer is none.

### Rounding to an increment (decision 110)

**The question.** `Tempo.round/2` rounds to the nearest whole unit, and `Tempo.trunc/2` takes the unit a value starts in. "The nearest quarter hour" and "bill to the next quarter hour" had no expression. How is an increment written, and which are allowed?

**The alternatives.**

* An `:increment` option beside the unit, as Temporal's `roundingIncrement`.

* A duration of one unit in place of the unit: `~o"PT15M"`.

**Tempo's choice.** The duration, with a `:rounding` option on `Tempo.round/3`: `:nearest` (the default), `:later` or `:earlier`. An increment divides the next coarser unit and is counted from its start: seconds and minutes by a divisor of 60, hours of 24, months of 12, and years by any number, counted from year 0. Days and weeks have no fixed count in a month or a year, so they round by one.

```elixir
iex> Tempo.round(~o"2026-06-15T10:37", ~o"PT15M")
{:ok, ~o"2026Y6M15DT10H30M"}
iex> Tempo.round(~o"2026-06-15T10:31", ~o"PT15M", rounding: :later)
{:ok, ~o"2026Y6M15DT10H45M"}
iex> Tempo.trunc(~o"2026-08-16", ~o"P3M")
{:ok, ~o"2026Y7M"}
```

**Why.** A duration reads as what it is, fifteen minutes, where a bare 15 beside `:minute` is a number to decode, and it keeps magic numbers out of examples. In a named zone the multiples are readings of its clock, so a two-hourly boundary on the night the clock goes back is two o'clock, three hours after midnight, and one the clock skips is read after the change, as a shift lands (decision 97). The rounding words are the ones `:disambiguation` uses for the same directions.

### The units a difference is written in (decision 111)

**The question.** `Tempo.duration/2` counts the time between two values in one unit, the finer of the two they are written to, so noon to noon across New York's spring change is `PT1380M`. How does a caller ask for hours, or for days, and rebalance a duration in hand?

**The alternatives.**

* `:largest` and `:smallest` options, as Temporal and Jiff take them.

* A `:units` list naming every unit the result may hold.

**Tempo's choice.** `:largest` and `:smallest` on `Tempo.duration/3`, what is left below the smallest dropped, and `:largest` on `Tempo.Duration.canonical/2`. With no options both are as they were.

```elixir
iex> noon = ~o"2026-03-07T12:00[America/New_York]"
iex> next_noon = ~o"2026-03-08T12:00[America/New_York]"
iex> Tempo.duration(noon, next_noon, largest: :hour)
{:ok, ~o"PT23H"}
iex> Tempo.duration(noon, next_noon, largest: :day)
{:ok, ~o"P1D"}
iex> Tempo.duration(~o"2026-01-31", ~o"2026-03-15", largest: :month)
{:ok, ~o"P1M15D"}
iex> Tempo.Duration.canonical(~o"PT1500M", largest: :hour)
{:ok, ~o"PT25H"}
```

**Why.** Years, months, weeks and days are the calendar's and are counted by stepping the calendar from the start, as a shift steps it, so a day is a day however long its clock runs and a month on from 31 January is 28 February; hours, minutes and seconds are the elapsed time left. Weeks are counted only when asked for, as Temporal counts them. Truncating below the smallest is what Temporal and Jiff do for a difference by default; rounding one can be added with the words `Tempo.round/3` uses.

### A step finer than an interval's end (decision 162)

**The question.** `~o"2026-06-15/2026-06-17"` is three days, read through the 17th. An hour on, does it end an hour after the 17th begins or an hour after it closes?

**The decision.** An hour after it closes: the step moves the moment the end closes at, so the interval keeps its length. It is the same for a month moved by a day, for a recurrence's end, and for an interval written at a finer unit. A quarter moved by a month is the month it begins in, since no quarter begins there.

```elixir
iex> Tempo.shift(~o"2026-06-15/2026-06-17", hour: 1)
{:ok, ~o"2026Y6M15DT1H/18DT1H"}
iex> Tempo.shift(~o"2026-06/2026-08", day: 1)
{:ok, ~o"2026Y6M2D/9M1D"}
iex> Tempo.at_resolution(~o"2026-06/2026-08", :day)
{:ok, ~o"2026Y6M1D/8M31D"}
iex> Tempo.shift(~o"2026Y1q", month: 1)
{:ok, ~o"2026Y2M"}
```

**Why.** Moving an interval changes where it is and not how long it is. Moving the start of its last day dropped that day: three days an hour on were 48 hours.

### The end of a recurrence takes its start's time shift (decision 140)

**The question.** A recurrence starts at 00:30 at `+02:00` and ends on the 5th. The end says no offset. Which 5th is it: the one where the recurrence starts, or the one at UTC, which ends two hours later?

**What the standards say.** ISO 8601-1 §5.5.1 has the end of an interval take the time shift of its start where it is written with none. It bounds a repeating interval by a count alone, so of an end after the cadence, which is Tempo's extension, it says nothing.

**Tempo's choice.** The one where the recurrence starts, as for an interval. An end with a shift of its own keeps it.

```elixir
iex> daily = ~o"R/2026-01-01T00:30+02:00/P1D/2026-01-05"
iex> Tempo.IntervalSet.count(Tempo.to_interval!(daily))
5
```

**Why.** "Every day until the 5th", said by someone at `+02:00`, is five days there, and their sixth is no part of it.

### A time shift that disagrees with its zone (decisions 33 and 108)

**The question.** RFC 9557 §3.4 gives `2022-07-08T00:14:07+00:00[!Europe/London]` as its example: London was at +01:00 that day, so the offset and the zone disagree. With the critical flag `!` an application MUST act on that; without it, it MAY. `Z` in place of the offset asserts no local time, so `…Z[Europe/London]` never disagrees. What does Tempo do?

**The alternatives.**

* Refuse the critical case, and take the moment the shift gives otherwise.

* Refuse every disagreement, critical or not, and let the caller say which moment to take, as JavaScript's Temporal does with its `offset` option.

* Take the moment the shift gives always, and record that the critical case is not acted on.

**Tempo's choice.** Refuse every disagreement by default, with an `:offset` option on `Tempo.from_iso8601/2` and `Tempo.new/1` to resolve one: `:use` takes the moment the shift gives, `:prefer` takes the reading on the zone's clock where the zone does not have the shift, and `:ignore` reads every reading by the zone. `+00:00` is held apart from `Z` so that the two can be told apart. Tempo took the first alternative until decision 108 (2026-11-16).

```elixir
iex> {:error, %Tempo.ZoneError{reason: :inconsistent}} =
...>   Tempo.from_iso8601("2022-07-08T00:14:07+00:00[Europe/London]")
iex> Tempo.from_iso8601("2022-07-08T00:14:07+00:00[Europe/London]", offset: :use)
{:ok, ~o"2022Y7M8DT1H14M7SZ1H0M[Europe/London]"}
iex> {:ok, _moment} = Tempo.from_iso8601("2022-07-08T00:14:07Z[!Europe/London]")
```

**Why.** A value that kept the shift's moment was read again by its reading and its zone wherever it was moved, so an hour added to a stored meeting at `12:00-02:00[America/Sao_Paulo]`, written before Brazil dropped daylight saving, moved it two hours. A text that says two moments is refused rather than read as one of them; a caller holding stored text whose zone has changed says which it meant. The end of an interval written to a clock unit is a boundary, and may carry the offset of the clock that ran up to it: `02:00+02:00/03:00+02:00[Europe/Paris]` is Paris's summer hour on the night its clock goes back. `+00:00` says "the local time is UTC's" and `Z` says "no local time is asserted"; they are the same moment, but only one of them can disagree with a zone, so Tempo keeps them apart and writes each back as it was read.

### Relative words for a floating value beside a zoned one (decision 32)

**The question.** Every other operation refuses a floating value (one with no zone) beside a zoned one, with a `Tempo.FrameError`. May `Tempo.to_relative_string/2` count one from the other? Its default reference is the current second of UTC, so the answer decides whether `Tempo.to_relative_string(~o"2026-06-16")` works at all.

**The alternatives.**

* Answer, counting the floating value on the zoned one's clock.

* Answer for dates and refuse a floating time of day.

* Refuse always, so that every floating value needs a floating reference.

**Tempo's choice.** Answer, on the zoned one's clock. It is the one place a floating value stands beside a zoned one.

```elixir
iex> Tempo.to_relative_string(~o"2026-06-16", from: ~o"2026-06-15T23:30[Europe/Paris]")
{:ok, "tomorrow"}
```

**Why.** A floating date has no zone of its own, so the day after the day the reference's clock shows is what a person means by "tomorrow". Refusing would make the default reference an error for the commonest values.

### A set of rules in two calendars (decision 40)

**The question.** One expression is in one calendar. How then does a set hold Saudi Arabia's holidays, Islamic rules beside Gregorian ones?

**The alternatives.**

* Convert a rule as a rule: a recurrence with no end converted to another calendar is still selected in its own, and each of its occurrences is read in the other. A set brings such a member to its calendar so.

* Let a set of recurrences hold several calendars, its occurrences read in its first member's: the same mechanics, as an exception to the rule.

* Refuse, and keep a set for each calendar, combined by the caller within a window.

**The choice.** Convert a rule as a rule.

```elixir
iex> eid = Tempo.every!(~o"P1Y", select: [month: 10, day: 1], calendar: Calendrical.Islamic.UmmAlQura)
iex> national_day = Tempo.every!(~o"P1Y", select: [month: 9, day: 23])
iex> {:ok, holidays} = Tempo.RecurrenceSet.new([national_day, eid])
iex> Tempo.to_interval(holidays, within: ~o"2026")
{:ok, ~o"{2026Y3M20D,2026Y9M23D}"}
```

**Why.** The rule stays whole: every span the set gives is in the set's calendar, so one calendar to an expression holds where it matters, in the spans a caller sees. Converting an endless rule had been refused, since its occurrences cannot all be listed; read this way it needs none listed, and every rule converts. What such a set cannot have is ISO 8601 text, since a member's own calendar would be written inside the expression, and the writer says so.

### No leap seconds (decision 90)

**The question.** Whether a span's length counts the leap seconds UTC has inserted.

**The alternatives.** Keep the table of the 27 leap seconds inserted from 1972 to 2016 and count them on request; count none.

**The choice.** Count none. Every minute is sixty seconds, past and future.

```elixir
iex> Tempo.duration(~o"2016-12-31T23:59:00Z/2017-01-01T00:01:00Z")
~o"PT120S"
```

**Why.** [Resolution 5 of the 28th CGPM (2026)](https://www.bipm.org/en/cgpm-2026/resolution-5) makes UTC continuous from 20 May 2027, so no leap second is inserted again. A length on the clock is what POSIX time and Elixir's own types count, and a table that would never grow is not worth the elapsed-time answer it gave for the years before.

### When a day begins (decision 91)

**The question.** A day of the Hebrew or an Islamic calendar begins at sunset, the evening before. Where is that worked out, and what does a caller name to have such a day placed on the UTC line?

**The alternatives.** Work it out in Tempo; let the caller name a place, a zone and a boundary (sunset, nightfall, an 18:00 evening); let the calendar name them.

**The choice.** The calendar names them, and Calendrical works them out. `Tempo.day_start/1` places each day from the sunset it begins at to the sunset it ends at, at the calendar's own place: Jerusalem for the Hebrew calendar, Mecca for Umm al-Qura and RGSA, Cairo for the observational calendar.

```elixir
iex> {:ok, passover} = Tempo.day_start(~o"5786Y7m15D[u-ca=hebrew]")
iex> Tempo.to_iso8601(passover)
{:ok, "5786Y7M14DT18H58M30S/15DT18H59M10S[Asia/Jerusalem][u-ca=hebrew]"}
```

**Why.** When a day begins is calendar maths, which is Calendrical's, with the sunset Astro's. A day start is calendar-relative, as everything else is: the caller names the calendar, and its place and boundary come with it. A day that begins at another place's sunset is a day of a calendar defined for that place.

### The Bengali date rules (decision 92)

**The question.** Bangladesh revised its Bangla calendar in 1987 and again in 2019. Which of them is a `bengali-revised` date of date-holidays' grammar read in?

**The alternatives.** The 2019 revision, the calendar as it is kept now; the composite of the two, each in its own time (`Calendrical.Bangla`); the 1987 rules.

**The choice.** The 1987 rules, `Calendrical.Bangla.Revised1987`.

```elixir
iex> {:ok, victory_day} = Tempo.DateRule.parse("bengali-revised 9-2")
iex> {:ok, in_2026} = Tempo.to_interval(victory_day, within: ~o"2026")
iex> Tempo.IntervalSet.map(in_2026, &Tempo.to_calendar!(&1, Calendar.ISO))
[~o"2026Y12M16D"]
```

**Why.** date-holidays writes Bangladesh's national days in the 1987 rules, in which each falls on the Gregorian day it is kept on: Victory Day, the 16th of December, is 2 Poush. The 2019 revision made it 1 Poush, so in either of the others the rule would fall a day late from 2019. A rule is a date of the calendar its dataset writes it in.

### A Gregorian year filter on a date of another calendar (decision 112)

**The question.** date-holidays keeps Ethiopia's Timkat as `julian 01-06 in odd years`, its odd years Gregorian. A rule of another calendar is a recurrence in that calendar's years, so which years does the filter count?

**The alternatives.** Count the calendar's years from the fixed offset at which the date falls in a Gregorian year, and refuse a date whose Gregorian year moves; or keep the Gregorian years as a second expression, the recurrence intersected with them.

**The choice.** The first. The offset is checked in every year of the rule, years 1 to 9999 where it has no end.

```elixir
iex> {:ok, timkat} = Tempo.DateRule.parse("julian 01-06 in odd years")
iex> timkat
~o"R/..o/P1Y/FL1M6DN[u-ca=julian]"
iex> {:ok, in_years} = Tempo.to_interval(timkat, within: ~o"2026/2027")
iex> Tempo.IntervalSet.map(in_years, &Tempo.to_calendar!(&1, Calendar.ISO))
[~o"2027Y1M19D"]
```

**Why.** It keeps one expression in one calendar, a plain recurrence its readers and writers already handle. The Julian 6th of January falls in the Gregorian year of its own number in every year from 1 to 9999, so an odd Gregorian year is an odd Julian one. Where a date's Gregorian year moves, as the Julian 25th of December's does and every Islamic date's, no filter of the calendar's years is the same, and the rule is refused rather than read as another.

## Seasons

There are two kinds of season. A meteorological season is aligned to months: spring is March to May in the north and September to November in the south. An astronomical season is aligned to days: the northern spring runs from the March equinox to the day before the June solstice. ISO 8601-2 numbers seasons 21 to 24 as spring, summer, autumn and winter, and 25 to 32 as the same seasons of the northern and southern hemispheres; Tempo reads the first four as meteorological and the rest as astronomical.

### What a season is (decisions 19, 20, 22 and 159)

**The question.** What span is a season?

**The alternatives.** The design taken up had three parts: seasons 21 to 24 as meteorological seasons, whole months, with the hemisphere taken from a territory; seasons 25 to 32 as astronomical seasons, from an equinox or a solstice to the next; and a season with no territory to give it a hemisphere as a named error. The alternatives were to build all of it, to build the astronomical seasons alone, or to read and write seasons and nothing more.

**Tempo's choice.** All of it. A season 21 to 24 has the months of the territory's hemisphere, given by `:territory`, `:locale`, `Tempo.in_territory/2`, or the territory in force. A season 25 to 32 runs from the day of its equinox or solstice, as Astro computes it, to the day before the next.

```elixir
iex> Tempo.to_interval(~o"2026-21", territory: :AU)
{:ok, ~o"2026Y9M/11M"}
```

**Why.** Season 21 is a different span in Sydney and London, so it cannot be one span without a territory, and a guess would be wrong for half the world. The months of a meteorological season are a convention, not a computation, so they are held in Tempo rather than asked of a calendar library. An astronomical season is a computation, and is computed.

**What follows from the kind.** A meteorological season is said, measured and cut in months, and an astronomical one in days: July to December and the northern summer have July and August in common by the one, and 1 July to 22 September by the other.

```elixir
iex> {:ok, summer} = Tempo.in_territory(~o"2026-22", :GB)
iex> Tempo.intersection(summer, ~o"2026-07/2026-12")
{:ok, ~o"{2026Y7M/8M}"}

iex> Tempo.intersection(~o"2026-26", ~o"2026-07/2026-12")
{:ok, ~o"{2026Y7M1D/9M22D}"}
```

### The order of two seasons in an interval (decisions 22 and 25)

**The question.** Autumn comes before spring south of the equator. Is `2026-23/2026-21`, autumn to spring, read?

**The alternatives.**

* Keep the order of the numbers, as EDTF's test corpus does (it lists `2012-24/2012-21` as invalid), and write a southern interval as months.

* Read any order, and hold the interval to its order once it has a hemisphere.

* Read any order only where a territory is named as the text is read.

**Tempo's choice.** The third.

```elixir
iex> Tempo.from_iso8601("2026-23/2026-21", territory: :AU)
{:ok, ~o"2026Y3M/11M"}
iex> {:error, %Tempo.IntervalEndpointsError{reason: :order}} = Tempo.from_iso8601("2026-23/2026-21")
```

**Why.** With a territory the text has a meaning, March to November in Australia, and refusing it would make a southern user write months. Without one the order cannot be checked, and EDTF's corpus is kept: the bare text stays an error.

## Calendars

Tempo does no calendar arithmetic of its own: a month's length, a leap year, a solar term and a date in another calendar are answered by [Calendrical](https://hexdocs.pm/calendrical), and by Localize for `Calendar.ISO`.

### One calendar behaviour (decisions 6 and 8)

**The question.** Who owns the contract a calendar meets, given that Elixir's `Calendar.ISO` has none of the callbacks Tempo needs?

**The alternatives.**

* A private adapter in Tempo that knows each calendar library's functions.

* A second, smaller behaviour published by Calendrical for Tempo's needs.

* Swap `Calendar.ISO` for a conforming module wherever a value enters Tempo.

**Tempo's choice.** None of the three: one behaviour, defined by Calendrical, that every calendar conforms to, including the module of Localize that answers for `Calendar.ISO`. Inside Tempo every calendar question goes through one hidden module, and a test fails if any other module names a calendar module.

**Why.** One contract means a calendar written by anyone works in Tempo if it meets the behaviour, with no table in Tempo to extend. Calendrical depends on Localize, so the behaviour cannot live in Localize. Keeping every question in one module of Tempo means the remaining knowledge of particular calendars (which module answers for `Calendar.ISO`, the Gregorian for a solar term) is in one place, to be revisited.

### A solar term of a value with no calendar (decision 7)

**The question.** Which calendar reckons a solar term, such as `qingming`, for a value in the default calendar, which has no astronomy?

**The alternatives.** Ask the Gregorian calendar of Calendrical, which reckons the terms at the traditional reference meridian; make it an error unless a calendar is written; have another module with astronomy answer for `Calendar.ISO`.

**Tempo's choice.** Ask the Gregorian.

```elixir
iex> Tempo.Event.date("qingming", 2026)
{:ok, ~D[2026-04-05]}
```

**Why.** A solar term is a moment in the year, and the Gregorian calendar has the same years and days as `Calendar.ISO`. Refusing a question whose answer is not in doubt would make every caller name a calendar to ask it.

## Words and conversion

### The unit relative words count in (decision 31)

**The question.** When no `:unit` is given, in which unit does `Tempo.to_relative_string/2` count the difference between an expression and its reference?

**The alternatives.**

* The largest unit of which a whole one lies between the two, and never a unit finer than the expression is written to.

* The first unit the two differ in. It gives "next year" for two minutes across midnight on New Year's Eve, and "5 months ago" for the year 2026 from 15 June 2026.

* Refuse, so that every call names a unit.

**Tempo's choice.** The first.

```elixir
iex> Tempo.to_relative_string(~o"2026-01-01T00:01", from: ~o"2025-12-31T23:59")
{:ok, "in 2 minutes"}
iex> Tempo.to_relative_string(~o"2026-02-01", from: ~o"2026-01-31")
{:ok, "tomorrow"}
iex> Tempo.to_relative_string(~o"2026", from: ~o"2026-06-15")
{:ok, "this year"}
```

**Why.** It says what a person would say. A year is asked about as a year, so the year a day is in is "this year", which follows from the law that a value's resolution is its meaning. A year, a quarter, a month, a week and a day are counted by the calendar's own periods, and an hour, a minute and a second by those that pass, so that the hours across a change of the clock are the hours that elapse.

### The members of a set with exclusions (decisions 105 and 106)

**The question.** `{2026-06,2026-07,^2026-06-15}` is June and July, but not the 15th of June. What are its members, and what becomes of the exclusion when the set is moved or rewritten?

**The alternatives.**

* Its members with what the exclusion covers taken out: a member it falls inside is the pieces either side of it, written to the exclusion's resolution.

* The entries written without `^`, June whole, the exclusion applying only to the time the set covers.

**Tempo's choice.** The first. A shift moves the exclusion with the members; a truncation, a rounding or a change of resolution rewrites the members and leaves the exclusion as written.

```elixir
iex> Tempo.members(~o"{2026-06,2026-07,^2026-06-15}")
{:ok, [~o"2026Y6M1D/14D", ~o"2026Y6M16D/30D", ~o"2026Y7M"]}
iex> Tempo.shift(~o"{2026-06-01/2026-06-30,^2026-06-15}", ~o"P1Y")
{:ok, ~o"{2027Y6M1D/30D,^2027Y6M15D}"}
```

**Why.** A member is the time it stands for, and the set does not stand for the 15th: counting June whole would make the members, their count and a table of them disagree with the time the set covers. Truncating the exclusion with the members would turn June less a day into nothing at all.

### A set as a table (decision 107)

**The question.** Livebook shows tabular data as a table. Which expressions are tables, and what are their columns?

**The alternatives.**

* Sets alone, the `{...}` form.

* Every expression whose `Enum` yields members, when it has an end: a set, a one-of set, a recurrence with a count or an end, a value with a list.

* Every expression, a single value as a table of one row.

**Tempo's choice.** The second. Each member is a row of its `from`, its `to` and a column for each key of the members' metadata, so a year of holidays shows each holiday's dates and name.

**Why.** Those expressions are all read as their members, and a table of them is a table of those members. A single value is one thing rather than a list of one, and an expression with no end has no last row.

### A struct of the caller's as an operand (decisions 101 to 104)

**The question.** A caller holds a `%Booking{check_in, check_out}`, or Elixir's own `Date` and `DateTime`. Must they copy it into a `%Tempo{}` before relating it to a schedule, and how do they find it again in an answer?

**The alternatives.**

* A protocol of one function, `Tempo.Intervallic.to_tempo/1`, giving any expression, read wherever two expressions are compared or combined; the caller's struct put in the expression's metadata, which the operations that keep members keep.

* A protocol of two ends, `from/1` and `to/1`, which can say only a span.

* Every public function accepting the protocol, so that a booking shifted by a day comes back a `%Tempo{}`.

**Tempo's choice.** The first, with Elixir's `Date`, `Time`, `NaiveDateTime`, `DateTime` and `Date.Range` implementing it as `Tempo.from_elixir/2` reads them.

```elixir
iex> Tempo.overlaps?(~D[2026-06-15], ~o"2026-06")
true
iex> Tempo.relation(~D[2026-06-15], ~D[2026-06-16])
:meets
```

**Why.** A booking may be a day, a span or a set, and one function says each. Relations, predicates, sorting and set operations take two things the caller already holds, where conversion is friction; a function that transforms a value answers a `%Tempo{}` whatever it is given, so there the caller converts with `to_tempo/1` and knows what comes back. The metadata the set operations already keep carries the booking through without a second mechanism.

### An interval of dates as an Elixir value (decision 12)

**The question.** `Tempo.from_elixir/2` reads a `Date.Range`. Does `Tempo.to_elixir/1` give one back?

**The alternatives.** A `Date.Range` for an interval whose two ends are dates, and an error for anything else; a `Date.Range` for a month or a year too; no `Date.Range` at all.

**Tempo's choice.** The first.

```elixir
iex> Tempo.to_elixir(~o"2026-06-15/2026-06-20")
{:ok, Date.range(~D[2026-06-15], ~D[2026-06-20])}
```

**Why.** An interval written to two dates holds both of them, as a `Date.Range` does, so the two are the same six days and convert both ways. A month converted to a range of its days would read back as a span of days, a different expression from the month, so it stays an error.

### A span of one period as an Elixir value (decision 124)

**The question.** A day a recurrence falls on is a span of one day, which `inspect/1` shows as the day (decision 115). Does `Tempo.to_date/1` take it as the day?

**The alternatives.** Each of `to_date/1`, `to_time/1`, `to_naive_datetime/1` and `to_datetime/1` takes a span of exactly one period, of any resolution, as the value it is shown as; only `to_date/1` takes one, and only of a day; or all refuse it, and the documentation says so.

**Tempo's choice.** The first. `Tempo.to_elixir/1` is unchanged: a span of one day is still the `Date.Range` of it (decision 12), and a span of one hour is still an error.

```elixir
iex> {:ok, in_2027} = Tempo.to_interval(~o"R/../P1Y/FL11M4K4IN", within: ~o"2027")
iex> {:ok, [thanksgiving]} = Tempo.members(in_2027)
iex> thanksgiving
~o"2027Y11M25D"
iex> Tempo.to_date(thanksgiving)
{:ok, ~D[2027-11-25]}
```

**Why.** What is shown as a value converts as one, so a reader who copies what `inspect/1` printed gets what they see. The test is the one `inspect/1` uses, so the two cannot drift apart. `to_elixir/1` answers by the expression's form, and an interval of two dates is a range.

## Building expressions

### An hour or a minute left out of a value (decision 148)

**The question.** `2018Y8M8DT30M` names a day and a minute and no hour. Which hour is it?

**The alternatives.**

* Every hour, so that it is twenty-four values, as the same minute is in a selection.

* Midnight's, the hour left out being zero.

**The choice.** Midnight's, in a value with something coarser written. A selection's minute is of each hour, and a minute alone (`T30M`) is of whatever it is asked of.

```elixir
iex> ~o"2018Y8M8DT30M"
~o"2018Y8M8DT0H30M"
iex> Tempo.select(~o"2026-06-15T14", ~o"T30M")
{:ok, ~o"{2026Y6M15DT14H30M}"}
```

**Why.** ISO 8601-2 §7.10 reads a component left out of a written date and time as zero where it can be, with this expression as its example. Its rules for a selection (§12) count minutes in an hour, whichever hour that is.

### How a built expression composes (decisions 45, 46 and 47)

**The question.** Each builder made a whole expression in one call from keyword parts: `Tempo.every/2` took the cadence, the start, the end and the selection at once. How does an expression said a piece at a time, every week, on Mondays, at nine, from June, ten times, get built?

**The alternatives.**

* Steps that refine the one struct: each takes an expression, or the result of the step before, and returns a result; an error passes through to the end, and every step's result is an expression built as its text reads.

* The same steps returning the bare expression and raising where a part cannot be built.

* Steps that gather a plan, made into an expression by a final `build/1`, the steps not themselves expressions.

And where the steps live: in a module the caller imports, `Tempo.Builder`, so that they are short English words beside `Tempo.at/2` and `Tempo.on/2` without colliding with them, or in `Tempo` under other names. And what they refine: any expression where they have a meaning, or recurrences and selections only.

**The choice.** Steps that refine the one struct and pass an error on, in `Tempo.Builder`, refining any expression where they have a meaning.

```elixir
iex> import Tempo.Builder
iex> every(:week)
...> |> on(:monday)
...> |> at(hour: 9)
...> |> starting(~o"2026-06-01")
...> |> times(10)
{:ok, ~o"R10/2026Y6M1D/P1W/FL1KT9HN"}
iex> ~o"2026-06"
...> |> on(:monday)
...> |> at(hour: 9)
{:ok, ~o"2026Y6ML1KT9HN"}
```

**Why.** One struct means every step can return a real expression: the pipeline can stop at any step and what it holds is usable, inspectable and writable, which a plan is not. A result passed on keeps Tempo's contract of returning its errors while still reading as one pipeline, and a value holds a selection as a recurrence does, so `on` and `at` mean one thing in both. The steps are English words because the test of an example is that it reads as a sentence a product manager would say.

### Two values made one (decision 160)

**The question.** `Tempo.at(~o"10M", ~o"5D")` was `~o"10M5D"`, and with the two the other way round `~o"10M"`: where neither had a year the first given was the coarser, and what did not fit beneath it was left out. A unit both named was taken from one of them, so `~o"2026-10-05T09"` at `~o"10M"` lost its day and its hour. What is the answer in the other order, and where the two disagree?

**The decision.** Either order gives one answer, and nothing is dropped. The coarser value is the one the other is placed on, whichever comes first. A unit both name is written once where they agree on it, and is a `Tempo.FrameError` where they do not; so are two zones, two shifts, and a date named two ways, by its month and by its week.

```elixir
iex> Tempo.at(~o"5D", ~o"10M")
{:ok, ~o"10M5D"}

iex> {:error, %Tempo.FrameError{reason: {:both_name, :month}}} = Tempo.at(~o"10M5D", ~o"11M")

iex> {:error, %Tempo.FrameError{reason: :two_ways}} = Tempo.at(~o"2026-02", ~o"2q")
```

The last is refused because a month written after a quarter is counted in it: `~o"2026Y2q2M"` is May, and `~o"2026-02"` is February.

### What no year has is refused (decision 161)

**The question.** `~o"2026Y34M10M"`, the tenth month of the second quarter of 2026, was refused as it was read, and `~o"34M10M"` was not: with no year, a unit was held to what a whole year has. Is a value with no year held to what it is counted in?

**The decision.** It is. A value is read where any year of its calendar has it and refused where none does. The week 53 and the 91st day of a first quarter are read, since some years have them; the week 54, the tenth month of a quarter and a sixth week of June are errors. A week of a month whose year is known is one the month has.

```elixir
iex> {:error, %Tempo.InvalidDateError{}} = Tempo.from_iso8601("34M10M")
iex> {:error, %Tempo.InvalidDateError{}} = Tempo.from_iso8601("54W")
iex> Tempo.from_iso8601("53W")
{:ok, ~o"53W"}
```

**Why.** A value that no year can place selects nothing and is in no window, and says so only by its silence. The thirtieth of February with no year was already refused for that reason.

### An interval from several starts, some too late (decision 163)

**The question.** `~o"2018Y5M{1,20}D/2018Y5M11D"` starts on the 1st or the 20th and ends on the 11th. `2018-05-20/2018-05-11` is refused as it is read, since it ends before it starts. What is the interval with both starts?

**The decision.** The starts that make an interval: the 1st through the 11th. Where none does, the interval is an error, as the single one is.

```elixir
iex> Tempo.members(~o"2018Y5M{1,20}D/2018Y5M11D")
{:ok, [~o"2018Y5M1D/11D"]}
iex> Tempo.members(~o"2015-02-27/2015-02-X8")
{:ok, [~o"2015Y2M27D/28D"]}
iex> {:error, %Tempo.IntervalEndpointsError{reason: :order}} = Tempo.from_iso8601("2018Y5M{12..20}D/2018Y5M11D")
```

**Why.** A list or an unspecified digit names the values that exist: the 31st of each month is only of the months that have one. An interval that runs backwards does not exist either, and one kept as a member was counted, measured and intersected as though it did.

### What a value says of itself (decisions 49, 50 and 51)

**The question.** A value can be uncertain or approximate, hold a group ("the second three months"), or leave a unit unspecified. Which of these are steps of the builder?

**The alternatives.** For marks: `uncertain/2` and `approximate/2`, or one `qualified/3` step taking the mark; an interval's ends marked before they are joined, or in place by an option. For groups: a `grouped/3` step, or groups left to `Tempo.new/1`. For the rarer shapes: a step for an unspecified unit only, or steps for masks, margins and significant digits too.

**The choice.** `uncertain/2` and `approximate/2`, marking the whole value or the units named, the two together `%`, and an interval's ends marked before they are joined; `grouped/3`; and `some/2` for an unspecified unit, with masks, margins and significant digits built by `Tempo.new/1`.

```elixir
iex> import Tempo.Builder
iex> ~o"2026-06-15"
...> |> uncertain()
...> |> approximate()
{:ok, ~o"2026Y6M15D%"}
iex> grouped(~o"2026", 2, month: 3)
{:ok, ~o"2026Y2G3MU"}
```

**Why.** Each step says a word a person says ("uncertain", "approximately", "the second three months", "some day"), and each makes the form the reader makes for the text that says it. A mark belongs to a value, so an interval's are given to its ends, as ISO 8601-2 writes them. The rarer shapes are left where their held form is already: a step for each would be a word nobody reaches for.

### A decade or a century before other units (decision 71)

**The question.** ISO 8601-2 writes a decade and a century alone (`196J`, `16C`). Tempo reads one before finer units, filling the years between. What is a year written after one, and a decade after a century?

**The alternatives.** A year after a decade or a century is a year it names, checked when it is read; or it is a place within it (`202J6Y` the sixth year); or neither is read beside other units.

**The choice.** A year after a decade or a century is a year it names, and one it does not name is an error where it is read or built; a decade after a century is an error.

```elixir
iex> Tempo.from_iso8601("202J2026Y")
{:ok, ~o"202J2026Y"}
iex> {:error, %Tempo.InvalidDateError{unit: :year}} = Tempo.from_iso8601("202J2035Y")
iex> {:error, %Tempo.InvalidDateError{unit: :decade}} = Tempo.from_iso8601("20C3J")
```

**Why.** It keeps what the gap filling already gives (`202J6M` is each June of the 2020s) and reads a year as the year it says. A decade after a century named nothing a reader could say, and expanding one did not finish.

## Errors

### An argument that is no expression (decision 39)

**The question.** What does a function answer when it is given something that is not a Tempo expression at all: `nil`, a string, a `Date`?

**The alternatives.**

* Return a named error, `{:error, %Tempo.ConversionError{reason: :not_an_expression}}`, from every function.

* Raise `FunctionClauseError`, as most Elixir functions do for an argument of the wrong type, and leave the type to Dialyzer.

* Leave each function to answer as it happens to.

**The choice.** A named error. A function that returns its errors returns it; a function that answers a bare value raises it, as it raises its other errors. The rule holds in every public module and for every argument: a unit that is not one, or a function that is none, is an `ArgumentError`.

```elixir
iex> Tempo.trunc(~D[2026-06-15], :month)
{:error, %Tempo.ConversionError{value: ~D[2026-06-15], reason: :not_an_expression}}
```

**Why.** Every function answers every shape of expression or returns an error that names what is wrong, and an argument of the wrong type is one more shape. A `FunctionClauseError` names the clauses that did not match, which says nothing to a caller who passed a `Date` where Tempo wanted its own value. A predicate raises rather than returns the error because `Enum.filter(values, &Tempo.overlaps?(&1, june))` would read an `{:error, _}` tuple as true.

### The errors of a computed event (decision 52)

**The question.** What does `Tempo.Event.date/3` return when it cannot give a date: an event no one knows, a zone that is none, a year the astronomy does not reach, or a reason of an application's own resolver?

**The alternatives.** Name the error in `date/3`; change the resolver behaviour so a resolver returns an exception; leave the bare reasons.

**The choice.** Name it in `date/3`: a `Tempo.InvalidDateError` with `unit: :event` and the reason, or a `Tempo.ZoneError` for a zone.

```elixir
iex> {:error, %Tempo.InvalidDateError{reason: {:unknown_event, "brigadoon"}}} =
...>   Tempo.Event.date("brigadoon", 2026)
```

**Why.** The reader already names an unknown event so, and an application's resolver keeps the simple `{:error, reason}` it was written to.

### A predicate that cannot answer (decision 53)

**The question.** What does `Tempo.workday?/2` answer for a month, which is many days?

**The alternatives.** Raise, as the other predicates do; return the error.

**The choice.** Raise. `Enum.filter(days, &Tempo.workday?(&1, :US))` would read an `{:error, _}` tuple as true.

### Truncating to a season or a traditional month (decision 54)

**The question.** Which season is 15 June in, and which traditional month is a Hebrew date given with ordinal months?

**The alternatives.** A named error unless the value is written in the unit; compute the answer.

**The choice.** A named error, `{:not_written_in, unit}`, from `trunc/2`, `round/2` and `at_resolution/2`.

```elixir
iex> {:error, %Tempo.ConversionError{reason: {:not_written_in, :season}}} =
...>   Tempo.trunc(~o"2026-06-15", :season)
```

**Why.** A date is in summer in London and in winter in Sydney, and the answer was the month, a value of another unit. Where a value is extended to a unit on another axis than its own, as a month to its weeks, Tempo answers with the period of that unit it starts in, as `trunc/2` does: June 2026 at the week is the week of 1 June.

### A length that runs back, and an end on another line (decisions 155 and 156)

**The question.** What is an interval whose length is negative, `T09/PT-3H`? And what is a recurrence that starts at nine with no zone and ends at nine UTC?

**The alternatives.** For the length: the three hours before nine; an error. For the end: read it on the start's clock; an error.

**The choice.** An error for each, the one two written ends give.

```elixir
iex> {:error, %Tempo.IntervalEndpointsError{reason: :order}} = Tempo.from_iso8601("T09/PT-3H")
iex> {:error, %Tempo.FrameError{}} = Tempo.from_iso8601("R/2026-06-15T09/P1D/2026-06-20T09Z")
```

**Why.** An interval runs from its start to its end, and one that ends first is refused however its end is written; the three hours before nine are `PT3H/T09`. A recurrence is one expression on one line, as an interval is. An iCalendar `UNTIL` in UTC beside a start with no zone is read on the start's clock, since calendars write it on all-day events.

## Decisions about the project

Some decisions concern the project rather than the meaning of a date, and are recorded here briefly:

* The version of the redesign is 2.0. A 2.0 had been developed and never published.

* OTP 27 is the oldest supported.

* The engine under `lib/tempo/core/` is not public API. Its modules are hidden from the documentation, and the types a caller sees are in `Tempo`.

* Four functions of Tempo 1.6 are not rebuilt: `merge`, `from_date_range` and `season`, and the interval module's `through`.

* The test suite that compared every answer with the published 1.6 was retired once every difference was classified. Its corpus remains, feeding a check that every function answers every shape of expression or returns a named error.

* The companion package `tempo_network` may call Tempo's hidden calendar module, as work of the same project.

* `tz` is a dependency, and Tempo asks it for a zone's rules where the application configures no time zone database (decision 77). A database configured under `:ex_tempo` or `:elixir` is asked instead, Elixir's own UTC-only default aside, so an application that prefers another keeps it; Tempo sets no global database of its own. `Tempo.time_zone_database/0` names the one it asks, so a companion reads a zone as Tempo does rather than repeating the rule (decision 82).

* The time zone database is read once, as Tempo's supervision tree starts, and each zone's changes are built into a table then; a database configured, or a zone update to the database package, afterwards is Tempo's once Tempo restarts. A host that supervises Tempo itself lists `Tempo.Supervisor` and sets `runtime: false` (decision 96).

## Related reading

* [ISO 8601 conformance](iso8601-conformance.md) says what Tempo reads of ISO 8601-1, ISO 8601-2 and RFC 9557, and lists Tempo's own extensions.

* [RFC 5545 RRULE conformance](rfc5545_rrule_conformance.md) goes through a recurrence rule part by part.

* [Set operations](set-operations.md) covers the set algebra the first section's decisions refine.

* [Falsehoods programmers believe about time](falsehoods.md) collects the edges these decisions were made at.
