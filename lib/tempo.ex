defmodule Tempo do
  @moduledoc """
  Time as intervals, not instants.

  Every Tempo expression denotes an ordered set of half-open spans on the
  time line: a value (`2026-06`), an interval (`2026-06-01/2026-07-01`), a
  recurrence (`R5/2026-06-15/P1D`), a set of them (`{2026-06,2026-08}`), or
  one of several (`[2026,2027]`). One struct holds every form, with one
  calendar, one zone and the caller's metadata; `Tempo.Duration` is the one
  companion, a length with no place on the time line.

  See `plans/architecture-redesign.md` for the model: nine laws every
  module holds to, and the forms below.

  ## Errors

  A function that can fail returns `{:ok, value}` or `{:error, exception}`,
  and a constructor, a conversion, a parser and a set operation each have a
  `!` form that raises. A predicate, an accessor and `compare/3`
  answer a bare value (a boolean, a part, `:lt`), and raise their errors, so
  that an error is never read as an answer.

  An argument that should be an expression and is not one (`nil`, a string,
  a `Date`) is a `Tempo.ConversionError` with reason `:not_an_expression`,
  returned or raised as the function's other errors are. Text given to a
  reader that is not a string is an `ArgumentError`, and a zone that is not
  a string a `Tempo.ZoneError`.

  """

  alias Tempo.Algebra
  alias Tempo.Allen
  alias Tempo.Build
  alias Tempo.Children
  alias Tempo.ConversionError
  alias Tempo.DayStart
  alias Tempo.Disambiguation
  alias Tempo.Duration
  alias Tempo.Expand
  alias Tempo.Explain
  alias Tempo.Format
  alias Tempo.FrameError
  alias Tempo.Interop
  alias Tempo.InvalidCalendarError
  alias Tempo.Limit
  alias Tempo.Measure
  alias Tempo.Offset
  alias Tempo.Operand
  alias Tempo.Options
  alias Tempo.Order
  alias Tempo.Parts
  alias Tempo.Placed
  alias Tempo.Reader
  alias Tempo.Scale
  alias Tempo.Season
  alias Tempo.Select
  alias Tempo.Shift
  alias Tempo.Spans
  alias Tempo.Text
  alias Tempo.Unit
  alias Tempo.Validate
  alias Tempo.Workdays
  alias Tempo.Writer
  alias Tempo.Zone
  alias Tempo.ZoneError

  # The options of the set operations: a window to place their operands in, and whose metadata a result carries.
  @set_options [:within, :metadata]
  @words_options [:locale, :format, :within, :number_system, :prefer, :except]
  @relative_options [:from, :unit, :format, :locale, :numeric]
  # No unit asked is the largest of which a whole one lies between the two.
  @relative_units [nil, :year, :quarter, :month, :week, :day, :hour, :minute, :second]
  @difference_units [:year, :month, :week, :day, :hour, :minute, :second]
  # The days a week can be counted from by `day_of_week/2`, each at the
  # index of its number (Monday 1, Sunday 7).
  @week_starts [:default, :monday, :tuesday, :wednesday, :thursday, :friday, :saturday, :sunday]

  # The units and parts of a value with no date, which a value moved to
  # another calendar keeps as they are (`Tempo.to_calendar/2`).
  @calendar_free [:day_of_week, :hour, :minute, :second, :microsecond]
  @free_parts [:instance, :window, :roll | @calendar_free]

  @enforce_keys [:form]
  defstruct form: nil,
            calendar: Tempo.Calendar.default(),
            zone: nil,
            shift: nil,
            qualifications: nil,
            metadata: %{}

  # An argument a function takes as an expression: a `%Tempo{}`, or a
  # duration, which a function answers for or refuses by name. Anything else
  # is `:not_an_expression`, returned as a function's other errors are, or
  # raised by one that answers a bare value (decision 39).
  defguardp is_expression(value) when is_struct(value, __MODULE__) or is_struct(value, Duration)

  defp not_an_expression(value) do
    {:error, ConversionError.exception(value: value, reason: :not_an_expression)}
  end

  # A unit a value is written in, as `trunc/2`, `round/2` and
  # `at_resolution/2` take one.
  defp a_unit(unit) do
    if unit in Unit.order() do
      :ok
    else
      {:error, ArgumentError.exception("#{inspect(unit)} is not a unit of a value")}
    end
  end

  # A unit a span is walked or counted at: a unit, or a part of a second
  # to a precision.
  defp a_walk_unit({:microsecond, precision}) when precision in 1..6 do
    :ok
  end

  defp a_walk_unit(unit) do
    a_unit(unit)
  end

  @spec not_an_expression!(term()) :: no_return()
  defp not_an_expression!(value) do
    raise(ConversionError.exception(value: value, reason: :not_an_expression))
  end

  defp not_text(value) do
    {:error, ArgumentError.exception("text to read is a string, not #{inspect(value)}")}
  end

  defp not_a_zone(value) do
    {:error, ZoneError.exception(zone: value, reason: :unknown)}
  end

  @typedoc "A unit a value is written in, or a label a day carries."
  @type unit ::
          :century
          | :decade
          | :year
          | :month
          | :week
          | :day
          | :hour
          | :minute
          | :second
          | :microsecond
          | :day_of_week
          | :day_of_year
          | :quarter
          | :season
          | :traditional_month

  @typedoc """
  A value's units, coarsest first, each with what it holds.
  """
  @type units :: [{unit(), held()}]

  @typedoc """
  The parts of a selection (`L…N`): the units selected, each with what it
  holds; `instance`, `event`, `roll`, `window`, and a nested `selection`.
  """
  @type selection :: [{unit() | :instance | :event | :roll | :window | :selection, term()}]

  @typedoc """
  What a unit holds in a written value: a whole number; a list of whole
  numbers and ranges, a negative counting from the end; a mask of digits,
  `:x` for one unspecified; `:any`, a unit unspecified (`X*`); a number
  with its significant digits or its margin of error; a traditional leap
  month. A group is a unit of its own, `:group`, holding the nth group, or
  several, and the length it counts in: `{2, [month: 3]}` is `2G3MU`, the
  second three months.
  """
  @type held ::
          integer()
          | [integer() | Range.t()]
          | {:mask, [0..9 | :x | :negative]}
          | :any
          | {pos_integer() | [pos_integer() | Range.t()], [{unit(), pos_integer()}]}
          | {integer(), [significant: pos_integer()]}
          | {integer(), [margin: pos_integer()]}
          | {integer(), :leap}

  @typedoc """
  The zone of an expression: a name the zone database knows, or a fixed
  offset from UTC in minutes, with RFC 9557's critical flag.
  """
  @type zone :: %Zone{name: String.t() | nil, offset: integer() | nil, critical: boolean()}

  @typedoc "A written time shift: whole hours, minutes and seconds, the sign on the first that is not zero."
  @type shift :: [{:hour, integer()} | {:minute, integer()} | {:second, integer()}]

  @typedoc """
  What an expression is, as written.

  * `{:value, units}` — a written value, its units coarsest first, each with
    what it holds (`t:held/0`).

  * `{:span, from, to}` — an interval: two ends, each a value, a duration
    (one of the two) or `:open`.

  * `{:every, first, bound, rule}` — a recurrence: the span of its first
    occurrence, how many (a count, `:infinity`, or a value it runs until) and
    the repeat rule applied in each period, if any.

  * `{:all, members}` — all of several expressions: a written set, an interval
    set, a recurrence set, the result of a set operation.

  * `{:one, members}` — one of several expressions, which has readings and no
    spans.

  * `{:when, member, conditions}` — a member with the conditions
    `Tempo.RecurrenceSet.keep_when/2`, `move_when/2` and `drop_when/2`
    express.

  """
  @type form ::
          {:value, units()}
          | {:span, t() | Duration.t() | :open, t() | Duration.t() | :open}
          | {:every, t(), pos_integer() | :infinity | t(), selection() | nil}
          | {:all, [t()] | Enumerable.t()}
          | {:one, [t()]}
          | {:when, t(), [term()]}

  @typedoc """
  A mark that a component is uncertain (`?`), approximate (`~`) or both (`%`),
  held for each unit it qualifies.
  """
  @type qualifications :: %{optional(unit()) => :uncertain | :approximate | :both} | nil

  @type t :: %__MODULE__{
          form: form(),
          calendar: module(),
          zone: zone() | nil,
          shift: shift() | nil,
          qualifications: qualifications(),
          metadata: map()
        }

  @typedoc "The error every function returns in an `{:error, reason}` tuple."
  @type error :: Exception.t()

  # ── Reading and writing ───────────────────────────────────────────────

  @doc """
  Reads an ISO 8601, ISO 8601-2, EDTF or RFC 9557 text into an expression.

  ### Arguments

  * `text` is the text to read.

  * `calendar_or_options` is the calendar module a text that names none is
    read in, or a keyword list of options. The default is `Calendar.ISO`.

  ### Options

  * `:calendar` is the calendar module a text that names none is in, never
    a CLDR calendar type such as `:hebrew`. A text that names its calendar
    (`[u-ca=hebrew]`) is read in that one.

  * `:profile` is the kind of text the caller declares it to be: `:date`,
    `:time`, `:datetime`, `:interval` or `:duration`. A text of another
    kind is an error, where without a profile it would be read as the kind
    it is.

  * `:territory` is the territory a meteorological season (21 to 24) is
    given its months in as it is read, as `in_territory/2` takes it; with
    none, and no `:locale`, a season is read as its code.

  * `:locale` is a locale whose territory is used as `:territory` is.

  * `:overflow` is `:refuse`, the default, or `:carry`. ISO 8601-2's
    Amendment 1 (2025) lets a value be written with a part out of its range,
    meaning the date it carries to: with `:carry`, `2018Y13M` is January 2019
    and `2020Y2M59D` is 30 March 2020. With `:refuse` such a value is a
    `Tempo.InvalidDateError`, so that a mistyped date is not read as another.
    A negative day counts back from the end of its month either way.

  * `:offset` says what a time shift means beside a zone that does not have
    it at that reading, such as `2020-01-15T12:00-02:00[America/Sao_Paulo]`
    written before Brazil dropped daylight saving (RFC 9557 §3.4). With
    `:reject`, the default, it is a `Tempo.ZoneError`. With `:use` it is
    the moment the shift gives, shown on the zone's clock (`11:00-03:00`).
    With `:prefer` a shift the zone does not have is dropped and the reading
    is read by the zone (`12:00`). With `:ignore` every shift beside a named
    zone is dropped, so a reading shown twice is its first showing.

  * `:disambiguation` says what a reading with no time shift means where
    the zone's clock skips it or shows it twice. With none, a skipped
    reading (`02:30` as New York springs forward) is a `Tempo.ZoneError`
    and a repeated one (`01:30` as it falls back) is its first showing.
    `:compatible` reads a skipped reading after the change by its length
    (`03:30`) and a repeated one at its first showing; `:earlier` reads a
    skipped reading before the change (`01:30`); `:later` reads a skipped
    reading after it and a repeated one at its second showing; `:reject`
    refuses both. A day, or an hour only part of which is skipped, is a
    period the clock runs through and is read as it is.

  ### Returns

  * `{:ok, expression}`, a `t:t/0`, or a `t:Tempo.Duration.t/0` for a
    duration.

  * `{:error, exception}` when the text cannot be read (`Tempo.ParseError`),
    names a date the calendar does not have (`Tempo.InvalidDateError`), a zone
    the database does not know or a time shift the zone does not have then
    (`Tempo.ZoneError`), an interval whose ends are out of order
    (`Tempo.IntervalEndpointsError`), or a calendar that is not a calendar
    module (`Tempo.InvalidCalendarError`).

  ### Examples

      iex> Tempo.from_iso8601("2026-06-15")
      {:ok, ~o"2026-06-15"}

      iex> Tempo.from_iso8601("2026Y6M15D")
      {:ok, ~o"2026-06-15"}

      iex> Tempo.from_iso8601("P1Y2M")
      {:ok, ~o"P1Y2M"}

      iex> Tempo.from_iso8601("2026-06-15", profile: :date)
      {:ok, ~o"2026-06-15"}

      iex> {:error, %Tempo.ParseError{}} = Tempo.from_iso8601("2026-06-15T10:30", profile: :date)

      iex> {:error, %Tempo.InvalidDateError{}} = Tempo.from_iso8601("2026-02-30")

      iex> Tempo.from_iso8601("2026-02-30", overflow: :carry)
      {:ok, ~o"2026-03-02"}

      iex> {:error, %Tempo.ZoneError{reason: :inconsistent}} =
      ...>   Tempo.from_iso8601("2020-01-15T12:00-02:00[America/Sao_Paulo]")

      iex> Tempo.from_iso8601("2020-01-15T12:00-02:00[America/Sao_Paulo]", offset: :use)
      {:ok, ~o"2020Y1M15DT11H0MZ-3H0M[America/Sao_Paulo]"}

      iex> {:error, %Tempo.ZoneError{reason: :gap}} =
      ...>   Tempo.from_iso8601("2026-03-08T02:30[America/New_York]")

      iex> Tempo.from_iso8601("2026-03-08T02:30[America/New_York]", disambiguation: :compatible)
      {:ok, ~o"2026Y3M8DT3H30M[America/New_York]"}

      iex> {:error, %Tempo.ParseError{}} = Tempo.from_iso8601("tomorrow")

  """
  @spec from_iso8601(String.t(), module() | keyword()) ::
          {:ok, t() | Duration.t()} | {:error, error()}
  def from_iso8601(text, calendar_or_options \\ [])

  def from_iso8601(text, calendar) when is_binary(text) and is_atom(calendar) do
    Reader.read(text, calendar: calendar)
  end

  def from_iso8601(text, _calendar_or_options) when not is_binary(text) do
    not_text(text)
  end

  # What is neither a calendar module nor a list of options is a calendar
  # given as something else, such as a CLDR calendar type in a string.
  def from_iso8601(_text, other) when not is_list(other) do
    {:error, InvalidCalendarError.exception(calendar: other)}
  end

  def from_iso8601(text, options) do
    with :ok <-
           Options.check(
             options,
             [:calendar, :profile, :territory, :locale, :overflow, :offset, :disambiguation],
             "Tempo.from_iso8601/2"
           ),
         :ok <- overflow_named(Keyword.get(options, :overflow, :refuse)),
         :ok <- offset_named(Keyword.get(options, :offset, :reject), "Tempo.from_iso8601/2"),
         :ok <- disambiguation_named(options[:disambiguation], "Tempo.from_iso8601/2"),
         {:ok, territory} <- territory_named(options) do
      read_options =
        Keyword.take(options, [:calendar, :profile, :overflow, :offset, :disambiguation])

      Text.read(text, [territory: territory] ++ read_options)
    end
  end

  defp overflow_named(overflow) when overflow in [:refuse, :carry] do
    :ok
  end

  defp overflow_named(other) do
    {:error,
     ArgumentError.exception(
       "Tempo.from_iso8601/2 takes overflow: :refuse or :carry, not #{inspect(other)}"
     )}
  end

  defp disambiguation_named(disambiguation, function) do
    if is_nil(disambiguation) or disambiguation in Disambiguation.modes() do
      :ok
    else
      {:error,
       ArgumentError.exception(
         "#{function} takes disambiguation: :compatible, :earlier, :later or :reject, " <>
           "not #{inspect(disambiguation)}"
       )}
    end
  end

  defp offset_named(offset, function) do
    if offset in Offset.modes() do
      :ok
    else
      {:error,
       ArgumentError.exception(
         "#{function} takes offset: :reject, :use, :prefer or :ignore, not #{inspect(offset)}"
       )}
    end
  end

  @doc """
  Reads a text as `from_iso8601/2` does, returning the expression or raising.

  ### Arguments

  * The arguments are those of `from_iso8601/2`.

  ### Options

  * The options of `from_iso8601/2`.

  ### Returns

  * What `from_iso8601/2` returns as `{:ok, answer}`, the answer alone. The
    error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> Tempo.from_iso8601!("2026-06")
      ~o"2026-06"

  """
  @spec from_iso8601!(String.t(), module() | keyword()) :: t() | Duration.t()
  def from_iso8601!(text, calendar_or_options \\ []) do
    case from_iso8601(text, calendar_or_options) do
      {:ok, expression} -> expression
      {:error, exception} -> raise exception
    end
  end

  @doc """
  Writes an expression or a duration as ISO 8601 text, in the explicit form
  of ISO 8601-2 (`2026Y6M15D`) that every expression has.

  A span is written as it was read (law 9): an end that was abbreviated is
  abbreviated again, and a date end is the date the interval runs through.
  Every span is written in full, so the text reads back as the span:
  `inspect/1` alone shows a span of one period as that period (decision
  115).

  ### Arguments

  * `expression` is a `t:t/0` or a `t:Tempo.Duration.t/0`.

  ### Returns

  * `{:ok, text}`.

  * `{:error, %Tempo.Iso8601EncodeError{}}` for a struct built by hand with
    parts in two calendars or two zones, which has no one text.

  ### Examples

      iex> Tempo.to_iso8601(~o"2026-06-15")
      {:ok, "2026Y6M15D"}

      iex> Tempo.to_iso8601(~o"2026-06-15T10:30Z")
      {:ok, "2026Y6M15DT10H30MZ"}

      iex> Tempo.to_iso8601(~o"2026-06-01/2026-06-30")
      {:ok, "2026Y6M1D/30D"}

  """
  @spec to_iso8601(t() | Duration.t()) :: {:ok, String.t()} | {:error, error()}
  def to_iso8601(expression) when is_expression(expression) do
    Writer.to_iso8601(expression)
  end

  def to_iso8601(other) do
    not_an_expression(other)
  end

  @doc """
  Writes an expression as `to_iso8601/1` does, returning the text or raising.

  ### Arguments

  * The arguments are those of `to_iso8601/1`.

  ### Returns

  * What `to_iso8601/1` returns as `{:ok, answer}`, the answer alone. The
    error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> Tempo.to_iso8601!(~o"P1Y2M")
      "P1Y2M"

  """
  @spec to_iso8601!(t() | Duration.t()) :: String.t()
  def to_iso8601!(expression) do
    case to_iso8601(expression) do
      {:ok, text} -> text
      {:error, exception} -> raise exception
    end
  end

  @doc """
  Reads a text written in ISO 8601 or in a locale's own words.

  ISO 8601 is read first, with the whole grammar `from_iso8601/2` reads. A
  text it does not describe is then read as the locale's words for a date,
  a time or a range of them (`"May 16, 2026"`, `"2:30 PM"`,
  `"May 5 – May 10, 2026"`), through `Calendrical.parse/2`, so one text
  field can take either form.

  ### Arguments

  * `text` is the text.

  * `options` is a keyword list of options.

  ### Options

  * `:locale` is the locale whose words are read; the default is
    Localize's. One named is also where a meteorological season (21 to 24)
    is given its months, as for `from_iso8601/2`.

  * `:territory` is as for `from_iso8601/2`.

  * `:calendar` is the calendar the text is read in.

  * `:profile` is as for `from_iso8601/2`, for the ISO 8601 reading.

  * `:reference_date` is the day two-digit years and partial dates are
    read against.

  ### Returns

  * `{:ok, expression}`.

  * `{:error, %Tempo.ParseError{}}` for a text that is neither.

  ### Examples

      iex> Tempo.parse("2026-06-15")
      {:ok, ~o"2026-06-15"}

      iex> Tempo.parse("May 16, 2026", locale: :en)
      {:ok, ~o"2026-05-16"}

      iex> Tempo.parse("15 juin 2026", locale: :fr)
      {:ok, ~o"2026-06-15"}

      iex> Tempo.parse("May 5 – May 10, 2026", locale: :en)
      {:ok, ~o"2026-05-05/2026-05-10"}

      iex> {:error, %Tempo.ParseError{}} = Tempo.parse("whenever")

  """
  @spec parse(String.t(), keyword()) :: {:ok, t() | Duration.t()} | {:error, error()}
  def parse(text, options \\ [])

  def parse(text, _options) when not is_binary(text) do
    not_text(text)
  end

  def parse(text, options) do
    with :ok <-
           Options.check(
             options,
             [:locale, :territory, :calendar, :profile, :reference_date],
             "Tempo.parse/2"
           ),
         {:ok, territory} <- territory_named(options) do
      Text.parse(text, Keyword.put(options, :territory, territory))
    end
  end

  @doc """
  `parse/2`, returning the expression or raising.

  ### Arguments

  * The arguments are those of `parse/2`.

  ### Options

  * The options of `parse/2`.

  ### Returns

  * What `parse/2` returns as `{:ok, answer}`, the answer alone. The
    error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> Tempo.parse!("15 June 2026", locale: :en)
      ~o"2026-06-15"

  """
  @spec parse!(String.t(), keyword()) :: t() | Duration.t()
  def parse!(text, options \\ []) do
    case parse(text, options) do
      {:ok, expression} -> expression
      {:error, exception} -> raise exception
    end
  end

  @doc """
  Reads a text that must be an ISO 8601 duration and nothing else: an
  iCalendar `DURATION`, a configured timeout. A date read where a duration
  was meant is an error here, where `from_iso8601/2` would succeed with a
  value of the wrong kind.

  ### Arguments

  * `text` is a string.

  ### Returns

  * `{:ok, duration}`, a `t:Tempo.Duration.t/0`.

  * `{:error, %Tempo.ParseError{}}` for any other text.

  ### Examples

      iex> Tempo.parse_duration("PT1H")
      {:ok, ~o"PT1H"}

      iex> {:error, %Tempo.ParseError{}} = Tempo.parse_duration("2026-06-15")

  """
  @spec parse_duration(String.t()) :: {:ok, Duration.t()} | {:error, error()}
  def parse_duration(text) when is_binary(text) do
    Text.read(text, profile: :duration)
  end

  def parse_duration(other) do
    not_text(other)
  end

  # ── Construction ──────────────────────────────────────────────────────

  @doc """
  Builds a value from its units. An hour or a minute left out above a finer
  unit is zero, as it is in text: a day and a minute are in its first hour.

  ### Arguments

  * `components` is a keyword list or a map of units (`:year`, `:month`,
    `:day`, `:week`, `:day_of_week`, `:day_of_year`, `:quarter`, `:season`,
    `:hour`, `:minute`, `:second`, `:microsecond`), in any order, each holding
    what a written unit holds (`t:held/0`); a `:microsecond` holds
    `{microseconds, digits}` as Elixir's `Time` does, or an integer, which
    is six digits. A `:day_of_week` is numbered from the day the value's
    weeks begin on, or is a day's name (`:friday`), numbered so in the
    value's calendar. These keys go beside them:

    * `:calendar` is the calendar the value is in. The default is
      `Calendar.ISO`.

    * `:zone` is the name of the value's time zone, as the database knows it.

    * `:shift` is the time shift, `[hour: 2]` for `Z2H`, `[hour: 0]` for `Z`,
      and `[hour: 0, minute: 0]` for `+00:00`, a local time at no offset.

    * `:offset` says what a `:shift` the `:zone` does not have then means, as
      `from_iso8601/2` takes it. The default, `:reject`, refuses it.

    * `:disambiguation` says what a reading means that the `:zone`'s clock
      skips or shows twice, as `from_iso8601/2` takes it.

    * `:qualifications` marks units of the value as ISO 8601-2's `?`, `~`
      and `%` do: a map of the unit to `:uncertain`, `:approximate` or
      `:both`, so `%{year: :uncertain}` is `2026?Y`.

    * `:metadata` is a map the caller keeps on the value. The default is `%{}`.

  ### Returns

  * `{:ok, value}`, a `t:t/0` whose units are ordered coarsest first.

  * `{:error, exception}` when a unit is not one a value has or two units
    name the same thing (an `ArgumentError`), when the calendar does not
    have the date (`Tempo.InvalidDateError`), when the calendar is not one
    (`Tempo.InvalidCalendarError`), or when the zone is not known
    (`Tempo.ZoneError`).

  ### Examples

      iex> Tempo.new(year: 2026, month: 6, day: 15)
      {:ok, ~o"2026-06-15"}

      iex> Tempo.new(day: 15, month: 6, year: 2026)
      {:ok, ~o"2026-06-15"}

      iex> Tempo.new(year: 2026, week: 24, day_of_week: 3)
      {:ok, ~o"2026-W24-3"}

      iex> Tempo.new(day_of_week: :friday, calendar: Calendrical.Hebrew)
      {:ok, ~o"6K[u-ca=hebrew]"}

      iex> Tempo.new(year: 2026, month: 6, day: 15, zone: "Europe/Paris")
      {:ok, ~o"2026-06-15[Europe/Paris]"}

      iex> Tempo.new(hour: 10, minute: 30, second: 45, microsecond: {500_000, 1})
      {:ok, ~o"T10:30:45.5"}

      iex> Tempo.new(year: 2020..2024)
      {:ok, ~o"{2020..2024}Y"}

      iex> Tempo.new(year: 2026, month: 6, qualifications: %{month: :approximate})
      {:ok, ~o"2026Y6~M"}

      iex> Tempo.new(year: 2026, group: {2, [month: 3]})
      {:ok, ~o"2026Y2G3MU"}

      iex> {:error, %Tempo.InvalidDateError{}} = Tempo.new(year: 2026, month: 13)

      iex> {:error, %ArgumentError{}} = Tempo.new(year: 2026, month: 6, week: 24)

      iex> {:error, %Tempo.ZoneError{}} = Tempo.new(year: 2026, zone: "Mars/Olympus")

      iex> {:ok, value} = Tempo.new(%{year: 2026, month: 6, day: 15})
      iex> value
      ~o"2026-06-15"

  """
  @spec new(keyword() | map()) :: {:ok, t()} | {:error, error()}
  def new(components) when is_map(components) and not is_struct(components) do
    components
    |> Map.to_list()
    |> new()
  end

  def new(components) when is_list(components) do
    {frame, units} =
      Keyword.split(components, [
        :calendar,
        :zone,
        :shift,
        :offset,
        :disambiguation,
        :qualifications,
        :metadata
      ])

    offset = Keyword.get(frame, :offset, :reject)
    disambiguation = Keyword.get(frame, :disambiguation)

    with :ok <- offset_named(offset, "Tempo.new/1"),
         :ok <- disambiguation_named(disambiguation, "Tempo.new/1"),
         {:ok, units} <-
           units
           |> Enum.map(&held_as_written/1)
           |> Unit.ordered(),
         {:ok, calendar} <-
           Tempo.Calendar.validate(Keyword.get(frame, :calendar, Tempo.Calendar.default())),
         units = Select.weekdays_named(units, calendar),
         {:ok, zone} <- zone_of(Keyword.get(frame, :zone)),
         {:ok, qualifications} <- qualifications_of(Keyword.get(frame, :qualifications), units) do
      value = %__MODULE__{
        form: {:value, units},
        calendar: calendar,
        zone: zone,
        shift: Keyword.get(frame, :shift),
        qualifications: qualifications,
        metadata: Keyword.get(frame, :metadata, %{})
      }

      value
      |> Build.zeros_filled()
      |> Offset.resolved(offset)
      |> Disambiguation.resolved(disambiguation)
      |> resolved_validated()
    end
  end

  def new(other) do
    {:error,
     ArgumentError.exception(
       "a value is built from a keyword list or a map of units, not #{inspect(other)}"
     )}
  end

  defp resolved_validated({:ok, value}) do
    Validate.run(value)
  end

  defp resolved_validated({:error, _exception} = error) do
    error
  end

  # A range alone is held as a list of it, as `{2020..2024}Y` is read.
  defp held_as_written({unit, %Range{} = range}) do
    {unit, [range]}
  end

  # An integer of microseconds is six digits of them, as `Time.new/4` reads one.
  defp held_as_written({:microsecond, microsecond}) when is_integer(microsecond) do
    {:microsecond, {microsecond, 6}}
  end

  defp held_as_written(part) do
    part
  end

  # A value's qualifications, each of a unit it has, as `?`, `~` and `%`
  # write them on that unit: `2026Y6~M` is `%{month: :approximate}`.
  defp qualifications_of(nil, _units) do
    {:ok, nil}
  end

  defp qualifications_of(qualifications, _units) when qualifications == %{} do
    {:ok, nil}
  end

  defp qualifications_of(%{} = qualifications, units) do
    held = Enum.map(units, fn {unit, _} -> unit end)

    case Enum.reject(qualifications, fn {unit, mark} ->
           unit in held and mark in [:uncertain, :approximate, :both]
         end) do
      [] ->
        {:ok, qualifications}

      [{unit, mark} | _] ->
        {:error,
         ArgumentError.exception(
           ":qualifications marks a unit the value has as :uncertain, :approximate or :both, " <>
             "not #{inspect(unit)} as #{inspect(mark)}"
         )}
    end
  end

  defp qualifications_of(other, _units) do
    {:error,
     ArgumentError.exception(
       ":qualifications is a map of a value's units to their marks, not #{inspect(other)}"
     )}
  end

  @doc """
  Builds a value as `new/1` does, returning the value or raising.

  ### Arguments

  * The arguments are those of `new/1`.

  ### Returns

  * What `new/1` returns as `{:ok, answer}`, the answer alone. The
    error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> Tempo.new!(year: 2026, month: 6)
      ~o"2026-06"

  """
  @spec new!(keyword() | map()) :: t()
  def new!(components) do
    case new(components) do
      {:ok, value} -> value
      {:error, exception} -> raise exception
    end
  end

  @doc """
  Builds a selection from its parts: what a repeat rule picks in each of its
  periods, and what `select/3` picks in each period of a base. It is the
  value ISO 8601-2 writes between `L` and `N`.

  ### Arguments

  * `parts` is a keyword list of the parts, in any order, each described
    under Parts.

  * `options` is a keyword list of options.

  ### Options

  * `:calendar` is the calendar the selection is in, whose weeks number its
    days of the week and count a part from their end: `day_of_week: -1` is
    the last day of a week of that calendar. The default is `Calendar.ISO`.

  ### Parts

  * `:month`, `:week`, `:day_of_year`, `:day`, `:day_of_week`, `:hour`,
    `:minute` and `:second` are each a whole number, a range, or a list of
    numbers and ranges. A negative number counts from the end of the period:
    `day: -1` is its last day. `:day_of_week` is numbered from the day the
    week begins on, Monday 1 in the Gregorian calendar, or is a day's name
    (`:monday` to `:sunday`), or a list of them, numbered in the selection's
    calendar; a selection given to a recurrence or a value of another
    calendar names the same days there.

  * `:instance` picks among everything the other parts select, by position:
    `2` the second, `-1` the last.

  * `:event` is the name of a day a calendar computes, one of
    `Tempo.Event.known/0`: `"easter"`.

  * `:traditional_month` is a month as a lunisolar calendar names it: its
    number, or `{5, :leap}` for the leap month after the fifth. It is
    written `5m` and `5+m`.

  * `:skip` is `:forward` or `:backward`: what is taken for a day or a
    month the selection names and a year lacks, the next there is (the
    first of March for a 29th of February) or the last before it (the
    28th). With none such a day is passed over. It is written `(forward)s`.

  * `:roll` moves each day the other parts select to a weekday, by one of
    the conventions of `roll_to_workday/3`: `:modified_nearest` is the
    weekday nearest the day and in its month. The weekdays are those of
    the locale the selection is asked in. It is written `(modified-nearest)r`.

  * `:selection` is a selection made first, as parts or as what this
    function returns; the other parts then select within what it gives. It
    says "the second Monday, at nine and at ten" where a position alone
    would count among the times as well.

  * `:window` is a `t:Tempo.Duration.t/0`, the length of what the nested
    `:selection` selects: `~o"P1D"` for the day after, `~o"-P7D"` for the
    week before.

  * `:all` is a list of selections, each as parts, whose values are taken
    together: `[[day_of_week: 1, instance: 2], [day_of_week: 3, instance:
    2]]` is the second Monday and the second Wednesday. The parts written
    after it select within each value, and a position counts among them
    all. It is Tempo's own, written `L{1K2I,3K2I}N`: ISO 8601-2 has one rule
    of a kind in a selection.

  ### Returns

  * `{:ok, selection}`, a `t:t/0` with no year.

  * `{:error, exception}`: an `ArgumentError` for a part a selection does
    not have, and a `Tempo.InvalidDateError` for an event no calendar knows.

  ### Examples

      iex> Tempo.selection(day_of_week: 1, instance: 2)
      {:ok, ~o"L1K2IN"}

      iex> Tempo.selection(day_of_week: :friday, instance: -1)
      {:ok, ~o"L5K-1IN"}

      iex> {:ok, christmas} = Tempo.selection(month: 12, day: 25)
      iex> Tempo.select(~o"2026/2027", christmas)
      {:ok, ~o"{2026-12-25,2027-12-25}"}

      iex> {:ok, last_weekday} = Tempo.selection(day_of_week: 1..5, instance: -1)
      iex> Tempo.select(~o"2026-06", last_weekday)
      {:ok, ~o"{2026-06-30}"}

      iex> {:ok, first_monday_and_last_friday} =
      ...>   Tempo.selection(all: [[day_of_week: 1, instance: 1], [day_of_week: 5, instance: -1]])
      iex> Tempo.select(~o"2026-06", first_monday_and_last_friday)
      {:ok, ~o"{2026-06-01,2026-06-26}"}

      iex> Tempo.selection([day_of_week: -1], calendar: Calendrical.Hebrew)
      {:ok, ~o"L-1KN[u-ca=hebrew]"}

      iex> {:error, %ArgumentError{}} = Tempo.selection(fortnight: 1)

  """
  @spec selection(keyword(), keyword()) :: {:ok, t()} | {:error, error()}
  def selection(parts, options \\ []) do
    Build.selection(parts, options)
  end

  @doc """
  Builds a recurrence from its cadence and what it is given: where it
  starts, how it ends, and what it selects in each repeat. It is what
  `R/start/cadence/F…` reads to, built from parts where a program would
  otherwise write that text to have it read.

  ### Arguments

  * `cadence` is the length of each repeat, a `t:Tempo.Duration.t/0` or its
    units: `~o"P1M"`, or `[month: 1]`.

  * `options` is a keyword list of options.

  ### Options

  * `:from` is where the recurrence starts, a `t:t/0` value. A set here is a
    domain: the rule is applied in each of its members
    (`~o"{2026Y..2030Y}"`). With none the recurrence has an open start and
    is placed by a `:within` window.

  * `:to` is where a recurrence counted back ends, a `t:t/0` value: its
    last repeat ends with it (`R5/P1M/2026-06-01`). A recurrence starts at
    `:from` or ends at `:to`, not both.

  * `:count` is how many occurrences it has.

  * `:until` is a `t:t/0` value it runs to. A recurrence ends by one of
    `:count` and `:until`, or has no end.

  * `:select` is what it selects in each repeat: the parts of a selection,
    or what `selection/1` returns. With none each repeat is an occurrence.
    A day of the week given by its name is numbered in the recurrence's
    calendar: `day_of_week: :friday` is `6K` in the Hebrew calendar, whose
    weeks begin on Sunday.

  * `:calendar` is the calendar of a recurrence with no `:from`
    (`R/../P1Y/FL7M1DN[u-ca=hebrew]`). One with a `:from` is in its start's.

  * `:years` keeps the years of its domain that are `:even`, `:odd`,
    `:leap` or `:common`: of every year where there is no `:from`
    (`R/..e`), or of the set given as `:from` (`R/{2017Y..}l`).

  * `:metadata` is a map the recurrence and every occurrence carry.

  ### Returns

  * `{:ok, recurrence}`, a `t:t/0` of the `:every` form, in the calendar and
    the zone of its start.

  * `{:error, exception}` as for `selection/1`, and an `ArgumentError` for a
    cadence, a start or an end of another kind.

  ### Examples

      iex> Tempo.every(~o"P1M", from: ~o"2026-01-01", select: [day_of_week: 1, instance: 2])
      {:ok, ~o"R/2026-01-01/P1M/FL1K2IN"}

      iex> Tempo.every(~o"P1Y", select: [month: 7, day: 1, day_of_week: :friday], calendar: Calendrical.Hebrew)
      {:ok, ~o"R/../P1Y/FL7M1D6KN[u-ca=hebrew]"}

      iex> {:ok, paydays} = Tempo.every([month: 1], from: ~o"2026-01-01", count: 3, select: [day: -1])
      iex> Enum.map(paydays, &Tempo.Interval.from/1)
      [~o"2026-01-31", ~o"2026-02-28", ~o"2026-03-31"]

      iex> {:ok, good_friday} =
      ...>   Tempo.every(~o"P1Y",
      ...>     select: [selection: [event: "easter"], window: ~o"-P7D", day_of_week: 5, instance: -1]
      ...>   )
      iex> good_friday
      ...> |> Tempo.to_interval!(within: ~o"2026")
      ...> |> Tempo.IntervalSet.map(&Tempo.Interval.from/1)
      [~o"2026-04-03"]

      iex> Tempo.every(~o"P1Y", from: ~o"{2026Y..2028Y}", select: [month: 7, day: 4])
      {:ok, ~o"R/{2026Y..2028Y}/P1Y/FL7M4DN"}

      iex> {:error, %ArgumentError{}} = Tempo.every(~o"P1D", count: 3, until: ~o"2026")

  """
  @spec every(Duration.t() | keyword(), keyword()) :: {:ok, t()} | {:error, error()}
  def every(cadence, options \\ []) do
    Build.every(cadence, options)
  end

  @doc """
  Builds a set one of whose members is meant: "in 1984, 1986 or 1988". It
  has readings and no spans, where the set `Tempo.IntervalSet.new/2` builds
  is all of its members.

  ### Arguments

  * `members` is a list of `t:t/0`, in one calendar and one zone.

  ### Returns

  * `{:ok, set}`, a `t:t/0` of the `:one` form.

  * `{:error, %ArgumentError{}}` for no members, or members in two
    calendars or two zones.

  * `{:error, %Tempo.FrameError{}}` for a floating member beside one at a
    time shift: a set lies on one line.

  ### Examples

      iex> Tempo.one_of([~o"1984", ~o"1986", ~o"1988"])
      {:ok, ~o"[1984,1986,1988]"}

      iex> {:ok, one_year} = Tempo.one_of([~o"1984", ~o"1986"])
      iex> Tempo.possibly?(:before, one_year, ~o"1985")
      true

  """
  @spec one_of([t()]) :: {:ok, t()} | {:error, error()}
  def one_of(members) do
    Build.one_of(members)
  end

  # ── Spans, members and walks ──────────────────────────────────────────

  @doc """
  The interval an expression denotes: a singular expression's one span, or
  a set of the spans of a plural one.

  A value is the span from itself through itself when written to a calendar
  unit, and to the next reading when written to a clock unit (law 3). A
  written interval has its duration end made a value, and an open end placed
  by the `:within` window if one is given. A recurrence, a set and a value
  with a set, a mask or a group in a unit are a set of the spans of their
  members, in order.

  A span of one period is shown by `inspect/1` as that period: the month as
  an interval is the span June through June, shown `~o"2026Y6M"` and written
  `2026Y6M/2026Y6M` by `to_iso8601/1` (decision 115).

  ### Arguments

  * `expression` is a `t:t/0`.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is the window an expression is bounded by: it bounds a
    sequence with no end of its own (a recurrence with no count), places a
    value with no year on each of its periods, and an interval with no year
    from each start it holds to the next reading of its end. A plural
    window (`~o"{2026,2028}Y"`) bounds by the stretch of its members and
    keeps what lies within one of them.

  * `:territory` is the territory a meteorological season (21 to 24) has its
    months in, as `in_territory/2` takes it. With none, and no `:locale`, such a season
    keeps its code and has its dates in the territory in force.

  * `:locale` is a locale whose territory is used as `:territory` is, and
    whose working week a rule that rolls a day to a weekday keeps to.

  ### Returns

  * `{:ok, interval}`, a `t:t/0` of the `:span` form, or of the `:all` form
    for a plural expression.

  * `{:error, %Tempo.ConversionError{}}` for a duration, a one-of set, a
    recurrence with no count and no window, a value with no year and no
    window, a window with no members or no end, or more than 10,000 members
    at once (the application's `:max_values_at_once`).

  ### Examples

      iex> Tempo.to_interval(~o"2026-06")
      {:ok, ~o"2026-06/2026-06"}

      iex> Tempo.to_interval(~o"2026-06-15T10")
      {:ok, ~o"2026-06-15T10/2026-06-15T11"}

      iex> Tempo.to_interval(~o"2026-06-01/P1M")
      {:ok, ~o"2026-06-01/2026-06-30"}

      iex> Tempo.to_interval(~o"2026Y{1,3}M")
      {:ok, ~o"{2026-01/2026-01,2026-03/2026-03}"}

      iex> Tempo.to_interval(~o"R3/2026-01-31/P1M")
      {:ok, ~o"{2026-01-31/2026-02-27,2026-02-28/2026-03-30,2026-03-31/2026-04-29}"}

      iex> Tempo.to_interval(~o"6M15D", within: ~o"2026")
      {:ok, ~o"2026-06-15/2026-06-15"}

      iex> night_shift = ~o"T22/T06"
      iex> Tempo.to_interval(night_shift, within: ~o"2026-06-01/2026-06-02")
      {:ok, ~o"{2026-06-01T22/2026-06-02T06,2026-06-02T22/2026-06-03T06}"}

      iex> christmas = ~o"R/../P1Y/FL12M25DN"
      iex> Tempo.to_interval(christmas, within: ~o"{2026,2028}Y")
      {:ok, ~o"{2026-12-25/2026-12-25,2028-12-25/2028-12-25}"}

      iex> {:error, %Tempo.ConversionError{reason: :bare_duration}} = Tempo.to_interval(~o"P1M")

      iex> {:error, %Tempo.ConversionError{reason: :unbounded}} = Tempo.to_interval(~o"R/2026-01-01/P1Y")

  """
  @spec to_interval(t() | Duration.t(), keyword()) :: {:ok, t()} | {:error, error()}
  def to_interval(expression, options \\ [])

  def to_interval(expression, options) when is_expression(expression) do
    with :ok <- Options.check(options, [:within, :territory, :locale], "Tempo.to_interval/2"),
         {:ok, expression} <- seasons_placed(expression, options) do
      spanned(expression, Keyword.take(options, [:within, :locale]))
    end
  end

  def to_interval(other, _options) do
    not_an_expression(other)
  end

  defp spanned(%Tempo.Duration{} = duration, _options) do
    {:error, ConversionError.exception(value: duration, reason: :bare_duration)}
  end

  defp spanned(%__MODULE__{form: {:every, first, :infinity, _}} = recurrence, options) do
    if Keyword.has_key?(options, :within) or domain?(first) do
      plural_interval(recurrence, options)
    else
      {:error, ConversionError.exception(value: recurrence, reason: :unbounded)}
    end
  end

  defp spanned(%__MODULE__{} = expression, options) do
    cond do
      Spans.singular?(expression) ->
        singular_interval(expression, options)

      not Keyword.has_key?(options, :within) and unbounded?(expression) ->
        {:error, ConversionError.exception(value: expression, reason: :unbounded)}

      true ->
        plural_interval(expression, options)
    end
  end

  # A plural expression with no window is unbounded where a member recurs with
  # no end: a rule with no start, or over a domain with an open range.
  defp unbounded?(%__MODULE__{form: {:every, first, :infinity, _rule}}) do
    not domain?(first)
  end

  # A set read from a stream holds its members as one, and may have no last
  # member; its walk refuses it, so only a set's listed members are asked.
  defp unbounded?(%__MODULE__{form: {kind, members}})
       when kind in [:all, :one] and is_list(members) do
    Enum.any?(members, &unbounded?/1)
  end

  defp unbounded?(%__MODULE__{form: {:when, member, _conditions}}) do
    unbounded?(member)
  end

  defp unbounded?(_expression) do
    false
  end

  defp singular_interval(expression, options) do
    with {:ok, spans} <- Spans.spans(expression, options) do
      case Enum.to_list(spans) do
        [span] -> {:ok, span}
        spans -> one_set(spans, expression)
      end
    end
  end

  defp plural_interval(expression, options) do
    with {:ok, spans} <- Spans.spans(expression, options),
         {:ok, spans} <- bounded(spans, expression) do
      one_set(spans, expression)
    end
  end

  defp bounded(enumerable, expression) do
    Limit.take(enumerable, expression)
  end

  defp set_of(spans, expression) do
    %__MODULE__{
      form: {:all, spans},
      calendar: expression.calendar,
      zone: expression.zone,
      metadata: expression.metadata
    }
  end

  # The answers an expression has, as one set in one calendar and one zone:
  # the expression's own, or those of the window that placed it where it has
  # no year.
  defp one_set(spans, %__MODULE__{calendar: calendar, zone: zone} = expression)
       when is_list(spans) do
    if Enum.all?(spans, &(&1.calendar == calendar and &1.zone == zone)) do
      {:ok, set_of(spans, expression)}
    else
      Algebra.gathered(spans,
        calendar: set_calendar(spans, expression),
        zone: zone,
        metadata: expression.metadata
      )
    end
  end

  # A set with no end brings each answer to its calendar and zone as it is
  # asked for.
  defp one_set(spans, expression) do
    frame = %{calendar: expression.calendar, zone: expression.zone}

    {:ok,
     %__MODULE__{
       form: {:all, Stream.map(spans, &Algebra.brought!(&1, frame))},
       calendar: expression.calendar,
       zone: expression.zone,
       metadata: expression.metadata
     }}
  end

  defp set_calendar(spans, %__MODULE__{calendar: calendar} = expression) do
    if match?({:cycle, _}, Spans.frame(expression)) and
         not Enum.any?(spans, &(&1.calendar == calendar)) do
      first_calendar(spans, calendar)
    else
      calendar
    end
  end

  defp first_calendar([%__MODULE__{calendar: calendar} | _], _none) do
    calendar
  end

  defp first_calendar([], calendar) do
    calendar
  end

  @doc """
  `to_interval/2`, returning the interval or set or raising.

  ### Arguments

  * The arguments are those of `to_interval/2`.

  ### Options

  * The options of `to_interval/2`.

  ### Returns

  * What `to_interval/2` returns as `{:ok, answer}`, the answer alone. The
    error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> Tempo.to_interval!(~o"2026-06-15")
      ~o"2026-06-15/2026-06-15"

  """
  @spec to_interval!(t(), keyword()) :: t()
  def to_interval!(expression, options \\ []) do
    case to_interval(expression, options) do
      {:ok, interval} -> interval
      {:error, exception} -> raise exception
    end
  end

  @doc """
  The members of an expression (law 6): the values a value with a set, a
  mask or a group in a unit allows; the members of a set, with what its
  exclusions cover taken out (a member cut by one is the pieces either
  side of it); the occurrences of a recurrence; a singular expression
  itself.

  ### Arguments

  * `expression` is a `t:t/0`.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window an expression with no end of its own (a
    recurrence with no count) or no year is placed in.

  * `:locale` is the locale whose working week a rule that rolls a day to a
    weekday keeps to; the default is the territory in force.

  ### Returns

  * `{:ok, members}`, a list of `t:t/0`.

  * `{:error, %Tempo.ConversionError{}}` as for `to_interval/2`.

  ### Examples

      iex> Tempo.members(~o"2026Y{1,3}M")
      {:ok, [~o"2026-01", ~o"2026-03"]}

      iex> Tempo.members(~o"{2026-06,2026-08}")
      {:ok, [~o"2026-06", ~o"2026-08"]}

      iex> Tempo.members(~o"2026-06")
      {:ok, [~o"2026-06"]}

  """
  @spec members(t() | Duration.t(), keyword()) :: {:ok, [t()]} | {:error, error()}
  def members(expression, options \\ [])

  def members(expression, options) when is_expression(expression) do
    with :ok <- Options.check(options, [:within, :locale], "Tempo.members/2"),
         :ok <- locale_with_territory(options),
         {:ok, members} <- Spans.members(expression, options),
         do: bounded(members, expression)
  end

  def members(other, _options) do
    not_an_expression(other)
  end

  @doc """
  An expression walked at a unit: the values of that unit its extent holds,
  lazily and in order, half-open. A calendar unit steps on the day scale
  through the calendar's periods; a clock unit on the tick scale, each tick
  shown as a wall reading of the zone, so a day across a change of the clock
  has 23 or 25 hours. A plural expression is each member walked in turn.

  ### Arguments

  * `expression` is a `t:t/0`.

  * `unit` is a `t:unit/0`: `:year`, `:month`, `:week`, `:day`,
    `:hour`, `:minute`, `:second`, or `{:microsecond, precision}` for a part
    of a second.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window an expression with no end of its own (a
    recurrence with no count) or no year is placed in.

  ### Returns

  * `{:ok, stream}`, an `Enumerable` of `t:t/0` values.

  * `{:error, %Tempo.ConversionError{}}` for an expression with an open
    start, no year, or no spans.

  * `{:error, %ArgumentError{}}` for a `unit` that is no unit.

  ### Examples

      iex> {:ok, days} = Tempo.walk(~o"2026-06", :day)
      iex> Enum.count(days)
      30

      iex> {:ok, hours} = Tempo.walk(~o"2026-03-29[Europe/Paris]", :hour)
      iex> Enum.count(hours)
      23

      iex> {:ok, weeks} = Tempo.walk(~o"2026-06-01/2026-06-30", :week)
      iex> Enum.map(weeks, &Tempo.to_iso8601!/1)
      ["2026Y23W", "2026Y24W", "2026Y25W", "2026Y26W", "2026Y27W"]

  """
  @spec walk(t(), unit() | {:microsecond, 1..6}, keyword()) ::
          {:ok, Enumerable.t()} | {:error, error()}
  def walk(expression, unit, options \\ [])

  def walk(expression, unit, options) when is_expression(expression) do
    with :ok <- Options.check(options, [:within], "Tempo.walk/3"),
         :ok <- a_walk_unit(unit),
         do: Children.walk(expression, unit, options)
  end

  def walk(other, _unit, _options) do
    not_an_expression(other)
  end

  @doc """
  How many values of a unit an expression holds: the values `walk/3` gives,
  counted: each unit the expression touches, the first and the last in
  part where it begins or ends within them. A plural expression's members
  are counted in turn.

  ### Arguments

  * `expression` is a `t:t/0`.

  * `unit` is a `t:unit/0`, as for `walk/3`.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window an expression with no end of its own (a
    recurrence with no count) or no year is placed in.

  ### Returns

  * `{:ok, count}`, a non-negative integer, or

  * `{:error, %Tempo.ConversionError{reason: :unbounded}}` for an expression
    with no end and no `:within`, `{:error, %Tempo.ConversionError{reason:
    :one_of}}` for one of several values, which has no one count, or another
    error `walk/3` returns.

  ### Examples

      iex> Tempo.count(~o"2026-06", :day)
      {:ok, 30}

      iex> {:ok, weekends} = Tempo.weekends(:BR)
      iex> {:ok, business_days} = Tempo.difference(~o"2026-01-02/2026-03-31", weekends)
      iex> Tempo.count(business_days, :day)
      {:ok, 63}

      iex> Tempo.count(~o"2026-06-01T12/2026-06-03T12", :day)
      {:ok, 3}

      iex> Tempo.count(~o"2026-06-15T10:30/2026-06-15T12:30", :hour)
      {:ok, 3}

  """
  @spec count(t(), unit() | {:microsecond, 1..6}, keyword()) ::
          {:ok, non_neg_integer()} | {:error, error()}
  def count(expression, unit, options \\ [])

  def count(expression, unit, options) when is_expression(expression) do
    with :ok <- Options.check(options, [:within], "Tempo.count/3"),
         :ok <- a_walk_unit(unit),
         do: Children.count(expression, unit, options)
  end

  def count(other, _unit, _options) do
    not_an_expression(other)
  end

  # ── Set operations ────────────────────────────────────────────────────

  @doc """
  The union of two expressions: every member of either, kept whole with its
  own metadata, in order of start. A member both hold, the same in its span,
  its form and its metadata, is one member; two members that cover one time
  otherwise stay two, and `Tempo.IntervalSet.coalesce/1` merges them.
  Members that are values alike in all but one unit are one value with a
  list in it: January and March of 2026 are `~o"2026Y{1,3}M"`.

  ### Arguments

  * `a` is a `t:t/0` that has spans: a value, an interval, a recurrence, a
    set.

  * `b` is a `t:t/0` that has spans, or a list of them, each united with
    `a` in turn: an empty list leaves `a` as it is.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window the operation works in: a value with
    no year is placed on each of its periods, and a recurrence with no end
    is bounded by it. Required when one operand has a year and the other
    none, but for the operations that place it as the next section says.

  ### An operand with no year

  With no window, an `intersection/3`, and a `difference/3` from an operand
  with a year and an end, place an operand with no year (`~o"{6,7}K"`, the
  weekend; `~o"12M25D"`; `~o"T09/T17"`) on that operand's stretch, as
  `:within` would: their answer lies within it. A `union/3`, a
  `symmetric_difference/3` and a `difference/3` from the operand with no
  year have no first member and no last, and need a window.

  ### An operand with no end

  With no window, an operation on an operand with no end (a recurrence with
  no count, or a set with no last member) is as bounded as it makes its
  answer. An `intersection/3`, and a `difference/3` from an operand that has
  an end, lie within that operand, and the other is taken within it. A
  `union/3`, a `symmetric_difference/3` and a `difference/3` from an operand
  with no end have no end themselves: the answer is a set with no last
  member, in the order of time, which `:within` bounds wherever it is asked
  for. Of two operands with no end only the union is answered; any other
  operation on them needs a window.

  ### Returns

  * `{:ok, set}`, a `t:t/0` of the `:all` form, with no last member where
    the answer has no end.

  * `{:ok, value}`, one value with a list where every member of the answer
    is a value alike in all but one unit (`~o"2026Y{1,3}M"`), or is a whole
    entry of an operand's value with a list (decisions 129 and 134).

  * `{:error, %Tempo.FrameError{}}` when the operands share no frame: one
    zoned and one not, one with a year and one without and no window where
    the operation needs one, two with no year on different cycles.

  * `{:error, %Tempo.ConversionError{}}` for a duration, a one-of set, an
    open end, more than 10,000 spans (the application's
    `:max_values_at_once`), or two operands with no end in an operation
    other than a union.

  ### Examples

      iex> Tempo.union(~o"2026-01", ~o"2026-03")
      {:ok, ~o"2026Y{1,3}M"}

      iex> {:ok, every_week_and_a_day} = Tempo.union(~o"R/2026-06-01/P1W", ~o"2026-06-10")
      iex> Tempo.bounded?(every_week_and_a_day)
      false
      iex> Tempo.members(every_week_and_a_day, within: ~o"2026-06-01/2026-06-14")
      {:ok, [~o"2026-06-01/2026-06-07", ~o"2026-06-08/2026-06-14", ~o"2026-06-10"]}

      iex> {:ok, both} = Tempo.union(~o"2026-01", ~o"2026-02")
      iex> Tempo.IntervalSet.count(both)
      2

      iex> {:ok, quarter} = Tempo.union(~o"2026-01", [~o"2026-02", ~o"2026-03"])
      iex> Tempo.IntervalSet.count(quarter)
      3

  """
  @spec union(t(), t() | [t()], keyword()) :: {:ok, t()} | {:error, error()}
  def union(a, b, options \\ [])

  def union(a, operands, options) when is_list(operands) do
    each_operand(&union/3, a, operands, options, "Tempo.union/3")
  end

  def union(a, b, options) do
    with :ok <- Options.check(options, @set_options, "Tempo.union/3"),
         {:ok, a, b} <- Operand.expressions(a, b) do
      united(Algebra.streamed(:union, a, b, options), a, b, options)
    end
  end

  defp united(:bounded, a, b, options) do
    with {:ok, frame, pa, pb} <- Algebra.aligned(a, b, options) do
      # A member both operands hold is one member of their union (decision 38).
      members =
        Algebra.whole(pa ++ pb)
        |> Enum.sort_by(&{&1.start, &1.stop})
        |> Algebra.distinct()

      members
      |> Algebra.gathered(calendar: frame.calendar, zone: frame.zone, metadata: a.metadata)
      |> narrowed(a, b)
    end
  end

  defp united({:ok, frame, in_a, in_b}, a, _b, _options) do
    members =
      in_a
      |> Algebra.merged(in_b)
      |> Stream.map(&Algebra.brought!(Placed.member(&1), frame))

    {:ok, set_of(members, %{a | calendar: frame.calendar, zone: frame.zone})}
  end

  defp united({:error, _exception} = error, _a, _b, _options) do
    error
  end

  # A member kept whole is brought to the result's calendar, as the sweep's results are.
  # A recurrence over a domain (`R/{2020Y..2024Y}/P1Y/F…`) is bounded by it,
  # unless a range of the domain runs on with no end (`{1973Y/..}`), which is
  # no more bounded than a rule with no start.
  defp domain?(first) do
    Parts.bounded_domain?(first)
  end

  defp in_frame(%__MODULE__{calendar: calendar} = span, %{calendar: calendar}) do
    span
  end

  defp in_frame(%__MODULE__{} = span, %{calendar: calendar}) do
    case to_calendar(span, calendar) do
      {:ok, converted} -> converted
      {:error, _} -> span
    end
  end

  @doc """
  The intersection of two expressions: every instant in both, as spans
  trimmed to the overlap, each carrying the first operand's metadata. A
  span ends where the member it comes from ends, so two members that meet
  are two spans; `Tempo.IntervalSet.coalesce/1` joins them. A member that
  lies whole in the answer is the member as it was written: a day stays a
  day. An answer that keeps some entries of one value with a list
  is that value with its list narrowed (`{1..4,7}K`), and one whose
  members are values alike in all but one unit is one value with a list
  in it (`2026Y{1,3}M`). A cut span has its
  two ends written to one resolution: the 1st through the 14th.

  ### Arguments

  * `a` is a `t:t/0` that has spans.

  * `b` is a `t:t/0` that has spans, or a list of them, intersected with each in turn: an empty
    list leaves `a` as it is.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window an expression with no end of its own (a
    recurrence with no count) or no year is placed in. With none, an operand
    with no end or no year is treated as `union/3` says.

  * `:metadata` says which member's metadata a result carries: `:first` (the
    default), `:second`, `:merge`, or a function of the two.

  ### Returns

  * `{:ok, set}`, a `t:t/0` of the `:all` form, empty when nothing is shared.

  * `{:ok, value}`, one value with a list where every member of the answer
    is a value alike in all but one unit (`~o"2026Y{1,3}M"`), or is a whole
    entry of an operand's value with a list (decisions 129 and 134).

  * `{:error, exception}` as for `union/3`.

  ### Examples

      iex> Tempo.intersection(~o"2026", ~o"2026-06-15")
      {:ok, ~o"{2026-06-15}"}

      iex> Tempo.intersection(~o"2026-06-15T09/2026-06-15T17", ~o"2026-06-15T12/2026-06-15T13")
      {:ok, ~o"{2026-06-15T12/2026-06-15T13}"}

      iex> workday = ~o"2026-06-15T09/2026-06-15T17"
      iex> alice_free = ~o"2026-06-15T10/2026-06-15T15"
      iex> bob_free = ~o"2026-06-15T13/2026-06-15T18"
      iex> Tempo.intersection(workday, [alice_free, bob_free])
      {:ok, ~o"{2026-06-15T13/2026-06-15T15}"}

  """
  @spec intersection(t(), t() | [t()], keyword()) :: {:ok, t()} | {:error, error()}
  def intersection(a, b, options \\ [])

  def intersection(a, operands, options) when is_list(operands) do
    each_operand(&intersection/3, a, operands, options, "Tempo.intersection/3")
  end

  def intersection(a, b, options) do
    operate(:intersection, a, b, options, "Tempo.intersection/3")
  end

  @doc """
  The difference of two expressions: every instant in the first and not the
  second, as spans trimmed to what is left, each carrying the first
  operand's metadata. A span ends where the member it comes from ends. A
  member nothing is taken from is the member as it was written: a day
  stays a day. An answer that keeps some entries of one value with a list
  is that value with its list narrowed (`{1..4,7}K`), and one whose
  members are values alike in all but one unit is one value with a list
  in it (`2026Y{1,3}M`). A cut span has its
  two ends written to one resolution: the 1st through the 14th.

  ### Arguments

  * `a` is a `t:t/0` that has spans.

  * `b` is a `t:t/0` that has spans, or a list of them, taken away one after another: an empty
    list leaves `a` as it is.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window an expression with no end of its own (a
    recurrence with no count) or no year is placed in. With none, an operand
    with no end or no year is treated as `union/3` says.

  * `:metadata` says which member's metadata a result carries: `:first` (the
    default), `:second`, `:merge`, or a function of the two.

  ### Returns

  * `{:ok, set}`, a `t:t/0` of the `:all` form.

  * `{:ok, value}`, one value with a list where every member of the answer
    is a value alike in all but one unit (`~o"2026Y{1,3}M"`), or is a whole
    entry of an operand's value with a list (decisions 129 and 134).

  * `{:error, exception}` as for `union/3`.

  ### Examples

      iex> Tempo.difference(~o"2026", ~o"2026-06")
      {:ok, ~o"{2026-01/2026-05,2026-07/2026-12}"}

      iex> {:ok, free_weeks} = Tempo.difference(~o"R/2026-06-01/P1W", ~o"2026-06-10/2026-06-20")
      iex> Tempo.members(free_weeks, within: ~o"2026-06-01/2026-06-14")
      {:ok, [~o"2026-06-01/2026-06-07", ~o"2026-06-08/2026-06-09"]}

      iex> Tempo.difference(~o"2026-06-15T09/2026-06-15T17", ~o"2026-06-15T12/2026-06-15T13")
      {:ok, ~o"{2026-06-15T09/2026-06-15T12,2026-06-15T13/2026-06-15T17}"}

      iex> fortnight = ~o"2026-06-01/2026-06-14"
      iex> Tempo.difference(fortnight, ~o"{6,7}K")
      {:ok, ~o"{2026-06-01/2026-06-05,2026-06-08/2026-06-12}"}

  """
  @spec difference(t(), t() | [t()], keyword()) :: {:ok, t()} | {:error, error()}
  def difference(a, b, options \\ [])

  def difference(a, operands, options) when is_list(operands) do
    each_operand(&difference/3, a, operands, options, "Tempo.difference/3")
  end

  def difference(a, b, options) do
    operate(:difference, a, b, options, "Tempo.difference/3")
  end

  # A list of operands is taken one by one, as 1.6 took it (decision 67):
  # united with each, intersected with each, each taken away in turn. An
  # empty list leaves the first operand as it is.
  defp each_operand(operation, a, operands, options, name) do
    with :ok <- Options.check(options, @set_options, name) do
      Enum.reduce_while(operands, {:ok, a}, fn b, {:ok, acc} ->
        continued(operation.(acc, b, options))
      end)
    end
  end

  defp continued({:ok, result}) do
    {:cont, {:ok, result}}
  end

  defp continued(error) do
    {:halt, error}
  end

  @doc """
  The symmetric difference of two expressions: every instant in exactly one
  of them, as spans, each ending where the member it comes from ends. A
  member that lies whole in the answer is the member as it was written.

  ### Arguments

  * `a` and `b` are each a `t:t/0` that has spans.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window an expression with no end of its own (a
    recurrence with no count) or no year is placed in. With none, an operand
    with no end or no year is treated as `union/3` says.

  * `:metadata` says which member's metadata a result carries: `:first` (the
    default), `:second`, `:merge`, or a function of the two.

  ### Returns

  * `{:ok, set}`, a `t:t/0` of the `:all` form.

  * `{:ok, value}`, one value with a list where every member of the answer
    is a value alike in all but one unit (`~o"2026Y{1,3}M"`), or is a whole
    entry of an operand's value with a list (decisions 129 and 134).

  * `{:error, exception}` as for `union/3`.

  ### Examples

      iex> Tempo.symmetric_difference(~o"2026-01/2026-06", ~o"2026-04/2026-09")
      {:ok, ~o"{2026-01/2026-03,2026-07/2026-09}"}

  """
  @spec symmetric_difference(t(), t(), keyword()) :: {:ok, t()} | {:error, error()}
  def symmetric_difference(a, b, options \\ []) do
    operate(:symmetric_difference, a, b, options, "Tempo.symmetric_difference/3")
  end

  @doc """
  The complement of an expression within a window: every instant of the
  window not covered by it.

  ### Arguments

  * `a` is a `t:t/0` that has spans.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window the complement is taken in. It is
    required.

  * `:metadata` says which member's metadata a result carries: `:first` (the
    default), `:second`, `:merge`, or a function of the two.

  ### Returns

  * `{:ok, set}`, a `t:t/0` of the `:all` form.

  * `{:ok, value}`, one value with a list where every member of the answer
    is a value alike in all but one unit (`~o"2026Y{1,3}M"`), or is a whole
    entry of an operand's value with a list (decisions 129 and 134).

  * `{:error, exception}` as for `union/3`, and a `Tempo.ConversionError`
    with `:unbounded` when no window is given.

  ### Examples

      iex> Tempo.complement(~o"2026-06", within: ~o"2026")
      {:ok, ~o"{2026-01/2026-05,2026-07/2026-12}"}

  """
  @spec complement(t(), keyword()) :: {:ok, t()} | {:error, error()}
  def complement(a, _options) when not is_expression(a) do
    not_an_expression(a)
  end

  def complement(a, options) do
    with :ok <- Options.check(options, @set_options, "Tempo.complement/2"),
         do: complemented(a, options)
  end

  defp complemented(a, options) do
    case Keyword.get(options, :within) do
      %__MODULE__{} = window ->
        operate(:difference, window, a, options, "Tempo.complement/2")

      _ ->
        {:error, ConversionError.exception(value: a, reason: :unbounded)}
    end
  end

  @doc """
  The members of the first expression some instant of which is in the
  second, each kept whole with its metadata.

  ### Arguments

  * `a` and `b` are each a `t:t/0` that has spans.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window an expression with no end of its own (a
    recurrence with no count) or no year is placed in.

  ### Returns

  * `{:ok, set}`, a `t:t/0` of the `:all` form.

  * `{:ok, value}`, one value with a list where every member of the answer
    is a value alike in all but one unit (`~o"2026Y{1,3}M"`), or is a whole
    entry of an operand's value with a list (decisions 129 and 134).

  * `{:error, exception}` as for `union/3`.

  ### Examples

      iex> Tempo.members_overlapping(~o"{2026-01,2026-03}", ~o"2026-03-15")
      {:ok, ~o"{2026-03}"}

  """
  @spec members_overlapping(t(), t(), keyword()) :: {:ok, t()} | {:error, error()}
  def members_overlapping(a, b, options \\ []) do
    members_where(&Algebra.members_overlapping/2, a, b, options, "Tempo.members_overlapping/3")
  end

  @doc """
  The members of the first expression no instant of which is in the second,
  each kept whole with its metadata.

  ### Arguments

  * `a` and `b` are each a `t:t/0` that has spans.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window an expression with no end of its own (a
    recurrence with no count) or no year is placed in.

  ### Returns

  * `{:ok, set}`, a `t:t/0` of the `:all` form.

  * `{:ok, value}`, one value with a list where every member of the answer
    is a value alike in all but one unit (`~o"2026Y{1,3}M"`), or is a whole
    entry of an operand's value with a list (decisions 129 and 134).

  * `{:error, exception}` as for `union/3`.

  ### Examples

      iex> Tempo.members_outside(~o"{2026-01,2026-03}", ~o"2026-03-15")
      {:ok, ~o"{2026-01}"}

  """
  @spec members_outside(t(), t(), keyword()) :: {:ok, t()} | {:error, error()}
  def members_outside(a, b, options \\ []) do
    members_where(&Algebra.members_outside/2, a, b, options, "Tempo.members_outside/3")
  end

  @doc """
  The members of the first expression every instant of which is in the
  second, each kept whole with its metadata: those that lie within the time
  the second covers, as `within?/2` asks of two spans. Members of the second
  that meet or overlap are one stretch of time, so a member may lie across
  two of them.

  ### Arguments

  * `a` and `b` are each a `t:t/0` that has spans.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window an expression with no end of its own (a
    recurrence with no count) or no year is placed in.

  ### Returns

  * `{:ok, set}`, a `t:t/0` of the `:all` form.

  * `{:ok, value}`, one value with a list where every member of the answer
    is a value alike in all but one unit (`~o"2026Y{1,3}M"`), or is a whole
    entry of an operand's value with a list (decisions 129 and 134).

  * `{:error, exception}` as for `union/3`.

  ### Examples

      iex> Tempo.members_within(~o"{2026-01,2026-03}", ~o"2026-03/2026-06")
      {:ok, ~o"{2026-03}"}

      iex> free = ~o"{2027-04-01/2027-04-24,2027-04-26/2027-04-30}"
      iex> {:ok, weeks} = Tempo.select(~o"2027-04", ~o"{1..-1}W")
      iex> Tempo.members_within(weeks, free)
      {:ok, ~o"2027Y4M{2,3}W"}

  """
  @spec members_within(t(), t(), keyword()) :: {:ok, t()} | {:error, error()}
  def members_within(a, b, options \\ []) do
    members_where(&Algebra.members_within/2, a, b, options, "Tempo.members_within/3")
  end

  @doc """
  The members of either expression no instant of which is in the other.

  ### Arguments

  * `a` and `b` are each a `t:t/0` that has spans.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window an expression with no end of its own (a
    recurrence with no count) or no year is placed in.

  ### Returns

  * `{:ok, set}`, a `t:t/0` of the `:all` form.

  * `{:ok, value}`, one value with a list where every member of the answer
    is a value alike in all but one unit (`~o"2026Y{1,3}M"`), or is a whole
    entry of an operand's value with a list (decisions 129 and 134).

  * `{:error, exception}` as for `union/3`.

  ### Examples

      iex> Tempo.members_in_exactly_one(~o"2020", ~o"2022")
      {:ok, ~o"{2020,2022}Y"}

      iex> Tempo.members_in_exactly_one(~o"2026-01/2026-06", ~o"2026-04/2026-09")
      {:ok, ~o"{}"}

  """
  @spec members_in_exactly_one(t(), t(), keyword()) :: {:ok, t()} | {:error, error()}
  def members_in_exactly_one(a, b, options \\ []) do
    with :ok <- Options.check(options, @set_options, "Tempo.members_in_exactly_one/3"),
         {:ok, a, b} <- Operand.expressions(a, b),
         {:ok, frame, pa, pb} <- Algebra.aligned(a, b, options) do
      members =
        (Algebra.members_outside(pa, pb) ++ Algebra.members_outside(pb, pa))
        |> Algebra.whole()
        |> Enum.sort_by(&{&1.start, &1.stop})
        |> Enum.map(&in_frame(Placed.member(&1), frame))

      narrowed({:ok, set_of(members, %{a | calendar: frame.calendar, zone: frame.zone})}, a, b)
    end
  end

  defp operate(operation, a, b, options, function) do
    with :ok <- Options.check(options, @set_options, function),
         {:ok, a, b} <- Operand.expressions(a, b) do
      options = Algebra.with_placing_window(operation, a, b, options)
      operated(Algebra.streamed(operation, a, b, options), operation, a, b, options)
    end
  end

  # A result with an end is swept whole; one with no end is a set whose
  # members are come to one at a time, in the order of time.
  defp operated(:bounded, operation, a, b, options) do
    with {:ok, frame, pa, pb} <- Algebra.aligned(a, b, options) do
      spans =
        operation
        |> sweep(pa, pb, frame)
        |> Enum.map(&Algebra.written(&1, frame, options))

      narrowed({:ok, set_of(spans, %{a | calendar: frame.calendar, zone: frame.zone})}, a, b)
    end
  end

  defp operated({:ok, frame, in_a, in_b}, operation, a, _b, options) do
    spans =
      operation
      |> Algebra.swept(in_a, in_b)
      |> Stream.map(&Algebra.written(&1, frame, options))

    {:ok, set_of(spans, %{a | calendar: frame.calendar, zone: frame.zone})}
  end

  defp operated({:error, _exception} = error, _operation, _a, _b, _options) do
    error
  end

  defp sweep(:intersection, pa, pb, frame) do
    Algebra.intersection(pa, pb, frame)
  end

  defp sweep(:difference, pa, pb, frame) do
    Algebra.difference(pa, pb, frame)
  end

  defp sweep(:symmetric_difference, pa, pb, frame) do
    Algebra.symmetric_difference(pa, pb, frame)
  end

  defp members_where(filter, a, b, options, function) do
    with :ok <- Options.check(options, @set_options, function),
         {:ok, a, b} <- Operand.expressions(a, b),
         {:ok, frame, pa, pb} <- Algebra.aligned(a, b, options) do
      members =
        pa
        |> filter.(pb)
        |> Algebra.whole()
        |> Enum.map(&in_frame(Placed.member(&1), frame))

      narrowed({:ok, set_of(members, %{a | calendar: frame.calendar, zone: frame.zone})}, a, b)
    end
  end

  # A bounded answer whose members are each a whole entry of one operand's
  # value with a list is that value with its list narrowed (decision 129);
  # one whose members are values alike in all but one unit is one value
  # with a list in it (decision 134).
  defp narrowed({:ok, %__MODULE__{form: {:all, [_ | _] = members}}} = answer, a, b) do
    value = Algebra.narrowed(members, [a, b])

    if is_nil(value) do
      answer
    else
      {:ok, value}
    end
  end

  defp narrowed(answer, _a, _b) do
    answer
  end

  # ── Relations and predicates ──────────────────────────────────────────

  @doc """
  Allen's relation of one singular expression to another: one of the thirteen
  `t:Tempo.Allen.relation/0` atoms.

  ### Arguments

  * `a` and `b` are each a `t:t/0` with one span: a value or an interval.

  ### Returns

  * The relation.

  * `{:error, %Tempo.FrameError{}}` when either has several spans or none, or
    the two share no frame.

  ### Examples

      iex> Tempo.relation(~o"2026-06-15", ~o"2026-06-16")
      :meets

      iex> Tempo.relation(~o"2026-06-01/2026-06-10", ~o"2026-06-05/2026-06-15")
      :overlaps

      iex> Tempo.relation(~o"2026", ~o"2026-06-15")
      :contains

  """
  @spec relation(t(), t()) :: Allen.relation() | {:error, error()}
  def relation(a, b) do
    with {:ok, a, b} <- Operand.expressions(a, b),
         {:ok, _frame, pa, pb} <- Algebra.aligned(a, b, []),
         {:ok, sa} <- Algebra.single(pa, a, b),
         {:ok, sb} <- Algebra.single(pb, a, b) do
      Allen.relation(sa, sb)
    end
  end

  for {name, doc} <- [
        before?:
          "ends no later than the second begins: an eleven o'clock meeting is before a noon lunch",
        after?: "begins no earlier than the second ends",
        adjacent?: "meets the second: one ends as the other begins",
        within?: "covers no instant outside the second",
        contains?: "covers every instant of the second",
        overlaps?: "shares an instant with the second",
        disjoint?: "shares no instant with the second",
        equal?: "covers the same instants as the second"
      ] do
    predicate =
      name
      |> Atom.to_string()
      |> String.trim_trailing("?")
      |> String.to_atom()

    @doc """
    Whether the first expression #{doc}. Both are read as the time they
    cover, so either may be plural; for two single spans this is a set of
    Allen's relations (`Tempo.Allen.predicate/1`).

    ### Arguments

    * `a` and `b` are each a `t:t/0` that has spans.

    * `options` is a keyword list of options.

    ### Options

    * `:within` is a `t:t/0`, the window an expression with no end of its own (a
    recurrence with no count) or no year is placed in.

    ### An operand with no end

    With no window, a recurrence with no count or a set with no last member
    is answered for where the answer follows from the ends: it is within
    nothing that has an end, equals it never and is before it never; whether
    it overlaps a span, contains it or begins after it is answered within
    that span. Two operands with no end need a window.

    ### Returns

    * `true` or `false`; raises the error `union/3` would return for operands
      that share no frame or have no spans, and a `Tempo.ConversionError`
      for two operands with no end and no window.

    ### Examples

        iex> Tempo.#{name}(~o"2026-01", ~o"2026-03")
        #{name in [:before?, :disjoint?]}

        iex> Tempo.#{name}(~o"2026-06", ~o"2026")
        #{name in [:within?, :overlaps?]}

    """
    @spec unquote(name)(t(), t(), keyword()) :: boolean()
    def unquote(name)(a, b, options \\ []) do
      Options.check!(options, [:within], "Tempo.#{unquote(name)}/3")
      {a, b} = operands!(a, b)

      case Algebra.decided(unquote(predicate), a, b, options) do
        {:ok, answer} -> answer
        :compare -> compared(unquote(predicate), a, b, options)
        {:error, exception} -> raise exception
      end
    end
  end

  # Two operands as expressions, for a function that answers a bare value
  # and so raises what reading them returned.
  defp operands!(a, b) do
    case Operand.expressions(a, b) do
      {:ok, a, b} -> {a, b}
      {:error, exception} -> raise exception
    end
  end

  defp compared(predicate, a, b, options) do
    case Algebra.aligned(a, b, options) do
      {:ok, frame, pa, pb} -> Algebra.holds?(predicate, pa, pb, frame)
      {:error, exception} -> raise exception
    end
  end

  @doc """
  Orders two expressions by where they begin, ties by where they end, so that
  `Tempo` sorts as `Date` does: `Enum.sort(values, Tempo)`. A plural
  expression is placed by its first span.

  ### Arguments

  * `a` and `b` are each a `t:t/0` on one frame.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window an expression with no end of its own (a
    recurrence with no count) or no year is placed in.

  * `:by` is what is compared: `:start_and_end`, the default, where each
    begins and, where they begin together, where each ends; or `:start`,
    where each begins alone, so that a reading of nine o'clock and the day
    it begins are `:eq`.

  ### Returns

  * `:lt`, `:eq` or `:gt`; raises a `Tempo.FrameError` for two expressions
    that share no frame, and an `ArgumentError` for an option it does not
    take.

  ### Examples

      iex> Tempo.compare(~o"2026-06-15", ~o"2026-06-16")
      :lt

      iex> Tempo.compare(~o"2026-06-15T09:00Z", ~o"2026-06-15T10:00+01:00")
      :eq

      iex> Tempo.compare(~o"2026-06-15T00", ~o"2026-06-15")
      :lt

      iex> Tempo.compare(~o"2026-06-15T00", ~o"2026-06-15", by: :start)
      :eq

      iex> Enum.sort([~o"2026-06-16", ~o"2026-06-15"], Tempo)
      [~o"2026-06-15", ~o"2026-06-16"]

  """
  @spec compare(t(), t(), keyword()) :: :lt | :eq | :gt
  def compare(a, b, options \\ []) do
    Options.check!(options, [:within, :by], "Tempo.compare/3")
    by = compared_by!(Keyword.get(options, :by, :start_and_end))
    {a, b} = operands!(a, b)

    case Order.compare(a, b, by) do
      {:ok, order} -> order
      :unordered -> compare_placed(a, b, by, options)
    end
  end

  defp compare_placed(a, b, by, options) do
    case Algebra.aligned(a, b, Keyword.take(options, [:within])) do
      {:ok, _frame, [pa | _], [pb | _]} ->
        compare_positions(by, {pa.start, pa.stop}, {pb.start, pb.stop})

      {:ok, _frame, _, _} ->
        raise FrameError.exception(a: a, b: b, reason: :several)

      {:error, exception} ->
        raise exception
    end
  end

  defp compared_by!(by) when by in [:start_and_end, :start] do
    by
  end

  defp compared_by!(other) do
    raise(ArgumentError, ":by is :start_and_end or :start, not #{inspect(other)}")
  end

  defp compare_positions(:start_and_end, {start, stop}, {start, other_stop}) do
    Scale.compare(stop, other_stop)
  end

  defp compare_positions(_by, {start, _}, {other_start, _}) do
    Scale.compare(start, other_start)
  end

  # ── Certainty ─────────────────────────────────────────────────────────

  @doc """
  Whether a predicate holds between two expressions however their uncertain
  parts are read: `:certain` when it holds for every reading, `:impossible`
  when for none, `:possible` otherwise. A reading is a member of a one-of set,
  a placing of a year with a margin, or a value a mask allows; an expression
  with no uncertainty has one.

  ### Arguments

  * `predicate` is an everyday predicate (`:before`, `:after`, `:adjacent`,
    `:within`, `:contains`, `:overlaps`, `:disjoint`, `:equal`) or one of
    Allen's relations (`t:Tempo.Allen.relation/0`).

  * `a` and `b` are each a `t:t/0`.

  ### Returns

  * `:certain`, `:possible` or `:impossible`.

  * `{:error, %ArgumentError{}}` for a predicate that is none of
    `Tempo.Allen.predicates/0` or `Tempo.Allen.relations/0`, and
    `{:error, exception}` as for `relation/2`.

  ### Examples

      iex> Tempo.certainty(:before, ~o"1984?", ~o"2004~")
      :certain

      iex> Tempo.certainty(:overlaps, ~o"2018±2Y", ~o"2019")
      :possible

      iex> Tempo.certainty(:within, ~o"[2026,2027]", ~o"2026")
      :possible

      iex> Tempo.certainty(:overlaps, ~o"2018±2Y", ~o"2030")
      :impossible

  """
  @spec certainty(Tempo.Allen.predicate() | Allen.relation(), t(), t()) ::
          :certain | :possible | :impossible | {:error, error()}
  def certainty(_predicate, a, _b) when not is_expression(a) do
    not_an_expression(a)
  end

  def certainty(_predicate, _a, b) when not is_expression(b) do
    not_an_expression(b)
  end

  def certainty(predicate, a, b) do
    with :ok <- known_predicate(predicate),
         :ok <- one_frame(a, b),
         {:ok, readings_a} <- Children.readings(a),
         {:ok, readings_b} <- Children.readings(b),
         :ok <- few_enough(readings_a, readings_b, a) do
      holds = for ra <- readings_a, rb <- readings_b, do: Allen.holds?(predicate, ra, rb)

      cond do
        Enum.all?(holds) -> :certain
        Enum.any?(holds) -> :possible
        true -> :impossible
      end
    end
  end

  # Two expressions are compared on one frame (law 4): both with a year or
  # both on the same cycle, both zoned or both floating.
  defp one_frame(a, b) do
    case {Spans.frame(a), Spans.frame(b)} do
      {same, same} -> :ok
      {{:cycle, _}, {:cycle, _}} -> {:error, FrameError.exception(a: a, b: b, reason: :cycles)}
      {{:cycle, _}, _} -> {:error, FrameError.exception(a: a, b: b, reason: :needs_a_year)}
      {_, {:cycle, _}} -> {:error, FrameError.exception(a: a, b: b, reason: :needs_a_year)}
      _ -> {:error, FrameError.exception(a: a, b: b, reason: :floating_and_zoned)}
    end
  end

  @doc """
  Whether a predicate holds between two expressions for every reading of them.

  ### Arguments

  * `predicate` is a predicate or relation, as for `certainty/3`.

  * `a` and `b` are each a `t:t/0`.

  ### Returns

  * `true` when `certainty/3` is `:certain`, otherwise `false`. The error
    `certainty/3` returns is raised.

  ### Examples

      iex> Tempo.certainly?(:before, ~o"2018±2Y", ~o"2021")
      true

      iex> Tempo.certainly?(:before, ~o"2018±2Y", ~o"2020")
      false

  """
  @spec certainly?(Tempo.Allen.predicate() | Allen.relation(), t(), t()) :: boolean()
  def certainly?(predicate, a, b) do
    verdict(certainty(predicate, a, b)) == :certain
  end

  @doc """
  Whether a predicate holds between two expressions for some reading of them.

  ### Arguments

  * `predicate` is a predicate or relation, as for `certainty/3`.

  * `a` and `b` are each a `t:t/0`.

  ### Returns

  * `true` when `certainty/3` is `:certain` or `:possible`, otherwise
    `false`. The error `certainty/3` returns is raised.

  ### Examples

      iex> Tempo.possibly?(:overlaps, ~o"2018±2Y", ~o"2020")
      true

      iex> Tempo.possibly?(:overlaps, ~o"2018±2Y", ~o"2030")
      false

  """
  @spec possibly?(Tempo.Allen.predicate() | Allen.relation(), t(), t()) :: boolean()
  def possibly?(predicate, a, b) do
    verdict(certainty(predicate, a, b)) in [:certain, :possible]
  end

  defp known_predicate(predicate) do
    if predicate in Allen.predicates() or predicate in Allen.relations() do
      :ok
    else
      {:error,
       ArgumentError.exception(
         "a predicate is one of #{inspect(Allen.predicates())} or an Allen relation, not #{inspect(predicate)}"
       )}
    end
  end

  # Every pairing of readings is judged, so there may be no more pairings than values at once.
  defp few_enough(readings_a, readings_b, expression) do
    if length(readings_a) * length(readings_b) > Limit.values() do
      {:error, ConversionError.exception(value: expression, reason: :too_many_values)}
    else
      :ok
    end
  end

  defp verdict({:error, exception}) do
    raise(exception)
  end

  defp verdict(verdict) do
    verdict
  end

  # A predicate's answer, or the error it raises.
  defp answered(answer) when is_boolean(answer) do
    answer
  end

  defp answered({:error, exception}) do
    raise(exception)
  end

  # ── Frames ────────────────────────────────────────────────────────────

  @doc """
  An expression in another calendar: the same spans, their dates written in
  that calendar. A date keeps its time of day; a value written to a month or
  a year becomes the span of dates it covers, a month of one calendar being
  no month of another; a set converts member by member.

  A recurrence with no end is converted as a rule: it is still selected in
  its own calendar, and each of its spans is read in `calendar`. So a set
  holds rules of several calendars, each read in the set's: Eid al-Fitr
  beside National Day, both in the Gregorian. Such a rule has no ISO 8601
  text, its own calendar having no place inside another's.

  An expression with no year is converted where it names no date, and
  keeps its form: a time of day is the same in every calendar, and a day
  of the week is the same day, numbered as `calendar` numbers it (`3K`,
  Wednesday, is `4K` in the Hebrew calendar, whose weeks begin on Sunday).
  A month, a day or a week with no year has no place in another calendar's
  year, and is a `Tempo.ConversionError` with the reason `:needs_a_year`.

  ### Arguments

  * `expression` is a `t:t/0` that has spans.

  * `calendar` is a calendar module.

  ### Returns

  * `{:ok, converted}`, a `t:t/0` in `calendar`.

  * `{:error, %Tempo.InvalidCalendarError{}}` when `calendar` is not one,
    `{:error, %Tempo.ConversionError{reason: :needs_a_year}}` for an
    expression with no year that names a date, or the error `to_interval/2`
    gives for an expression with no spans.

  ### Examples

      iex> Tempo.to_calendar(~o"2026-06-15", Calendrical.Hebrew)
      {:ok, ~o"5786-09-30[u-ca=hebrew]"}

      iex> Tempo.to_calendar(~o"2026-06-15T09:30", Calendrical.Hebrew)
      {:ok, ~o"5786-09-30T09:30[u-ca=hebrew]"}

      iex> Tempo.to_calendar(~o"5786-09[u-ca=hebrew]", Calendar.ISO)
      {:ok, ~o"2026-05-17/2026-06-15"}

      iex> Tempo.to_calendar(~o"3KT10H", Calendrical.Hebrew)
      {:ok, ~o"4KT10H[u-ca=hebrew]"}

      iex> {:error, %Tempo.ConversionError{reason: :needs_a_year}} =
      ...>   Tempo.to_calendar(~o"6M15D", Calendrical.Hebrew)

      iex> eid = Tempo.every!(~o"P1Y", select: [month: 10, day: 1], calendar: Calendrical.Islamic.UmmAlQura)
      iex> {:ok, in_gregorian} = Tempo.to_calendar(eid, Calendar.ISO)
      iex> Tempo.to_interval(in_gregorian, within: ~o"2026")
      {:ok, ~o"{2026-03-20/2026-03-20}"}

  """
  @spec to_calendar(t(), module()) :: {:ok, t()} | {:error, error()}
  def to_calendar(other, _calendar) when not is_struct(other, __MODULE__) do
    not_an_expression(other)
  end

  def to_calendar(%__MODULE__{calendar: calendar} = expression, calendar) do
    {:ok, expression}
  end

  def to_calendar(%__MODULE__{} = expression, calendar) do
    with {:ok, calendar} <- Tempo.Calendar.validate(calendar) do
      cond do
        Algebra.endless?(expression) -> {:ok, read_in(expression, calendar)}
        on_a_cycle?(expression) -> cycle_in(expression, calendar)
        true -> converted(expression, calendar)
      end
    end
  end

  # A rule with no end is converted as a rule: it is selected in its own
  # calendar, and each of its spans read in the other (decision 40).
  defp read_in(%__MODULE__{form: {:when, rule, read_in: _}}, calendar) do
    read_in(rule, calendar)
  end

  defp read_in(%__MODULE__{calendar: calendar} = rule, calendar) do
    rule
  end

  defp read_in(%__MODULE__{} = rule, calendar) do
    %__MODULE__{
      form: {:when, rule, read_in: calendar},
      calendar: calendar,
      zone: rule.zone,
      metadata: rule.metadata
    }
  end

  defp on_a_cycle?(expression) do
    case Spans.frame_of(expression) do
      %{frame: {:cycle, _unit}} -> true
      _on_a_line -> false
    end
  end

  # An expression with no year is on a cycle, and a cycle of one calendar
  # is a cycle of another only where it names no date (law 4): a time of
  # day is the same in every calendar, and a day of the week is the same
  # day, numbered as the other calendar numbers it (decision 80). A month,
  # a day or a week with no year has no place in another calendar's year.
  # The expression keeps its form.
  defp cycle_in(expression, calendar) do
    if no_date?(expression) do
      expression
      |> weekdays_numbered(expression.calendar, calendar)
      |> Validate.run()
    else
      {:error, ConversionError.exception(value: expression, reason: :needs_a_year)}
    end
  end

  defp no_date?(%__MODULE__{form: {:value, units}}) do
    Enum.all?(units, &free_unit?/1)
  end

  defp no_date?(%__MODULE__{form: {:span, from, to}}) do
    Enum.all?([from, to], &free_end?/1)
  end

  defp no_date?(%__MODULE__{form: {kind, members}})
       when kind in [:all, :one] and is_list(members) do
    Enum.all?(members, &no_date?/1)
  end

  defp no_date?(%__MODULE__{form: {:every, first, bound, rule}}) do
    no_date?(first) and free_end?(bound) and (is_nil(rule) or Enum.all?(rule, &free_part?/1))
  end

  defp no_date?(_conditional_or_lazy) do
    false
  end

  defp free_end?(%__MODULE__{} = value) do
    no_date?(value)
  end

  defp free_end?(_duration_open_or_count) do
    true
  end

  defp free_unit?({:year, :any}) do
    true
  end

  defp free_unit?({:selection, parts}) do
    Enum.all?(parts, &free_part?/1)
  end

  defp free_unit?({unit, _held}) do
    unit in @calendar_free
  end

  defp free_part?({:selection, parts}) do
    Enum.all?(parts, &free_part?/1)
  end

  defp free_part?({:all, each}) do
    Enum.all?(each, fn parts -> Enum.all?(parts, &free_part?/1) end)
  end

  defp free_part?({part, _held}) do
    part in @free_parts
  end

  defp weekdays_numbered(%__MODULE__{form: {:value, units}} = value, from, to) do
    %{value | form: {:value, Select.weekdays_in(units, from, to)}, calendar: to}
  end

  defp weekdays_numbered(%__MODULE__{form: {:span, start, stop}} = span, from, to) do
    ends = {:span, end_numbered(start, from, to), end_numbered(stop, from, to)}
    %{span | form: ends, calendar: to}
  end

  defp weekdays_numbered(%__MODULE__{form: {kind, members}} = set, from, to)
       when kind in [:all, :one] do
    %{
      set
      | form: {kind, Enum.map(members, &weekdays_numbered(&1, from, to))},
        calendar: to
    }
  end

  defp weekdays_numbered(%__MODULE__{form: {:every, first, bound, rule}} = recurrence, from, to) do
    first = weekdays_numbered(first, from, to)
    rule = rule && Select.weekdays_in(rule, from, to)
    %{recurrence | form: {:every, first, end_numbered(bound, from, to), rule}, calendar: to}
  end

  defp end_numbered(%__MODULE__{} = value, from, to) do
    weekdays_numbered(value, from, to)
  end

  defp end_numbered(other, _from, _to) do
    other
  end

  defp converted(expression, calendar) do
    with {:ok, _frame, positioned} <- Algebra.positioned(expression, []) do
      frame = %{calendar: calendar, zone: expression.zone}
      converted = Enum.map(positioned, &converted_span(&1, frame))

      case {expression.form, converted} do
        {{:value, _}, [one]} -> {:ok, as_value(one, expression)}
        {{:span, _, _}, [one]} -> {:ok, one}
        _ -> {:ok, set_of(converted, %{expression | calendar: calendar})}
      end
    end
  end

  @doc """
  An expression with its weeks begun on another day: the same days, in the
  Gregorian calendar whose weeks begin on the day given. It is written with
  the suffix `[u-fw=sun]`, BCP 47's first day of the week, and is what an
  RRULE's `WKST` reads to.

  Week 1 of a year is its first week with four days in it, as in ISO 8601,
  whatever day begins it, and a day of the week is counted from that day,
  in a week date (`2026-W25-1`) as on its own (decision 80).

  The days are kept, not the labels, as in any conversion: a week is of one
  start, so a week converted is the span of its seven days.
  `~o"2027Y4M2W"`, 5 to 11 April, is 5 to 11 April in the weeks that begin
  on Sunday, and not their second week of April. The weeks of a start are
  written in it: `~o"2027Y4M{1..-1}W[u-fw=sun]"`.

  ### Arguments

  * `expression` is a `t:t/0` in the Gregorian calendar.

  * `day_or_options` is the day a week begins on, 1 (Monday) to 7
    (Sunday) or named (`:monday` to `:sunday`), or options naming a
    territory or locale whose weeks begin on it. The default is `[]`.

  ### Options

  * `:territory` is a territory (`:US`, `"AU"`) whose weeks are taken. It
    is used before `:locale`.

  * `:locale` is a locale (`"en-AU"`, a `t:Localize.LanguageTag.t/0`) whose
    weeks are taken, its `-u-fw-` and `-u-rg-` keys among them.

  With neither, the weeks are the configured `:default_territory`'s, and
  failing that the current locale's (`Localize.get_locale/0`).

  ### Returns

  * `{:ok, expression}`.

  * `{:error, %ArgumentError{}}` for a day that is none, a territory that
    is none, or an expression of a calendar that is not the Gregorian,
    which has its own weeks.

  * `{:error, %Localize.InvalidLocaleError{}}` for a locale that is none.

  ### Examples

      iex> Tempo.to_week_start(~o"2026-06-21", 7)
      {:ok, ~o"2026-06-21[u-fw=sun]"}

      iex> Tempo.to_week_start(~o"2026-06-21", locale: "en-US")
      {:ok, ~o"2026-06-21[u-fw=sun]"}

      iex> Tempo.to_week_start(~o"2026-06-21", territory: :AU)
      {:ok, ~o"2026-06-21"}

      iex> Tempo.to_week_start(~o"2027Y4M2W", 7)
      {:ok, ~o"2027Y4M5D/11D[u-fw=sun]"}

      iex> {:ok, saturday} = Tempo.to_week_start(~o"2026-06-20", 7)
      iex> Tempo.week(saturday)
      24
      iex> Tempo.week(~o"2026-06-20")
      25

      iex> ~o"2026-W25[u-fw=sun]"
      ...> |> Tempo.to_interval!()
      ...> |> Tempo.to_calendar!(Calendar.ISO)
      ~o"2026-06-21/2026-06-27"

  """
  @spec to_week_start(t(), 1..7 | atom() | keyword()) :: {:ok, t()} | {:error, error()}
  def to_week_start(expression, day_or_options \\ [])

  def to_week_start(other, _day_or_options) when not is_struct(other, __MODULE__) do
    not_an_expression(other)
  end

  def to_week_start(%__MODULE__{calendar: calendar} = expression, day_or_options) do
    with {:ok, day} <- week_start_day(day_or_options),
         {:ok, calendar} <- Tempo.Calendar.with_week_start(calendar, day) do
      to_calendar(expression, calendar)
    end
  end

  # The day a week begins on, as a number: given as one, named, or the
  # first day of the territory or locale the options name.
  defp week_start_day(day) when day in 1..7 do
    {:ok, day}
  end

  defp week_start_day(day) when day in @week_starts and day != :default do
    {:ok, Enum.find_index(@week_starts, &(&1 == day))}
  end

  defp week_start_day([]) do
    Tempo.Calendar.first_day([])
  end

  defp week_start_day([{_key, _value} | _] = options) do
    with :ok <- Options.check(options, [:territory, :locale], "Tempo.to_week_start/2") do
      Tempo.Calendar.first_day(options)
    end
  end

  defp week_start_day(other) do
    {:ok, other}
  end

  @doc """
  The day an expression's weeks begin on, 1 (Monday) to 7 (Sunday): Monday
  unless it was written or built with another. Nil for an expression of a
  calendar that is not the Gregorian, whose weeks are its own.

  ### Arguments

  * `expression` is a `t:t/0`.

  ### Returns

  * The day, 1 to 7, or `nil` for a calendar whose weeks are its own.

  ### Examples

      iex> Tempo.week_start(~o"2026-W25")
      1

      iex> Tempo.week_start(~o"2026-W25[u-fw=sun]")
      7

  """
  @spec week_start(t()) :: 1..7 | nil
  def week_start(%__MODULE__{calendar: calendar}) do
    cond do
      day = Tempo.Calendar.week_start(calendar) -> day
      Tempo.Calendar.gregorian?(calendar) -> 1
      true -> nil
    end
  end

  def week_start(other) do
    not_an_expression!(other)
  end

  # A span's ends written in the calendar at day resolution, or at the clock's where they have one.
  defp converted_span(
         %{start: start, stop: stop, span: %__MODULE__{form: {:span, from, to}} = span},
         frame
       ) do
    %__MODULE__{
      form:
        {:span, Spans.at_position(start, from, :start, frame.calendar, frame.zone),
         Spans.at_position(stop, to, :end, frame.calendar, frame.zone)},
      calendar: frame.calendar,
      zone: frame.zone,
      metadata: span.metadata
    }
  end

  # A converted or moved value is one value again where the result is one
  # unit of its own resolution, read at its start: a Paris hour is a New York
  # hour, but half past the hour in Kolkata is a span of minutes.
  defp as_value(%__MODULE__{form: {:span, _, _}} = span, %__MODULE__{} = original) do
    case Spans.extent(span) do
      {:ok, {start, _} = extent} when is_integer(start) ->
        candidate = Spans.at_position(start, original, :start, span.calendar, span.zone)

        if same_extent?(candidate, extent) do
          candidate
        else
          span
        end

      _ ->
        span
    end
  end

  defp same_extent?(candidate, extent) do
    case Spans.as_span(candidate) do
      {:ok, candidate_span} -> Spans.extent(candidate_span) == {:ok, extent}
      {:error, _} -> false
    end
  end

  @doc """
  A floating expression placed in a time zone, its readings unchanged: the
  runtime form of writing `[zone]` after it.

  ### Arguments

  * `expression` is a `t:t/0` with no zone and no shift.

  * `zone` is a time zone name the database knows, or a fixed offset as
    IXDTF writes one (`"+02:00"`).

  * `options` is a keyword list of options.

  ### Options

  * `:disambiguation` says what a reading means that the zone's clock skips
    or shows twice, as `from_iso8601/2` takes it. With none, a skipped
    reading is a `Tempo.ZoneError` and a repeated one its first showing.

  ### Returns

  * `{:ok, zoned}`.

  * `{:error, %Tempo.ZoneError{}}` when the zone is not known, its clock
    skips the reading and no `:disambiguation` reads it, or shows it twice
    where `disambiguation: :reject` refuses it, or

  * `{:error, %Tempo.FrameError{}}` when the expression is already zoned or
    shifted (`shift_zone/2` moves one), or

  * `{:error, %ArgumentError{}}` for an option the function does not take.

  ### Examples

      iex> Tempo.in_zone(~o"2026-06-15T10", "Europe/Paris")
      {:ok, ~o"2026-06-15T10[Europe/Paris]"}

      iex> Tempo.in_zone(~o"2026-06-15T10", "+02:00")
      {:ok, ~o"2026-06-15T10[+02:00]"}

      iex> {:error, %Tempo.FrameError{}} = Tempo.in_zone(~o"2026-06-15T10Z", "Europe/Paris")

      iex> Tempo.in_zone(~o"2026-03-08T02:30", "America/New_York", disambiguation: :compatible)
      {:ok, ~o"2026Y3M8DT3H30M[America/New_York]"}

  """
  @spec in_zone(t(), String.t(), keyword()) :: {:ok, t()} | {:error, error()}
  def in_zone(expression, zone, options \\ [])

  def in_zone(other, _zone, _options) when not is_struct(other, __MODULE__) do
    not_an_expression(other)
  end

  def in_zone(_expression, zone, _options) when not is_binary(zone) do
    not_a_zone(zone)
  end

  def in_zone(%__MODULE__{} = expression, zone, options) do
    with :ok <- Options.check(options, [:disambiguation], "Tempo.in_zone/3"),
         disambiguation = options[:disambiguation],
         :ok <- disambiguation_named(disambiguation, "Tempo.in_zone/3"),
         {:ok, zone} <- Zone.written(zone) do
      Build.in_zone(expression, zone, disambiguation)
    end
  end

  @doc """
  An expression with its meteorological seasons given their months in a
  territory.

  There are two kinds of season. A meteorological season (21 to 24: spring,
  summer, autumn, winter) is aligned to months: it is three whole ones, and
  which three is the hemisphere's to say. Spring is March to May north of
  the equator and September to November south of it. An astronomical season
  (25 to 28 in the north, 29 to 32 in the south) is aligned to days: it runs
  from the day of an equinox or a solstice, in UTC, to the day before the
  next.

  An astronomical season names its hemisphere and is as it was, as is an
  expression with no season in it.

  ### Arguments

  * `expression` is a `t:t/0`: a season, an interval with a season at an end,
    or a set of them.

  * `territory` is a territory (`:AU`, `"GB"`) or a locale whose territory
    is taken (`"en-AU"`), as `Tempo.Territory.resolve/1` reads it.

  ### Returns

  * `{:ok, expression}`, each season the interval of its months.

  * `{:error, %Tempo.ConversionError{}}` for a territory on no one side of
    the equator (Brazil, Kenya, the world).

  * `{:error, %Tempo.IntervalEndpointsError{}}` for an interval of seasons
    that ends before it begins in that hemisphere.

  * `{:error, %ArgumentError{}}` for what names no territory.

  ### Examples

      iex> Tempo.in_territory(~o"2026-21", :GB)
      {:ok, ~o"2026-03/2026-05"}

      iex> Tempo.in_territory(~o"2026-21", :AU)
      {:ok, ~o"2026-09/2026-11"}

      iex> Tempo.in_territory(~o"2026-22", :NZ)
      {:ok, ~o"2026-12/2027-02"}

      iex> {:error, %Tempo.ConversionError{}} = Tempo.in_territory(~o"2026-21", :BR)

  """
  @spec in_territory(t(), atom() | String.t()) :: {:ok, t()} | {:error, error()}
  def in_territory(other, _territory) when not is_struct(other, __MODULE__) do
    not_an_expression(other)
  end

  def in_territory(%__MODULE__{} = expression, territory) do
    with {:ok, territory} <- Tempo.Territory.resolve(territory),
         {:ok, placed} <- Season.in_territory(expression, territory) do
      Validate.run(placed)
    end
  end

  @doc """
  `in_territory/2`, returning the expression or raising.

  ### Arguments

  * The arguments are those of `in_territory/2`.

  ### Returns

  * What `in_territory/2` returns as `{:ok, answer}`, the answer alone. The
    error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> Tempo.in_territory!(~o"2026-23", :AU)
      ~o"2026-03/2026-05"

  """
  @spec in_territory!(t(), atom() | String.t()) :: t()
  def in_territory!(expression, territory) do
    case in_territory(expression, territory) do
      {:ok, placed} -> placed
      {:error, exception} -> raise exception
    end
  end

  # An expression asked for with a territory or a locale named has its
  # seasons given their months there; with neither it is as it was, and a
  # season is given its dates where they are needed by the territory in force.
  defp seasons_placed(%__MODULE__{} = expression, options) do
    case territory_named(options) do
      {:ok, nil} -> {:ok, expression}
      {:ok, territory} -> in_territory(expression, territory)
      {:error, _exception} = error -> error
    end
  end

  defp seasons_placed(other, _options) do
    {:ok, other}
  end

  # The territory an option names: `:territory` itself, or the territory of
  # a `:locale`, which is read as a locale (`"ar"` is Arabic, and Egypt).
  defp territory_named(options) do
    case {options[:territory], options[:locale]} do
      {nil, nil} -> {:ok, nil}
      {nil, locale} -> Localize.Territory.territory_from_locale(locale)
      {territory, _locale} -> Tempo.Territory.resolve(territory)
    end
  end

  @doc """
  A zoned expression moved to another time zone: the same instants, read on
  that zone's clock. A value whose span is one reading there stays a value;
  a day in Paris is a span from six in the evening to six in New York.

  ### Arguments

  * `expression` is a `t:t/0` with a zone or a shift.

  * `zone` is a time zone name the database knows.

  ### Returns

  * `{:ok, moved}`, a `t:t/0` in `zone`.

  * `{:error, %Tempo.FrameError{}}` when the expression is floating
    (`in_zone/2` places one), or `{:error, %Tempo.ZoneError{}}`.

  ### Examples

      iex> Tempo.shift_zone(~o"2026-06-15T14:00[Europe/Paris]", "America/New_York")
      {:ok, ~o"2026-06-15T08:00[America/New_York]"}

      iex> Tempo.shift_zone(~o"2026-06-15[Europe/Paris]", "America/New_York")
      {:ok, ~o"2026-06-14T18/2026-06-15T18[America/New_York]"}

      iex> Tempo.shift_zone(~o"2026-06-15T14[Europe/Paris]", "Asia/Kolkata")
      {:ok, ~o"2026-06-15T17:30/2026-06-15T18:30[Asia/Kolkata]"}

  """
  @spec shift_zone(t(), String.t()) :: {:ok, t()} | {:error, error()}
  def shift_zone(other, _zone) when not is_struct(other, __MODULE__) do
    not_an_expression(other)
  end

  def shift_zone(_expression, zone) when not is_binary(zone) do
    not_a_zone(zone)
  end

  def shift_zone(%__MODULE__{} = expression, zone) do
    with :ok <- zoned(expression),
         {:ok, zone} <- Zone.named(zone),
         {:ok, _frame, positioned} <- Algebra.positioned(expression, []) do
      frame = %{calendar: expression.calendar, zone: zone}
      moved = Enum.map(positioned, &moved_span(&1, frame))

      case {expression.form, moved} do
        {{:value, _}, [one]} -> {:ok, as_value(one, expression)}
        {{:span, _, _}, [one]} -> {:ok, one}
        _ -> {:ok, set_of(moved, %{expression | zone: zone})}
      end
    end
  end

  defp zoned(%__MODULE__{} = expression) do
    if Spans.frame(expression) == :utc do
      :ok
    else
      {:error, FrameError.exception(a: expression, b: nil, reason: :floating)}
    end
  end

  # A span's ends read on the new zone's clock to the minute, or to the hour
  # where the minutes are zero and the end was no finer than an hour.
  defp moved_span(
         %{start: start, stop: stop, span: %__MODULE__{form: {:span, from, to}} = span},
         frame
       ) do
    from_value = Spans.at_position(start, clock_model(from), :start, frame.calendar, frame.zone)
    to_value = Spans.at_position(stop, clock_model(to), :end, frame.calendar, frame.zone)

    %__MODULE__{
      form: {:span, trimmed(from_value, from), trimmed(to_value, to)},
      calendar: frame.calendar,
      zone: frame.zone,
      metadata: span.metadata
    }
  end

  defp trimmed(%__MODULE__{form: {:value, units}} = value, %__MODULE__{form: {:value, original}}) do
    coarse? = Unit.compare(Unit.resolution(original), :minute) == :lt

    case List.last(units) do
      {:minute, 0} when coarse? -> %{value | form: {:value, Enum.drop(units, -1)}}
      _ -> value
    end
  end

  # An end moved between zones is read to the minute, or finer where it was:
  # a date's edges fall within days there, an hour's within hours.
  defp clock_model(%__MODULE__{form: {:value, units}} = model) do
    clock = Unit.clock_units(units)

    clock =
      cond do
        Enum.empty?(clock) -> [hour: 0, minute: 0]
        Keyword.has_key?(clock, :minute) -> clock
        true -> clock ++ [minute: 0]
      end

    %{model | form: {:value, Unit.date_units(units) ++ clock}, shift: nil}
  end

  @doc """
  The time zone database Tempo asks for a zone's rules.

  Tempo asks the `Calendar.TimeZoneDatabase` set with
  `config :ex_tempo, :time_zone_database`, else the one set for Elixir
  (`Calendar.put_time_zone_database/1`) where it is other than Elixir's own
  default, which knows only UTC, else the `tz` package's, which comes with
  Tempo. A library built on Tempo asks this to read a zone as Tempo reads it.

  The configuration is read once, as Tempo starts, when the tables of each
  zone's changes are built from the database; a database configured or
  updated afterwards is Tempo's once Tempo is restarted.

  ### Returns

  * The module of the `Calendar.TimeZoneDatabase` behaviour that Tempo asks.

  ### Examples

      iex> Tempo.time_zone_database()
      Tz.TimeZoneDatabase

  """
  @spec time_zone_database() :: Calendar.time_zone_database()
  def time_zone_database do
    Zone.database()
  end

  @doc """
  One value placed on another: a date at a time of day, a time of day on a
  date, a month and a day. The value with a year keeps it and the other
  supplies the finer units it lacks; a unit between the two that neither
  names is its first. An interval is placed end by end. A selection selects
  within the units before it, so it follows the other's units and finer
  units follow it, with nothing filled beside it.

  ### Arguments

  * `value` and `other` are each a `t:t/0`, at most one of them with a year,
    or one of them an interval whose ends are placed on the other.

  ### Returns

  * `{:ok, placed}`, a `t:t/0`.

  * `{:error, exception}` when both have a year, both hold a selection,
    either is not a `t:t/0`, or the result is no date or time the calendar
    and zone have.

  ### Examples

      iex> Tempo.at(~o"2026-06-15", ~o"T17")
      {:ok, ~o"2026-06-15T17"}

      iex> Tempo.at(~o"T17", ~o"2026-06-15")
      {:ok, ~o"2026-06-15T17"}

      iex> Tempo.at(~o"3M", ~o"2D")
      {:ok, ~o"3M2D"}

      iex> Tempo.at(~o"2026-06-15", ~o"T09/T17")
      {:ok, ~o"2026-06-15T09/2026-06-15T17"}

      iex> Tempo.at(~o"2026-06", ~o"T17")
      {:ok, ~o"2026-06-01T17"}

      iex> Tempo.on(~o"L(easter)eN", ~o"2027")
      {:ok, ~o"2027YL(easter)eN"}

  """
  @spec at(t(), t()) :: {:ok, t()} | {:error, error()}
  def at(%__MODULE__{form: {:span, from, to}} = span, %__MODULE__{form: {:value, _}} = other) do
    with {:ok, from} <- placed_end(from, other),
         {:ok, to} <- placed_end(to, other) do
      placed = %{
        span
        | form: {:span, from, to},
          calendar: other.calendar,
          zone: span.zone || other.zone
      }

      Validate.run(placed)
    end
  end

  def at(%__MODULE__{form: {:value, _}} = value, %__MODULE__{form: {:span, _, _}} = span) do
    at(span, value)
  end

  def at(%__MODULE__{form: {:value, a}} = value, %__MODULE__{form: {:value, b}} = other) do
    case {Unit.anchored?(a), Unit.anchored?(b)} do
      {true, true} -> {:error, FrameError.exception(a: value, b: other, reason: :several)}
      {false, true} -> at(other, value)
      _ when value == other -> {:ok, value}
      _ -> composed(value, other)
    end
  end

  def at(%__MODULE__{form: {:every, first, bound, rule}} = recurrence, %__MODULE__{} = other) do
    with {:ok, first} <- at(first, other),
         {:ok, bound} <- placed_end(bound, other) do
      rule = rule && Select.weekdays_in(rule, recurrence.calendar, other.calendar)
      Validate.run(%{recurrence | form: {:every, first, bound, rule}, calendar: other.calendar})
    end
  end

  def at(%__MODULE__{form: {kind, members}} = set, %__MODULE__{} = other)
      when kind in [:all, :one] do
    with :ok <- Spans.whole(set),
         {:ok, members} <- each_at(members, other) do
      Validate.run(%{set | form: {kind, members}, calendar: other.calendar})
    end
  end

  def at(%__MODULE__{} = value, %__MODULE__{form: {kind, _, _, _}} = recurrence)
      when kind == :every do
    at(recurrence, value)
  end

  def at(%__MODULE__{} = value, %__MODULE__{form: {kind, _}} = set) when kind in [:all, :one] do
    at(set, value)
  end

  def at(%__MODULE__{} = a, %__MODULE__{} = b) do
    {:error, FrameError.exception(a: a, b: b, reason: :several)}
  end

  def at(%__MODULE__{}, other) do
    {:error, ConversionError.exception(value: other, reason: :not_an_expression)}
  end

  def at(other, _value) do
    {:error, ConversionError.exception(value: other, reason: :not_an_expression)}
  end

  defp each_at(members, other) do
    Enum.reduce_while(members, {:ok, []}, fn member, {:ok, acc} ->
      case at(member, other) do
        {:ok, placed} -> {:cont, {:ok, acc ++ [placed]}}
        error -> {:halt, error}
      end
    end)
  end

  defp placed_end(%__MODULE__{} = value, other) do
    at(other, value)
  end

  defp placed_end(other, _value) do
    {:ok, other}
  end

  # The coarser value's units above the finer's first unit, the chain between
  # filled with its first values, then the finer's units whole. A finer value
  # of any year alone (`X*Y`) adds nothing to the other. A selection selects
  # within the units before it, so nothing is filled beside one: a selection
  # follows the coarser value's units, and finer units follow a selection.
  # A day of the week the other names is the same day in the value's
  # calendar, numbered as that calendar numbers it (decision 80), as in
  # `select/3` and `to_calendar/2`; its other units are the value's
  # calendar's units, as written.
  defp composed(
         %__MODULE__{form: {:value, coarse}} = value,
         %__MODULE__{form: {:value, b}} = other
       ) do
    fine =
      b
      |> Unit.cyclic()
      |> Select.weekdays_in(other.calendar, value.calendar)

    composed(value, other, coarse, fine)
  end

  defp composed(value, _other, _coarse, []) do
    {:ok, value}
  end

  defp composed(value, other, coarse, fine) do
    first = Unit.coarsest(fine)
    selects? = Keyword.has_key?(coarse, :selection)

    cond do
      selects? and Keyword.has_key?(fine, :selection) ->
        {:error, ConversionError.exception(value: other, reason: :selection)}

      selects? or first == :selection ->
        placed_units(value, other, coarse ++ fine)

      Unit.label?(first) and not Expand.one_span?(coarse ++ fine) ->
        {:error, ConversionError.exception(value: other, reason: :selection)}

      true ->
        composed_units(value, other, coarse, fine, first)
    end
  end

  defp composed_units(value, other, coarse, fine, first) do
    coarse
    |> Enum.take_while(fn {unit, _} -> Unit.compare(unit, first) == :lt end)
    |> Expand.filled_to(first)
    |> Kernel.++(fine)
    |> then(&placed_units(value, other, &1))
  end

  defp placed_units(value, other, filled) do
    Validate.run(%{
      value
      | form: {:value, filled},
        zone: value.zone || other.zone,
        shift: value.shift || other.shift
    })
  end

  @doc """
  `at/2` with its arguments the other way round, so that the code reads as
  English does: *10:30 on 4 January*.

  ### Arguments

  * `value` is a `t:t/0`, a time of day.

  * `other` is a `t:t/0`, a date.

  ### Returns

  * What `at(other, value)` returns.

  ### Examples

      iex> Tempo.on(~o"T10:30", ~o"2026-01-04")
      {:ok, ~o"2026-01-04T10:30"}

  """
  @spec on(t(), t()) :: {:ok, t()} | {:error, error()}
  def on(value, other) do
    at(other, value)
  end

  # ── Day starts ────────────────────────────────────────────────────────

  @doc """
  Places the days of an expression on the UTC line by when its calendar's
  day begins (decision 91).

  A day of the Hebrew or an Islamic calendar begins at sunset, the evening
  before. Tempo reads such a day as a day; this gives it as the span from the
  sunset it begins at to the sunset it ends at, on the clock of the
  calendar's own place: Jerusalem for the Hebrew calendar, Mecca for Umm
  al-Qura and RGSA, Cairo for the observational Islamic calendar.
  Calendrical computes the bounds (`day_bounds/1`), so the day start is the
  calendar's: no place, zone or boundary is given. A run of days is from the
  sunset before its first to the sunset of its last, and the days of a set
  or a recurrence are each placed so. An expression of a calendar whose day
  begins at midnight is returned as it is.

  ### Arguments

  * `expression` is a `t:t/0` of days: a day, an interval of days, a set or
    a recurrence of them.

  ### Returns

  * `{:ok, expression}`, its days placed, each end to the second; a set or a
    recurrence with no end is placed as it is walked.

  * `{:error, %Tempo.ConversionError{reason: :not_days}}` for a value with a
    time of day or coarser than a day, in a calendar whose day begins at
    sunset, and for a duration.

  * `{:error, exception}` for a day the calendar cannot place, such as one
    outside its range.

  ### Examples

      iex> {:ok, passover} = Tempo.day_start(~o"5786Y7m15D[u-ca=hebrew]")
      iex> Tempo.to_iso8601(passover)
      {:ok, "5786Y7M14DT18H58M30S/15DT18H59M10S[Asia/Jerusalem][u-ca=hebrew]"}

      iex> Tempo.day_start(~o"2026-04-02")
      {:ok, ~o"2026-04-02"}

  """
  @spec day_start(t() | Duration.t()) :: {:ok, t()} | {:error, error()}
  def day_start(expression) when is_expression(expression) do
    DayStart.project(expression)
  end

  def day_start(other) do
    not_an_expression(other)
  end

  # ── Arithmetic ────────────────────────────────────────────────────────

  @doc """
  An expression moved by a duration.

  A value is shifted at its own resolution, extended to the duration's
  finest unit where that is finer: a year a day on is its second day. Years
  and months are counted first, through the calendar, with the day clamped
  to the month landed in as `Date.shift/2` clamps it; then weeks and days;
  then the units of the clock as elapsed time, so an hour across a change
  of the clocks is an hour.

  In a zone, a day on is the same reading of the clock the next day,
  however many hours that is, and twenty-four hours on is the reading the
  clock shows once they have passed. A calendar step that lands on a
  reading the clock skips is read by the offset before the change, so half
  past two on the morning the clocks go forward is half past three; one
  that lands on a reading the clock shows twice is its first showing.
  Elixir's `DateTime.shift/3` counts a day as twenty-four hours, so the two
  differ by the hour a change of the clock adds or removes.

  A value stays on its own axis: a week date a day on is a week date. An
  interval is moved end by end, and keeps its length when the duration has
  a month or a year; a set is moved member by member; a recurrence by its
  first span and its end.

  A value with no year is shifted when the answer is the same in every
  year: the thirty-first of January a day on is the first of February, but a
  month on it has no answer, and a year on it is itself.

  A value that names several (`2026Y6M{1,15}D`, a mask) is each value it
  names shifted, written as one value where its units can hold them all,
  and as a set of values where they cannot. A mask the shift carries is one
  of the values it lands on.

  ### Arguments

  * `expression` is a `t:t/0`.

  * `by` is a `t:Tempo.Duration.t/0`, its ISO 8601 text, or a keyword list
    of units and amounts such as `[month: 1, day: -5]`; amounts may be
    negative.

  * `options` is a keyword list of options, which may ride in the keyword
    form of `by`.

  ### Options

  * `:skipping` is a busy set the shift jumps over: a `t:t/0` with spans,
    or a list of them. The duration is consumed from free time only, so a
    busy span costs nothing to cross, and an origin inside one first moves
    to its edge. The duration must be exact (weeks, days and units of the
    clock); a month or a year of free time has no fixed length. A date
    shifted by days or weeks steps from free day to free day.

  * `:disambiguation` says what a step of the calendar means that lands on
    a reading the zone's clock skips or shows twice: `:compatible`, the
    default, reads a skipped reading after the change by its length (a day
    on from 02:30 the day before New York springs forward is 03:30) and a
    repeated one at its first showing; `:earlier` reads a skipped reading
    before the change (01:30); `:later` takes a repeated reading's second
    showing; `:reject` refuses either with a `Tempo.ZoneError`. It is not
    taken with `:skipping`.

  ### Returns

  * `{:ok, expression}`, the expression moved.

  * `{:error, %Tempo.ConversionError{}}` with reason `:needs_a_year` when
    the answer depends on a year the value has not, `:group` when the value
    ends in a group, `{:inexact, unit}` when `:skipping` is given a month or
    a year, and `:selection` when the value holds a selection; and
    `{:error, exception}` when `by` is not a duration.

  * `{:error, %Tempo.ZoneError{}}` with reason `:gap` or `:fold` when a step
    lands on a reading the clock skips or shows twice and
    `disambiguation: :reject` refuses it.

  * `{:error, %ArgumentError{}}` for an option the function does not take,
    a `:disambiguation` that is not one of the four, or `:disambiguation`
    given with `:skipping`.

  ### Examples

      iex> Tempo.shift(~o"2026-06-15", ~o"P1D")
      {:ok, ~o"2026-06-16"}

      iex> Tempo.shift(~o"2026-01-31", month: 1)
      {:ok, ~o"2026-02-28"}

      iex> Tempo.shift(~o"2026", "P1D")
      {:ok, ~o"2026-01-02"}

      iex> Tempo.shift(~o"2026-W25", day: 1)
      {:ok, ~o"2026Y25W2K"}

      iex> evening = ~o"2026-10-25T21:30[Europe/Amsterdam]"
      iex> Tempo.shift(evening, day: -1)
      {:ok, ~o"2026Y10M24DT21H30M[Europe/Amsterdam]"}
      iex> Tempo.shift(evening, hour: -24)
      {:ok, ~o"2026Y10M24DT22H30M[Europe/Amsterdam]"}

      iex> Tempo.shift(~o"2026Y6M{1,15}D", day: 1)
      {:ok, ~o"2026Y6M{2,16}D"}

      iex> Tempo.shift(~o"1M31D", day: 1)
      {:ok, ~o"2M1D"}

      iex> {:error, %Tempo.ConversionError{reason: :needs_a_year}} = Tempo.shift(~o"1M31D", month: 1)

      iex> meeting = ~o"2026-06-15T10:00/2026-06-15T11:00"
      iex> Tempo.shift(~o"2026-06-15T09:30", ~o"PT1H", skipping: meeting)
      {:ok, ~o"2026-06-15T11:30"}

  """
  @spec shift(t(), Duration.t() | keyword() | String.t(), keyword()) ::
          {:ok, t()} | {:error, error()}
  def shift(expression, by, options \\ [])

  def shift(expression, by, options) when is_expression(expression) do
    with :ok <- Options.check(options, [:skipping, :disambiguation], "Tempo.shift/3"),
         :ok <- disambiguation_named(options[:disambiguation], "Tempo.shift/3") do
      shift_by(expression, by, options)
    end
  end

  def shift(other, _by, _options) do
    not_an_expression(other)
  end

  defp shift_by(expression, by, options) when is_list(by) do
    {skipping, units} = Keyword.pop(by, :skipping)

    with {:ok, duration} <- Duration.new(units),
         do: shift_by(expression, duration, Keyword.put_new(options, :skipping, skipping))
  end

  defp shift_by(expression, by, options) when is_binary(by) do
    case from_iso8601(by) do
      {:ok, %Duration{} = duration} -> shift_by(expression, duration, options)
      {:ok, other} -> {:error, ConversionError.exception(value: other, reason: :not_a_duration)}
      {:error, _} = error -> error
    end
  end

  defp shift_by(expression, %Duration{} = by, options) do
    case {options[:skipping], options[:disambiguation]} do
      {nil, mode} -> Shift.shift(expression, by, mode || :compatible)
      {busy, nil} -> Shift.skipping(expression, by, busy_set(busy))
      {_busy, _mode} -> skipping_disambiguated()
    end
  end

  defp shift_by(_expression, by, _options) do
    {:error, ConversionError.exception(value: by, reason: :not_a_duration)}
  end

  defp skipping_disambiguated do
    {:error,
     ArgumentError.exception(
       "Tempo.shift/3 takes :skipping or :disambiguation, not both: a shift through " <>
         "free time steps over the busy spans and lands as :compatible does"
     )}
  end

  defp busy_set(%__MODULE__{} = busy) do
    busy
  end

  defp busy_set([%__MODULE__{} = first | _] = members) do
    %__MODULE__{form: {:all, members}, calendar: first.calendar, zone: first.zone}
  end

  defp busy_set(other) do
    other
  end

  @doc """
  An expression written to a coarser unit: its units through that one, so
  a date and time truncated to the day is the date.

  A unit the value is not written in names the period of it the value
  starts in: a date truncated to the week is its week, written as a week
  date. The ends of an interval and the members of a set are truncated
  each. A unit finer than the value is written to leaves it as it is.

  A duration of one unit truncates to a multiple of it, counted from the
  start of the next coarser unit: `~o"PT15M"` is the quarter hour the value
  starts in, `~o"P3M"` its quarter of the year from January, and `~o"P5Y"`
  its five years from year 0.

  ### Arguments

  * `expression` is a `t:t/0`.

  * `unit` is a unit, or a duration of one unit that divides the next
    coarser one: seconds and minutes by a divisor of 60, hours by one of
    24, months by one of 12, years by any number, and days and weeks by
    one. The default is `:day`.

  ### Returns

  * `{:ok, expression}`.

  * `{:error, %Tempo.ConversionError{}}` when a unit the value is not
    written in is asked of a value that names several periods, or has no
    year, and with reason `{:not_written_in, unit}` for a season or a
    traditional month the value is not written in, which a date names
    none of.

  * `{:error, %ArgumentError{}}` for a unit that is not one, or a
    duration that is not an increment.

  ### Examples

      iex> Tempo.trunc(~o"2022-11-21T09:30:00")
      {:ok, ~o"2022-11-21"}

      iex> Tempo.trunc(~o"2022-11-21T09:30:00", :minute)
      {:ok, ~o"2022-11-21T09:30"}

      iex> Tempo.trunc(~o"2026-08-16T10:00:00", :week)
      {:ok, ~o"2026-W33"}

      iex> Tempo.trunc(~o"2026Y6M{1,15}D", :month)
      {:ok, ~o"2026-06"}

      iex> Tempo.trunc(~o"2026-06-15T10:37", ~o"PT15M")
      {:ok, ~o"2026-06-15T10:30"}

      iex> Tempo.trunc(~o"2026-08-16", ~o"P3M")
      {:ok, ~o"2026-07"}

  """
  @spec trunc(t(), unit() | Duration.t()) :: {:ok, t()} | {:error, error()}
  def trunc(expression, unit \\ :day)

  def trunc(expression, unit) when is_expression(expression) do
    with {:ok, period} <- period_of(unit, "Tempo.trunc/2") do
      Shift.trunc(expression, period)
    end
  end

  def trunc(other, _unit) do
    not_an_expression(other)
  end

  @doc """
  A value rounded to the nearest period of a unit: the period it starts in,
  or the next when its start is past the midpoint, measured in elapsed
  time. Half way rounds up, as `Kernel.round/1` does.

  A duration of one unit rounds to a multiple of it, counted as `trunc/2`
  counts one: `~o"PT15M"` rounds to the nearest quarter hour. In a named
  zone the multiples are readings of its clock.

  ### Arguments

  * `expression` is a `t:t/0` that is one value, or an interval or set of
    them, rounded end by end and member by member.

  * `unit` is a unit no finer than the value is written to, or a duration
    of one such unit that divides the next coarser one, as `trunc/2` takes
    it. The default is `:day`.

  * `options` is a keyword list of options.

  ### Options

  * `:rounding` is `:nearest`, the default, which takes the next period
    when the value starts at or past the midpoint; `:later`, which takes
    the next unless the value starts where its period does, as a bill is
    rounded up to the next quarter hour; or `:earlier`, which takes the
    period it starts in, as `trunc/2` does.

  ### Returns

  * `{:ok, expression}` at the unit's resolution.

  * `{:error, %Tempo.ConversionError{}}` with reason
    `{:finer_than_written, unit}` when the unit is finer than the value,
    and `:several` when the value names several.

  * `{:error, %ArgumentError{}}` for a unit that is not one, a duration
    that is not an increment, or a `:rounding` that is not one of the three.

  ### Examples

      iex> Tempo.round(~o"2022-11-21T13:30:00")
      {:ok, ~o"2022-11-22"}

      iex> Tempo.round(~o"2022-11-21", :month)
      {:ok, ~o"2022-12"}

      iex> Tempo.round(~o"2026-02-15", :month)
      {:ok, ~o"2026-03"}

      iex> Tempo.round(~o"T23:45", :hour)
      {:ok, ~o"T0H"}

      iex> Tempo.round(~o"2026-06-15T10:37", ~o"PT15M")
      {:ok, ~o"2026Y6M15DT10H30M"}

      iex> Tempo.round(~o"2026-06-15T10:31", ~o"PT15M", rounding: :later)
      {:ok, ~o"2026Y6M15DT10H45M"}

  """
  @spec round(t(), unit() | Duration.t(), keyword()) :: {:ok, t()} | {:error, error()}
  def round(expression, unit \\ :day, options \\ [])

  def round(expression, unit, options) when is_expression(expression) do
    with :ok <- Options.check(options, [:rounding], "Tempo.round/3"),
         rounding = Keyword.get(options, :rounding, :nearest),
         :ok <- rounding_named(rounding),
         {:ok, period} <- period_of(unit, "Tempo.round/3") do
      Shift.round(expression, period, rounding)
    end
  end

  def round(other, _unit, _options) do
    not_an_expression(other)
  end

  defp rounding_named(rounding) when rounding in [:nearest, :later, :earlier] do
    :ok
  end

  defp rounding_named(other) do
    {:error,
     ArgumentError.exception(
       "Tempo.round/3 takes rounding: :nearest, :later or :earlier, not #{inspect(other)}"
     )}
  end

  # A unit, or a duration of one unit that divides the next coarser one.
  defp period_of(%Duration{units: [{unit, increment}]} = duration, function)
       when is_integer(increment) do
    if increment > 0 and divides?(unit, increment) do
      {:ok, {unit, increment}}
    else
      not_an_increment(duration, function)
    end
  end

  defp period_of(%Duration{} = duration, function) do
    not_an_increment(duration, function)
  end

  defp period_of(unit, _function) do
    with :ok <- a_unit(unit), do: {:ok, unit}
  end

  defp divides?(unit, increment) when unit in [:second, :minute] do
    rem(60, increment) == 0
  end

  defp divides?(:hour, increment) do
    rem(24, increment) == 0
  end

  defp divides?(:month, increment) do
    rem(12, increment) == 0
  end

  defp divides?(:year, _increment) do
    true
  end

  defp divides?(unit, increment) when unit in [:week, :day] do
    increment == 1
  end

  defp divides?(_unit, _increment) do
    false
  end

  defp not_an_increment(duration, function) do
    {:error,
     ArgumentError.exception(
       "#{function} takes a unit, or a duration of one unit that divides the next coarser " <>
         "one (seconds and minutes by a divisor of 60, hours of 24, months of 12, years by " <>
         "any number, days and weeks by one), not #{inspect(duration)}"
     )}
  end

  @doc """
  A value with its next finer unit written as the values that unit takes:
  a year as its months, a month as its days, a day in a zone as the hours
  its clock shows, a group as the values it names.

  Under a value that names several, the finer unit is written from its
  first value to its last (`{1..-1}`). With a unit given, the value is
  extended level by level down to it.

  ### Arguments

  * `expression` is a `t:t/0`.

  * `unit` is the unit to extend to, or `nil` for one level.

  ### Returns

  * `{:ok, expression}`.

  * `{:error, %Tempo.ConversionError{reason: :no_finer_unit}}` for a value
    written to the second or finer.

  * `{:error, %ArgumentError{}}` for a `unit` that is no unit.

  ### Examples

      iex> Tempo.extend(~o"2020")
      {:ok, ~o"2020Y{1..12}M"}

      iex> Tempo.extend(~o"2026-06")
      {:ok, ~o"2026Y6M{1..30}D"}

      iex> Tempo.extend(~o"2026Y{6,7}M")
      {:ok, ~o"2026Y{6,7}M{1..-1}D"}

      iex> Tempo.extend(~o"2026Y2G3MU")
      {:ok, ~o"2026Y{4..6}M"}

      iex> Tempo.extend(~o"2026-03-29[Europe/Paris]")
      {:ok, ~o"2026Y3M29DT{0..1,3..23}H[Europe/Paris]"}

  """
  @spec extend(t(), unit() | nil) :: {:ok, t()} | {:error, error()}
  def extend(expression, unit \\ nil)

  def extend(expression, nil) when is_expression(expression) do
    Shift.extend(expression, nil)
  end

  def extend(expression, unit) when is_expression(expression) do
    with :ok <- a_unit(unit), do: Shift.extend(expression, unit)
  end

  def extend(other, _unit) do
    not_an_expression(other)
  end

  @doc """
  A value written at a unit: truncated to a coarser one as `trunc/2`
  truncates, and extended to a finer one with the first value of each unit
  between. A finer unit on another axis than the value's, a week of a month
  or a day of a quarter, is the period of it the value starts in, as
  `trunc/2` names one.

  ### Arguments

  * `expression` is a `t:t/0`.

  * `unit` is a unit.

  ### Returns

  * `{:ok, expression}`, or `{:error, exception}` as for `trunc/2`. A
    year begins in no season and in no traditional month, so extending to
    either is `{:not_written_in, unit}`.

  ### Examples

      iex> Tempo.at_resolution(~o"2020Y", :day)
      {:ok, ~o"2020Y1M1D"}

      iex> Tempo.at_resolution(~o"2026-06", :week)
      {:ok, ~o"2026-W23"}

      iex> Tempo.at_resolution(~o"2020Y6M15DT10H", :day)
      {:ok, ~o"2020Y6M15D"}

      iex> Tempo.at_resolution(~o"2026-W25", :hour)
      {:ok, ~o"2026Y25W1KT0H"}

  """
  @spec at_resolution(t(), unit()) :: {:ok, t()} | {:error, error()}
  def at_resolution(expression, unit) when is_expression(expression) do
    with :ok <- a_unit(unit), do: Shift.at_resolution(expression, unit)
  end

  def at_resolution(other, _unit) do
    not_an_expression(other)
  end

  @doc """
  A value split into its date and its time of day, each keeping the value's
  calendar, zone, qualifications and metadata, so that `at/2` of the two is
  the value.

  ### Arguments

  * `value` is a `t:t/0` that is one value.

  ### Returns

  * `{date, time}`, either `nil` when the value has none.

  * `{:error, exception}` for an expression that is not a value.

  ### Examples

      iex> Tempo.split(~o"2026-06-15T14:30:00")
      {~o"2026Y6M15D", ~o"T14H30M0S"}

      iex> Tempo.split(~o"2026-06-15T14:30[Europe/Paris]")
      {~o"2026Y6M15D[Europe/Paris]", ~o"T14H30M[Europe/Paris]"}

      iex> Tempo.split(~o"2026-06-15")
      {~o"2026Y6M15D", nil}

  """
  @spec split(t()) :: {t() | nil, t() | nil} | {:error, error()}
  def split(value) when is_expression(value) do
    Shift.split(value)
  end

  def split(other) do
    not_an_expression(other)
  end

  # ── Lengths ───────────────────────────────────────────────────────────

  @doc """
  The duration an expression covers, in the unit it is written to.

  A value is one unit of its resolution long: a month is `P1M`, whichever
  month. An interval is measured between its ends in their finer unit, days
  between two dates and elapsed hours between two times, so a day across a
  change of the clocks is 23 or 25 hours. A set, a recurrence or a value
  that names several is the time it covers once, summed.

  ### Arguments

  * `expression` is a `t:t/0`.

  ### Returns

  * A `t:Tempo.Duration.t/0`, or `:infinity` for an open end or a
    recurrence with none.

  * `{:error, %Tempo.ConversionError{}}` with reason `:needs_a_year` for an
    interval or set of dates with no year, whose length is its year's, and
    `:bare_duration` for a duration.

  ### Examples

      iex> Tempo.duration(~o"2026-06-15T09:00/2026-06-15T10:30")
      ~o"PT90M"

      iex> Tempo.duration(~o"2026-06")
      ~o"P1M"

      iex> Tempo.duration(~o"2026-06-15/2026-06-20")
      ~o"P6D"

      iex> Tempo.duration(~o"T22/T02")
      ~o"PT4H"

      iex> bookings = Tempo.IntervalSet.new!([~o"2026-06-15T09/2026-06-15T11", ~o"2026-06-15T10/2026-06-15T12"])
      iex> Tempo.duration(bookings)
      ~o"PT3H"

  """
  @spec duration(t() | Duration.t()) :: Duration.t() | :infinity | {:error, error()}
  def duration(expression) when is_expression(expression) do
    Measure.duration(expression)
  end

  def duration(other) do
    not_an_expression(other)
  end

  @doc """
  The duration from the start of one value to the start of another, in
  their finer unit: days between two dates, elapsed hours between two
  times. Unlike an interval written between them, which runs through its
  last date, this measures start to start.

  With `:largest` the duration is written from that unit down. Years,
  months, weeks and days are counted on the calendar from `from`, in its
  zone, so a day is a day of the calendar however long its clock runs;
  hours, minutes and seconds are the elapsed time left. Weeks are counted
  only when `:largest` or `:smallest` is a week.

  ### Arguments

  * `from` and `to` are each a `t:t/0` with one span, on one frame, `to`
    after `from`.

  * `options` is a keyword list of options.

  ### Options

  * `:largest` is the coarsest unit the duration is written in: `:year`,
    `:month`, `:week`, `:day`, `:hour`, `:minute` or `:second`. With none,
    the duration is in one unit.

  * `:smallest` is the finest unit, what is left below it dropped. The
    default is the finer unit the two values are written to, or `:largest`
    where that is finer.

  ### Returns

  * `{:ok, duration}`, a `t:Tempo.Duration.t/0`.

  * `{:error, %Tempo.IntervalEndpointsError{}}` when `to` is not after
    `from`, `{:error, %Tempo.FrameError{}}` when the two share no frame,
    `{:error, %Tempo.ConversionError{}}` with reason `:needs_a_year` for a
    calendar unit between values with no year, and `{:error,
    %ArgumentError{}}` for a unit that is not one of the seven or a
    `:largest` finer than `:smallest`.

  ### Examples

      iex> Tempo.duration(~o"2026-09-28", ~o"2026-11-03")
      {:ok, ~o"P36D"}

      iex> Tempo.duration(~o"2026-09-28T10", ~o"2026-09-29")
      {:ok, ~o"PT14H"}

      iex> Tempo.duration(~o"2026-01-31", ~o"2026-03-15", largest: :month)
      {:ok, ~o"P1M15D"}

      iex> noon = ~o"2026-03-07T12:00[America/New_York]"
      iex> next_noon = ~o"2026-03-08T12:00[America/New_York]"
      iex> Tempo.duration(noon, next_noon, largest: :hour)
      {:ok, ~o"PT23H"}
      iex> Tempo.duration(noon, next_noon, largest: :day)
      {:ok, ~o"P1D"}

  """
  @spec duration(t(), t(), keyword()) :: {:ok, Duration.t()} | {:error, error()}
  def duration(from, to, options \\ []) do
    with :ok <- Options.check(options, [:largest, :smallest], "Tempo.duration/3"),
         {:ok, units} <- difference_units(options[:largest], options[:smallest]) do
      Measure.between(from, to, units)
    end
  end

  defp difference_units(largest, smallest) do
    cond do
      not difference_unit?(largest) -> not_a_difference_unit(largest)
      not difference_unit?(smallest) -> not_a_difference_unit(smallest)
      finer_than?(largest, smallest) -> largest_finer(largest, smallest)
      true -> {:ok, {largest, smallest}}
    end
  end

  defp difference_unit?(unit) do
    is_nil(unit) or unit in @difference_units
  end

  defp finer_than?(largest, smallest) do
    not is_nil(largest) and not is_nil(smallest) and
      Enum.find_index(@difference_units, &(&1 == largest)) >
        Enum.find_index(@difference_units, &(&1 == smallest))
  end

  defp not_a_difference_unit(unit) do
    {:error,
     ArgumentError.exception(
       "Tempo.duration/3 counts in :year, :month, :week, :day, :hour, :minute or :second, " <>
         "not #{inspect(unit)}"
     )}
  end

  defp largest_finer(largest, smallest) do
    {:error,
     ArgumentError.exception(
       "Tempo.duration/3 takes a :largest no finer than its :smallest, not " <>
         "largest: #{inspect(largest)} with smallest: #{inspect(smallest)}"
     )}
  end

  for {name, comparison, phrase} <- [
        {:at_least?, :at_least, "at least as long as"},
        {:at_most?, :at_most, "no longer than"},
        {:exactly?, :exactly, "exactly as long as"},
        {:longer_than?, :longer, "longer than"},
        {:shorter_than?, :shorter, "shorter than"}
      ] do
    @doc """
    Whether an expression is #{phrase} a duration.

    The expression is measured as `duration/1` measures it, as the time it
    covers; the duration is laid from the expression's start, so a month is
    as long as the month it starts in. An open end is longer than any
    duration.

    ### Arguments

    * `expression` is a `t:t/0`.

    * `duration` is a `t:Tempo.Duration.t/0`.

    ### Returns

    * `true` or `false`.

    * `{:error, exception}` as for `duration/1`.

    ### Examples

        iex> meeting = ~o"2026-06-15T09:00/2026-06-15T10:30"
        iex> Tempo.#{name}(meeting, ~o"PT1H")
        #{comparison in [:at_least, :longer]}

        iex> meeting = ~o"2026-06-15T09:00/2026-06-15T10:30"
        iex> Tempo.#{name}(meeting, ~o"PT90M")
        #{comparison in [:at_least, :at_most, :exactly]}

    """
    @spec unquote(name)(t(), Duration.t()) :: boolean() | {:error, error()}
    def unquote(name)(expression, duration) when is_expression(expression) do
      Measure.holds?(unquote(comparison), expression, duration)
    end

    def unquote(name)(other, _duration) do
      not_an_expression(other)
    end
  end

  # ── Parts ─────────────────────────────────────────────────────────────

  for {name, unit, example, answer, none} <- [
        {:year, :year, ~s(~o"2026-06-15"), 2026, ~s(~o"202XY")},
        {:month, :month, ~s(~o"2026-06-15"), 6, ~s(~o"2026")},
        {:day, :day, ~s(~o"2026-06-15"), 15, ~s(~o"2026-06")},
        {:hour, :hour, ~s(~o"2026-06-15T10:30"), 10, ~s(~o"2026-06-15")},
        {:minute, :minute, ~s(~o"2026-06-15T10:30"), 30, ~s(~o"2026-06-15T10")},
        {:second, :second, ~s(~o"T10:30:45"), 45, ~s(~o"T10:30")},
        {:week, :week, ~s(~o"2026-W32"), 32, ~s(~o"2026-06")}
      ] do
    @doc """
    The #{unit} an expression names, as a number.

    A unit the value is written in is read as written. One the value is not
    written in, but lies within one period of, is read through the calendar:
    the day of the month of a week date, the week of a date. So is one counted
    in a quarter or a group: the first month of the second quarter,
    `~o"2026Y34M1M"`, is month 4. An interval or a set answers when every end
    or member answers the same.

    ### Arguments

    * `expression` is a `t:t/0`.

    ### Returns

    * The number, or `nil` when the expression names no #{unit} or several.

    ### Examples

        iex> Tempo.#{name}(#{example})
        #{answer}

        iex> Tempo.#{name}(#{none})
        nil

    """
    @spec unquote(name)(t()) :: integer() | nil
    def unquote(name)(expression) when is_expression(expression) do
      Parts.part(expression, unquote(unit))
    end

    def unquote(name)(other) do
      not_an_expression!(other)
    end
  end

  @doc """
  The day of the week an expression names, 1 to 7, counted by default from
  the day its weeks begin on: Monday in the Gregorian calendar, Sunday in
  the Hebrew and in an expression written `[u-fw=sun]`. A day of the week
  is written the same way (`K`), so the number this answers is the one the
  expression would be written with. A selector given to `select/3` is an
  expression of its own and counts in its own weeks: `~o"1K"` selects the
  Mondays of a base whose weeks begin on Sunday.

  ### Arguments

  * `expression` is a `t:t/0`: a date, a week date, or an interval or set
    within one day.

  * `starting_on` is the day numbered 1: `:default` (the day the
    expression's weeks begin on), a day named, `:monday`, `:tuesday`,
    `:wednesday`, `:thursday`, `:friday`, `:saturday` or `:sunday`, or
    options naming a territory or locale whose weeks begin on it.

  ### Options

  * `:territory` is a territory (`:US`, `"AU"`) whose first day of the
    week is numbered 1. It is used before `:locale`.

  * `:locale` is a locale (`"en-US"`, a `t:Localize.LanguageTag.t/0`)
    whose first day of the week is numbered 1, its `-u-fw-` and `-u-rg-`
    keys among them.

  With neither, as with `:default`, the day the expression's weeks begin
  on is numbered 1.

  ### Returns

  * The day of the week, or `nil` when the expression names no day or
    several.

  * Raises `ArgumentError` for a day or territory that is none, and
    `Localize.InvalidLocaleError` for a locale that is none.

  ### Examples

      iex> Tempo.day_of_week(~o"2026-06-15")
      1

      iex> Tempo.day_of_week(~o"2026-06-15", :sunday)
      2

      iex> Tempo.day_of_week(~o"2026-06-15[u-fw=sun]")
      2

      iex> Tempo.day_of_week(~o"2026-06-15[u-fw=sun]", :monday)
      1

      iex> Tempo.day_of_week(~o"2026-06-15", locale: "en-US")
      2

      iex> Tempo.day_of_week(~o"2026-06")
      nil

  """
  @spec day_of_week(t(), atom() | keyword()) :: 1..7 | nil
  def day_of_week(expression, starting_on \\ :default)

  # A duration names no day, and has no calendar to count one in.
  def day_of_week(expression, starting_on)
      when is_expression(expression) and starting_on in @week_starts do
    expression
    |> Parts.part(:day_of_week)
    |> Parts.weekday(starting_on, Map.get(expression, :calendar))
  end

  def day_of_week(expression, []) when is_expression(expression) do
    day_of_week(expression, :default)
  end

  def day_of_week(expression, [{_key, _value} | _] = options) when is_expression(expression) do
    Options.check!(options, [:territory, :locale], "Tempo.day_of_week/2")

    case Tempo.Calendar.first_day(options) do
      {:ok, day} -> day_of_week(expression, Enum.at(@week_starts, day))
      {:error, exception} -> raise exception
    end
  end

  def day_of_week(expression, starting_on) when is_expression(expression) do
    raise(ArgumentError, "a week starts on a day, as :monday, not #{inspect(starting_on)}")
  end

  def day_of_week(other, _starting_on) do
    not_an_expression!(other)
  end

  @doc """
  The day of the year an expression names, counted from the year's first
  day.

  ### Arguments

  * `expression` is a `t:t/0`.

  ### Returns

  * The day of the year, from 1; `nil` when the expression names no single
    day.

  ### Examples

      iex> Tempo.day_of_year(~o"2026-06-15")
      166

      iex> Tempo.day_of_year(~o"2026-06")
      nil

  """
  @spec day_of_year(t()) :: pos_integer() | nil
  def day_of_year(expression) when is_expression(expression) do
    Parts.part(expression, :day_of_year)
  end

  def day_of_year(other) do
    not_an_expression!(other)
  end

  @doc """
  The quarter of the year an expression lies in, 1 to 4.

  ### Arguments

  * `expression` is a `t:t/0`.

  ### Returns

  * The quarter, 1 to 4; `nil` when the expression lies in no single
    quarter.

  ### Examples

      iex> Tempo.quarter_of_year(~o"2026-06-15")
      2

      iex> Tempo.quarter_of_year(~o"2026")
      nil

  """
  @spec quarter_of_year(t()) :: 1..4 | nil
  def quarter_of_year(expression) when is_expression(expression) do
    Parts.part(expression, :quarter)
  end

  def quarter_of_year(other) do
    not_an_expression!(other)
  end

  @doc """
  Whether the year an expression names is a leap year of its calendar.

  ### Arguments

  * `expression` is a `t:t/0`.

  ### Returns

  * `true` or `false`.

  * `{:error, %Tempo.ConversionError{reason: :needs_a_year}}` when the
    expression names no year or several.

  ### Examples

      iex> Tempo.leap_year?(~o"2024")
      true

      iex> Tempo.leap_year?(~o"2025-06-15")
      false

  """
  @spec leap_year?(t()) :: boolean() | {:error, error()}
  def leap_year?(expression) when is_expression(expression) do
    Parts.leap_year?(expression)
  end

  def leap_year?(other) do
    not_an_expression(other)
  end

  @doc """
  The number of days in the month an expression names, in its calendar.

  ### Arguments

  * `expression` is a `t:t/0`.

  ### Returns

  * `{:ok, days}`.

  * `{:error, %Tempo.ConversionError{reason: :needs_a_month}}` when the
    expression names no year and month, or several.

  ### Examples

      iex> Tempo.days_in_month(~o"2024-02-15")
      {:ok, 29}

      iex> Tempo.days_in_month(~o"2025-02")
      {:ok, 28}

  """
  @spec days_in_month(t()) :: {:ok, pos_integer()} | {:error, error()}
  def days_in_month(expression) when is_expression(expression) do
    Parts.days_in_month(expression)
  end

  def days_in_month(other) do
    not_an_expression(other)
  end

  @doc """
  The unit an expression is written to: the finest unit of a value, of an
  interval's ends or a set's members. A value ending in a group is written
  to the group's unit.

  ### Arguments

  * `expression` is a `t:t/0` or a `t:Tempo.Duration.t/0`.

  ### Returns

  * The unit, an atom; `nil` for an interval open at both ends, which is
    written to none.

  ### Examples

      iex> Tempo.resolution(~o"2022-11")
      :month

      iex> Tempo.resolution(~o"../..")
      nil

      iex> Tempo.resolution(~o"2022Y1M2G3DU")
      :day

      iex> Tempo.resolution(~o"2026-06-15T10/2026-06-16")
      :hour

  """
  @spec resolution(t() | Duration.t()) :: unit() | nil
  def resolution(expression) when is_expression(expression) do
    Parts.resolution(expression)
  end

  def resolution(other) do
    not_an_expression!(other)
  end

  @doc """
  Whether an expression has a year, so a place on the time line. A value
  with an unspecified year (`X*Y`) has none.

  ### Arguments

  * `expression` is a `t:t/0`.

  ### Returns

  * `true` or `false`.

  ### Examples

      iex> Tempo.anchored?(~o"2022")
      true

      iex> Tempo.anchored?(~o"2M")
      false

      iex> Tempo.anchored?(~o"X*Y2M")
      false

  """
  @spec anchored?(t()) :: boolean()
  def anchored?(expression) when is_expression(expression) do
    Parts.anchored?(expression)
  end

  def anchored?(other) do
    not_an_expression!(other)
  end

  @doc """
  Whether an expression is floating: a reading of a clock with no zone and
  no time shift, which names a civil time but not whose. The complement of
  `zoned?/1`.

  ### Arguments

  * `expression` is a `t:t/0`.

  ### Returns

  * `true` or `false`.

  ### Examples

      iex> Tempo.floating?(~o"2024-01-01")
      true

      iex> Tempo.floating?(~o"2024-01-01T10Z")
      false

      iex> Tempo.floating?(~o"2024-01-01[Australia/Sydney]")
      false

  """
  @spec floating?(t()) :: boolean()
  def floating?(expression) when is_expression(expression) do
    not Parts.zoned?(expression)
  end

  def floating?(other) do
    not_an_expression!(other)
  end

  @doc """
  Whether an expression carries a zone or a time shift, so a place on the
  universal time line. The complement of `floating?/1`.

  A zone written after the expression is its own; an expression with
  none carries the shift its ends, its first value or its members are
  written with.

  ### Arguments

  * `expression` is a `t:t/0`.

  ### Returns

  * `true` or `false`.

  ### Examples

      iex> Tempo.zoned?(~o"2024-01-01[Australia/Sydney]")
      true

      iex> Tempo.zoned?(~o"2024-01-01")
      false

      iex> Tempo.zoned?(~o"{2024-01-01T09Z,2024-01-02T09Z}")
      true

      iex> Tempo.zoned?(~o"R3/2024-01-01T09+02:00/P1D")
      true

  """
  @spec zoned?(t()) :: boolean()
  def zoned?(expression) when is_expression(expression) do
    Parts.zoned?(expression)
  end

  def zoned?(other) do
    not_an_expression!(other)
  end

  @doc """
  Whether every end an expression has is written: an interval with an open
  end is not bounded, nor a recurrence with no end, nor a set that has no
  last member (a selection over a span with no end).

  ### Arguments

  * `expression` is a `t:t/0` or a `t:Tempo.Duration.t/0`.

  ### Returns

  * `true` or `false`. A duration has no end to leave open and is bounded.

  ### Examples

      iex> Tempo.bounded?(~o"2026-06-15")
      true

      iex> Tempo.bounded?(~o"2026-01-15/..")
      false

      iex> Tempo.bounded?(~o"R/2026-01-15/P1D")
      false

      iex> {:ok, mondays} = Tempo.select(~o"2026-06-01/..", ~o"1K")
      iex> Tempo.bounded?(mondays)
      false

  """
  @spec bounded?(t() | Duration.t()) :: boolean()
  def bounded?(expression) when is_expression(expression) do
    Parts.bounded?(expression)
  end

  def bounded?(other) do
    not_an_expression!(other)
  end

  @doc """
  Whether an expression covers no time: a set with no members.

  ### Arguments

  * `expression` is a `t:t/0`.

  ### Returns

  * `true` or `false`.

  ### Examples

      iex> Tempo.empty?(~o"{}")
      true

      iex> Tempo.empty?(~o"2026-06-15")
      false

  """
  @spec empty?(t()) :: boolean()
  def empty?(expression) when is_expression(expression) do
    Parts.empty?(expression)
  end

  def empty?(other) do
    not_an_expression!(other)
  end

  @doc """
  The qualifications of a value: which of its units are uncertain (`?`),
  approximate (`~`) or both (`%`), as a map from unit to qualification.

  ### Arguments

  * `value` is a `t:t/0`.

  ### Returns

  * A map from unit to `:uncertain`, `:approximate` or `:both`; `nil` when
    the value has none.

  ### Examples

      iex> Tempo.qualification(~o"2026-06~-15")
      %{year: :approximate, month: :approximate}

      iex> Tempo.qualification(~o"2026-06-15")
      nil

  """
  @spec qualification(t()) :: qualifications()
  def qualification(%__MODULE__{qualifications: qualifications}) do
    qualifications
  end

  def qualification(other) do
    not_an_expression!(other)
  end

  @doc """
  The qualification of one unit of a value: whether it is uncertain (`?`),
  approximate (`~`) or both (`%`).

  ### Arguments

  * `value` is a `t:t/0`.

  * `unit` is a unit, such as `:year` or `:month`.

  ### Returns

  * `:uncertain`, `:approximate` or `:both`; `nil` when the unit is
    neither.

  ### Examples

      iex> Tempo.qualification(~o"2026-06~-15", :month)
      :approximate

      iex> Tempo.qualification(~o"2026-06~-15", :day)
      nil

  """
  @spec qualification(t(), unit()) :: :uncertain | :approximate | :both | nil
  def qualification(%__MODULE__{qualifications: nil}, _unit) do
    nil
  end

  def qualification(%__MODULE__{qualifications: qualifications}, unit) do
    Map.get(qualifications, unit)
  end

  def qualification(other, _unit) do
    not_an_expression!(other)
  end

  @doc """
  The metadata an expression carries: a map, empty by default.

  ### Arguments

  * `expression` is a `t:t/0`.

  ### Returns

  * The metadata, a map.

  ### Examples

      iex> Tempo.metadata(~o"2026-06-15")
      %{}

      iex> ~o"2026-06-15"
      ...> |> Tempo.put_metadata(%{room: "A"})
      ...> |> Tempo.metadata()
      %{room: "A"}

  """
  @spec metadata(t()) :: map()
  def metadata(%__MODULE__{metadata: metadata}) do
    metadata
  end

  def metadata(other) do
    not_an_expression!(other)
  end

  @doc """
  An expression with metadata merged into what it carries.

  ### Arguments

  * `expression` is a `t:t/0`.

  * `metadata` is a map.

  ### Returns

  * The expression with the metadata merged in, a key given replacing
    the one it carried.

  ### Examples

      iex> ~o"2026-06-15"
      ...> |> Tempo.put_metadata(%{room: "A"})
      ...> |> Tempo.put_metadata(%{owner: "Ann"})
      ...> |> Tempo.metadata()
      %{room: "A", owner: "Ann"}

  """
  @spec put_metadata(t(), map()) :: t()
  def put_metadata(%__MODULE__{metadata: existing} = expression, metadata)
      when is_map(metadata) do
    %{expression | metadata: Map.merge(existing, metadata)}
  end

  def put_metadata(%__MODULE__{}, metadata) do
    raise(ArgumentError, "metadata is a map, not #{inspect(metadata)}")
  end

  def put_metadata(other, _metadata) do
    not_an_expression!(other)
  end

  # ── Selection ─────────────────────────────────────────────────────────

  @doc """
  The values a selector picks in each span of an expression: the Fridays of
  June, Christmas Day in each year of a span, half past ten in a working
  day, a territory's workdays in a term.

  A value is picked where it lies wholly within a period: the weeks of 1 to
  24 April 2027 are the two whole weeks in it, and a week that runs over
  its first or last day is left out. A period that lies within one value is
  itself picked where that value is: an hour of a Monday, asked for
  Mondays, is that hour, and 26 to 30 April, asked for its weeks, is 26 to
  30 April. `members_within/3` keeps the members of one expression lying
  wholly within another.

  A selector is an expression of its own, and means what it says in its own
  calendar: `~o"1K"` is Monday in any base, a Hebrew month and one written
  `[u-fw=sun]` among them, and `~o"1K[u-fw=sun]"` is Sunday.

  ### Arguments

  * `base` is a `t:t/0` with spans: a value, an interval, a set, a bounded
    recurrence. Each span is a period the selector is applied in.

  * `selector` is one of: a `t:t/0` with no year, whose units are the parts
    selected (`~o"12M25D"`, `~o"5K"`, `~o"T02"`, `~o"L1K1IN"`); a span with
    no year, placed in each period it begins in (`~o"T22/T02"`); a
    recurrence, whose occurrences within each period are selected, among
    them the days of the week `workdays/1` and `weekends/1` answer; a list
    or a range of integers, the days of the month; a list of selectors, each
    applied; or a function given each period that answers with a selector
    for it, or `{:error, reason}`.

  * `options` is a keyword list of options.

  ### Options

  * `:within` is a `t:t/0`, the window a base with no end of its own or no
    year is placed in.

  * `:locale` is the locale whose working week a selector that rolls a day
    to a weekday keeps to; the default is the territory in force.

  ### Returns

  * `{:ok, set}`, a `t:t/0` of the `:all` form holding the values picked in
    order, each with its period's metadata.

  * `{:error, %ArgumentError{}}` for a selector of no recognised shape, and
    `{:error, exception}` when the base has no spans or an open start, when
    a season has no dates there, or when a group does not say what it is
    counted in (`~o"1G10DU"`, ten days of what is not said).

  ### Examples

      iex> {:ok, days} = Tempo.select(~o"2026-02", [1, 15])
      iex> Tempo.IntervalSet.map(days, &Tempo.day/1)
      [1, 15]

      iex> {:ok, fridays} = Tempo.select(~o"2026-06", ~o"5K")
      iex> Tempo.IntervalSet.map(fridays, &Tempo.day/1)
      [5, 12, 19, 26]

      iex> Tempo.select(~o"2027-04-01/2027-04-24", ~o"{1..-1}W")
      {:ok, ~o"{2027Y14W,2027Y15W}"}

      iex> {:ok, sundays} = Tempo.select(~o"2027-04[u-fw=sun]", ~o"1K[u-fw=sun]")
      iex> Tempo.IntervalSet.map(sundays, &Tempo.day/1)
      [4, 11, 18, 25]

      iex> {:ok, christmases} = Tempo.select(~o"2026/2028", ~o"12M25D")
      iex> Tempo.IntervalSet.map(christmases, &Tempo.year/1)
      [2026, 2027, 2028]

      iex> {:ok, first_monday} = Tempo.select(~o"2026-06", ~o"L1K1IN")
      iex> Tempo.IntervalSet.members(first_monday)
      [~o"2026-06-01"]

      iex> {:ok, workdays} = Tempo.select(~o"2026-02", Tempo.workdays(:US))
      iex> Tempo.IntervalSet.count(workdays)
      20

      iex> clocks_go_forward = ~o"2024-03-10[America/New_York]"
      iex> {:ok, skipped} = Tempo.select(clocks_go_forward, ~o"T02")
      iex> Tempo.IntervalSet.count(skipped)
      0

  """
  @spec select(t(), term(), keyword()) :: {:ok, t()} | {:error, error()}
  def select(base, selector, options \\ [])

  def select(base, _selector, _options) when not is_struct(base, __MODULE__) do
    not_an_expression(base)
  end

  def select(base, selector, options) do
    with :ok <- Options.check(options, [:within, :locale], "Tempo.select/3"),
         :ok <- locale_with_territory(options),
         {:ok, selector} <- selector(selector),
         {:ok, values} <- Select.select(base, selector, options) do
      one_set(values, base)
    end
  end

  # A `:locale` names the territory whose weekdays a roll keeps to: one that
  # names none is the answer, not a raise part way through the selection.
  defp locale_with_territory(options) do
    case Keyword.fetch(options, :locale) do
      {:ok, locale} -> with {:ok, _territory} <- Tempo.Territory.resolve(locale), do: :ok
      :error -> :ok
    end
  end

  # A selector may be given as the `{:ok, _}` that `workdays/1` and `weekends/1` return.
  defp selector({:ok, selector}) do
    {:ok, selector}
  end

  defp selector({:error, _} = error) do
    error
  end

  defp selector(selector) do
    {:ok, selector}
  end

  @doc """
  `select/3`, returning the set or raising.

  ### Arguments

  * The arguments are those of `select/3`.

  ### Options

  * The options of `select/3`.

  ### Returns

  * What `select/3` returns as `{:ok, answer}`, the answer alone. The
    error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> ~o"2026-06"
      ...> |> Tempo.select!(~o"5K")
      ...> |> Tempo.IntervalSet.count()
      4

  """
  @spec select!(t(), term(), keyword()) :: t()
  def select!(base, selector, options \\ []) do
    case select(base, selector, options) do
      {:ok, set} -> set
      {:error, exception} -> raise exception
    end
  end

  # ── Workdays ──────────────────────────────────────────────────────────

  @doc """
  The workdays of a territory as a selector: the days of the week it works,
  numbered from Monday as `~o"1K"` is Monday.

  The days off are not part of it. Take them out of what it selects with
  `difference/2`, or give them to the workday functions as `:except`, so
  that the working week and the holidays stay two expressions (decision
  125).

  ### Arguments

  * `territory` is a territory code (`:US`, `:SA`, `:IN`), a locale or
    `nil`, resolved by `Tempo.Territory.resolve/1`: the weekdays and the
    weekend come from CLDR through Localize, and `nil` is the configured
    `:default_territory`, then the current locale's.

  ### Returns

  * `{:ok, selector}`, a `t:t/0` naming the days of the week.

  * `{:error, exception}` for a territory Localize does not know.

  ### Examples

      iex> Tempo.workdays(:BR)
      {:ok, ~o"{1..5}K"}

      iex> Tempo.workdays(:SA)
      {:ok, ~o"{1..4,7}K"}

      iex> {:ok, weekdays} = Tempo.select(~o"2026-02", Tempo.workdays(:BR))
      iex> {:ok, business_days} = Tempo.difference(weekdays, ~o"{2026-02-16,2026-02-17}")
      iex> Tempo.IntervalSet.count(business_days)
      18

  """
  @spec workdays(term()) :: {:ok, t()} | {:error, error()}
  def workdays(territory \\ nil) do
    Workdays.selector(territory, :weekdays)
  end

  @doc """
  `workdays/1`, returning the workdays or raising: for a territory written
  in the code, in a pipeline, as an argument or in a module attribute.

  ### Arguments

  * The argument is that of `workdays/1`.

  ### Returns

  * What `workdays/1` returns as `{:ok, answer}`, the answer alone. The
    error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> Tempo.workdays!(:IN)
      ~o"{1..6}K"

      iex> ~o"2026-02"
      ...> |> Tempo.select!(Tempo.workdays!(:BR))
      ...> |> Tempo.IntervalSet.count()
      20

  """
  @spec workdays!(term()) :: t()
  def workdays!(territory \\ nil) do
    case workdays(territory) do
      {:ok, workdays} -> workdays
      {:error, exception} -> raise exception
    end
  end

  @doc """
  The workdays of a territory held with its days off, as 2.11 and before
  made them: a value the workday functions and `select/3` take in place of
  a territory.

  Deprecated: the working week and the holidays are two expressions
  (decision 125). Use `workdays/1` for the working week, give the holidays
  to the workday functions as `:except`, and take them off a selection
  with `difference/3`. Kept so that code written for 2.11 runs (decision
  127).

  ### Arguments

  * `territory` is a territory code, a locale or `nil`, as for
    `workdays/1`.

  * `options` is a keyword list of options.

  ### Options

  * `:except` is a `t:t/0` with spans, the days off.

  ### Returns

  * `{:ok, workdays}`, a value the workday functions and `select/3` take
    in place of a territory.

  * `{:error, %ArgumentError{}}` for a territory Localize does not know, an
    option this function does not take, or days off that are not a
    `t:t/0`.

  """
  @deprecated "Use Tempo.workdays/1, and give the holidays as except: to the workday functions"
  @spec workdays(term(), keyword()) :: {:ok, struct()} | {:error, error()}
  def workdays(territory, options) do
    with :ok <- Options.check(options, [:except], "Tempo.workdays/2"),
         do: Workdays.new(territory, Keyword.get(options, :except))
  end

  @doc """
  The deprecated `workdays/2`, returning the workdays or raising.

  ### Arguments

  * The arguments are those of `workdays/2`.

  ### Options

  * The options of `workdays/2`.

  ### Returns

  * What `workdays/2` returns as `{:ok, answer}`, the answer alone. The
    error it returns as `{:error, exception}` is raised.

  """
  @deprecated "Use Tempo.workdays!/1, and give the holidays as except: to the workday functions"
  @spec workdays!(term(), keyword()) :: struct()
  def workdays!(territory, options) do
    Options.check!(options, [:except], "Tempo.workdays!/2")

    case Workdays.new(territory, Keyword.get(options, :except)) do
      {:ok, workdays} -> workdays
      {:error, exception} -> raise exception
    end
  end

  @doc """
  The weekend of a territory as a selector: the days of the week its
  weekend falls on.

  ### Arguments

  * `territory` is a territory code, a locale or `nil`, as for
    `workdays/1`.

  ### Returns

  * `{:ok, selector}`, a `t:t/0` naming the days of the week.

  * `{:error, exception}` for a territory Localize does not know.

  ### Examples

      iex> Tempo.weekends(:SA)
      {:ok, ~o"{5,6}K"}

      iex> {:ok, weekends} = Tempo.weekends(:US)
      iex> {:ok, days} = Tempo.select(~o"2026-06-15/2026-06-21", weekends)
      iex> Tempo.IntervalSet.map(days, &Tempo.day/1)
      [20, 21]

  """
  @spec weekends(term()) :: {:ok, t()} | {:error, error()}
  def weekends(territory \\ nil) do
    Workdays.selector(territory, :weekend)
  end

  @doc """
  Whether a value, a day or finer, falls on a workday: a day of the working
  week that is not a day off.

  ### Arguments

  * `value` is a `t:t/0` within one day.

  * `workdays` is the working week: a territory code, a locale or `nil`, as
    for `workdays/1`, or the days of the week as a selector, one
    `workdays/1` answers or one written (`~o"{1..4}K"`).

  * `options` is a keyword list of options.

  ### Options

  * `:except` is a `t:t/0` with spans, the days off: a set of dates, a
    recurrence, a holiday set.

  ### Returns

  * `true` or `false`.

  * Raises a `Tempo.ConversionError` for a value that names several days,
    and the `ArgumentError` for a working week of no known shape or an
    option this function does not take, as a predicate raises rather than
    answers an error that `Enum.filter/2` would read as true.

  ### Examples

      iex> Tempo.workday?(~o"2026-06-15", :US)
      true

      iex> Tempo.workday?(~o"2026-06-19", :US, except: ~o"2026-06-19")
      false

      iex> Tempo.workday?(~o"2026-06-19", ~o"{1..4}K")
      false

  """
  @spec workday?(t(), term(), keyword()) :: boolean()
  def workday?(value, workdays \\ nil, options \\ [])

  def workday?(value, workdays, options) when is_expression(value) do
    case workdays_with(workdays, options, "Tempo.workday?/3") do
      {:ok, workdays} -> answered(Workdays.workday?(value, workdays))
      {:error, exception} -> raise exception
    end
  end

  def workday?(other, _workdays, _options) do
    not_an_expression!(other)
  end

  @doc """
  Whether a value, a day or finer, falls on the weekend: a day of the week
  outside the working week.

  ### Arguments

  * `value` is a `t:t/0` within one day.

  * `workdays` is the working week, as for `workday?/3`: the weekend is the
    days of the week it leaves out.

  ### Returns

  * `true` or `false`.

  * Raises a `Tempo.ConversionError` for a value that names several days,
    and the `ArgumentError` for a working week of no known shape, as a
    predicate raises rather than answers an error that `Enum.filter/2`
    would read as true.

  ### Examples

      iex> Tempo.weekend?(~o"2026-06-13", :US)
      true

      iex> Tempo.weekend?(~o"2026-06-19", :SA)
      true

  """
  @spec weekend?(t(), term()) :: boolean()
  def weekend?(value, workdays \\ nil)

  def weekend?(value, workdays) when is_expression(value) do
    case Workdays.new(workdays) do
      {:ok, workdays} -> answered(Workdays.weekend?(value, workdays))
      {:error, exception} -> raise exception
    end
  end

  def weekend?(other, _workdays) do
    not_an_expression!(other)
  end

  @doc """
  A value moved by a number of workdays, forward for a positive count and
  back for a negative one, stepping over the weekend and the days off.

  ### Arguments

  * `value` is a `t:t/0` within one day.

  * `count` is the number of workdays to move, an integer.

  * `workdays` is the working week, as for `workday?/3`.

  * `options` is a keyword list of options.

  ### Options

  * `:except` is a `t:t/0` with spans, the days off stepped over: a set of
    dates, a recurrence, a holiday set.

  ### Returns

  * `{:ok, workday}`, a `t:t/0`.

  * `{:error, %Tempo.ConversionError{reason: :open}}` when the days off
    never end in the direction moved, and `{:error, exception}` for a value
    that names several days, a working week of no known shape or an option
    this function does not take.

  ### Examples

      iex> Tempo.add_workdays(~o"2026-06-12", 3, :US)
      {:ok, ~o"2026-06-17"}

      iex> Tempo.add_workdays(~o"2026-06-15", -1, :US)
      {:ok, ~o"2026-06-12"}

      iex> Tempo.add_workdays(~o"2026-07-02", 1, :US, except: ~o"2026-07-03")
      {:ok, ~o"2026-07-06"}

  """
  @spec add_workdays(t(), integer(), term(), keyword()) ::
          {:ok, t()} | {:error, error()}
  def add_workdays(value, count, workdays \\ nil, options \\ [])

  def add_workdays(value, count, workdays, options) when is_expression(value) do
    with {:ok, workdays} <- workdays_with(workdays, options, "Tempo.add_workdays/4"),
         do: Workdays.add(value, count, workdays)
  end

  def add_workdays(other, _count, _workdays, _options) do
    not_an_expression(other)
  end

  @doc """
  The first workday after a value.

  ### Arguments

  * `value` is a `t:t/0` within one day.

  * `workdays` is the working week, as for `workday?/3`.

  * `options` is a keyword list of options.

  ### Options

  * `:except` is a `t:t/0` with spans, the days off stepped over: a set of
    dates, a recurrence, a holiday set.

  ### Returns

  * `{:ok, workday}`, a `t:t/0`.

  * `{:error, %Tempo.ConversionError{reason: :open}}` when the days off
    never end after the value, and `{:error, exception}` for a value that
    names several days, a working week of no known shape or an option this
    function does not take.

  ### Examples

      iex> Tempo.next_workday(~o"2026-06-12", :US)
      {:ok, ~o"2026-06-15"}

      iex> Tempo.next_workday(~o"2026-06-12", :US, except: ~o"2026-06-15")
      {:ok, ~o"2026-06-16"}

  """
  @spec next_workday(t(), term(), keyword()) :: {:ok, t()} | {:error, error()}
  def next_workday(value, workdays \\ nil, options \\ [])

  def next_workday(value, workdays, options) when is_expression(value) do
    with {:ok, workdays} <- workdays_with(workdays, options, "Tempo.next_workday/3"),
         do: Workdays.step(value, 1, workdays)
  end

  def next_workday(other, _workdays, _options) do
    not_an_expression(other)
  end

  @doc """
  The last workday before a value.

  ### Arguments

  * `value` is a `t:t/0` within one day.

  * `workdays` is the working week, as for `workday?/3`.

  * `options` is a keyword list of options.

  ### Options

  * `:except` is a `t:t/0` with spans, the days off stepped over: a set of
    dates, a recurrence, a holiday set.

  ### Returns

  * `{:ok, workday}`, a `t:t/0`.

  * `{:error, %Tempo.ConversionError{reason: :open}}` when the days off
    never end before the value, and `{:error, exception}` for a value that
    names several days, a working week of no known shape or an option this
    function does not take.

  ### Example

      iex> Tempo.previous_workday(~o"2026-06-15", :US)
      {:ok, ~o"2026-06-12"}

  """
  @spec previous_workday(t(), term(), keyword()) :: {:ok, t()} | {:error, error()}
  def previous_workday(value, workdays \\ nil, options \\ [])

  def previous_workday(value, workdays, options) when is_expression(value) do
    with {:ok, workdays} <- workdays_with(workdays, options, "Tempo.previous_workday/3"),
         do: Workdays.step(value, -1, workdays)
  end

  def previous_workday(other, _workdays, _options) do
    not_an_expression(other)
  end

  @doc """
  The nearest workday to a value: the value itself when it is one, else the
  closer of the next and the previous, the next on a tie.

  ### Arguments

  * `value` is a `t:t/0` within one day.

  * `workdays` is the working week, as for `workday?/3`.

  * `options` is a keyword list of options.

  ### Options

  * `:except` is a `t:t/0` with spans, the days off stepped over: a set of
    dates, a recurrence, a holiday set.

  ### Returns

  * `{:ok, workday}`, a `t:t/0`.

  * `{:error, %Tempo.ConversionError{reason: :open}}` when the days off
    never end either way from the value, and `{:error, exception}` for a
    value that names several days, a working week of no known shape or an
    option this function does not take.

  ### Examples

      iex> Tempo.nearest_workday(~o"2026-06-13", :US)
      {:ok, ~o"2026-06-12"}

      iex> Tempo.nearest_workday(~o"2026-06-14", :US)
      {:ok, ~o"2026-06-15"}

  """
  @spec nearest_workday(t(), term(), keyword()) :: {:ok, t()} | {:error, error()}
  def nearest_workday(value, workdays \\ nil, options \\ [])

  def nearest_workday(value, workdays, options) when is_expression(value) do
    with {:ok, workdays} <- workdays_with(workdays, options, "Tempo.nearest_workday/3"),
         do: Workdays.nearest(value, workdays)
  end

  def nearest_workday(other, _workdays, _options) do
    not_an_expression(other)
  end

  @doc """
  A value rolled to a workday by a business day convention: itself when it
  is a workday, else the workday the convention names.

  ### Arguments

  * `value` is a `t:t/0` within one day.

  * `workdays` is the working week, as for `workday?/3`.

  * `options` is a keyword list of options.

  ### Options

  * `:roll` is `:following` (the default), `:preceding`, `:nearest` (the
    closer of the two, the one after on a tie), or one of
    `:modified_following`, `:modified_preceding` and `:modified_nearest`;
    the modified conventions turn back when the roll would leave the month.

  * `:except` is a `t:t/0` with spans, the days off rolled over: a set of
    dates, a recurrence, a holiday set.

  ### Returns

  * `{:ok, workday}`, a `t:t/0`.

  * `{:error, %ArgumentError{}}` for a convention or an option this
    function does not take, `{:error, %Tempo.ConversionError{reason:
    :open}}` when the days off never end the way the value is rolled, and
    `{:error, exception}` for a value that names several days or a working
    week of no known shape.

  ### Examples

      iex> Tempo.roll_to_workday(~o"2026-05-30", :US)
      {:ok, ~o"2026-06-01"}

      iex> Tempo.roll_to_workday(~o"2026-05-30", :US, roll: :modified_following)
      {:ok, ~o"2026-05-29"}

      iex> Tempo.roll_to_workday(~o"2026-11-01", :US, roll: :modified_preceding)
      {:ok, ~o"2026-11-02"}

      iex> Tempo.roll_to_workday(~o"2026-07-04", :US, roll: :nearest, except: ~o"2026-07-03")
      {:ok, ~o"2026-07-06"}

  """
  @spec roll_to_workday(t(), term(), keyword()) ::
          {:ok, t()} | {:error, error()}
  def roll_to_workday(value, workdays \\ nil, options \\ []) do
    with :ok <- Options.check(options, [:roll, :except], "Tempo.roll_to_workday/3"),
         {:ok, workdays} <- Workdays.new(workdays, Keyword.get(options, :except)),
         do: Workdays.roll(value, workdays, Keyword.get(options, :roll, :following))
  end

  @doc """
  How many workdays an expression's days hold.

  ### Arguments

  * `expression` is a `t:t/0` with an end: a value, an interval, a set.

  * `workdays` is the working week, as for `workday?/3`.

  * `options` is a keyword list of options.

  ### Options

  * `:except` is a `t:t/0` with spans, the days off stepped over: a set of
    dates, a recurrence, a holiday set.

  ### Returns

  * `{:ok, count}`, a non-negative integer.

  * `{:error, %Tempo.ConversionError{reason: :unbounded}}` for an
    expression with no end, and `{:error, exception}` for a working week
    of no known shape or an option this function does not take.

  ### Examples

      iex> Tempo.count_workdays(~o"2026-06", :US)
      {:ok, 22}

      iex> Tempo.count_workdays(~o"2026-06", :US, except: ~o"2026-06-19")
      {:ok, 21}

  """
  @spec count_workdays(t(), term(), keyword()) ::
          {:ok, non_neg_integer()} | {:error, error()}
  def count_workdays(expression, workdays \\ nil, options \\ [])

  def count_workdays(expression, workdays, options) when is_expression(expression) do
    with {:ok, workdays} <- workdays_with(workdays, options, "Tempo.count_workdays/3"),
         do: Workdays.count(expression, workdays)
  end

  def count_workdays(other, _workdays, _options) do
    not_an_expression(other)
  end

  # A working week and the days off a workday function is given as `:except`.
  defp workdays_with(workdays, options, function) do
    with :ok <- Options.check(options, [:except], function) do
      Workdays.new(workdays, Keyword.get(options, :except))
    end
  end

  # ── Elixir's dates and times ──────────────────────────────────────────

  @doc """
  A Tempo value from one of Elixir's date and time structs.

  A `Date` is a day, a `Time` a second, a `NaiveDateTime` a floating
  second, a `DateTime` a second in its zone (UTC as `Z`), each in the
  struct's calendar; a `Date.Range` is the span of its days; an Elixir
  `Duration` a `t:Tempo.Duration.t/0`. A `DateTime` at the second showing
  of a reading its zone's clock shows twice keeps its offset, which says
  which showing it is.

  ### Arguments

  * `value` is a `t:Date.t/0`, `t:Time.t/0`, `t:NaiveDateTime.t/0`,
    `t:DateTime.t/0`, `t:Date.Range.t/0` or `t:Duration.t/0`.

  * `options` is a keyword list of options.

  ### Options

  * `:resolution` is a unit the value is written at, as `at_resolution/2`
    writes it.

  ### Returns

  * `{:ok, value}`.

  * `{:error, %Tempo.ConversionError{}}` for anything else, and for a
    stepped or descending range.

  ### Examples

      iex> Tempo.from_elixir(~D[2022-06-15])
      {:ok, ~o"2022-06-15"}

      iex> Tempo.from_elixir(~N[2022-06-15 10:30:00])
      {:ok, ~o"2022-06-15T10:30:00"}

      iex> Tempo.from_elixir(~U[2022-06-15 10:30:00Z])
      {:ok, ~o"2022-06-15T10:30:00Z"}

      iex> Tempo.from_elixir(Date.range(~D[2026-07-01], ~D[2026-07-31]))
      {:ok, ~o"2026-07-01/2026-07-31"}

      iex> Tempo.from_elixir(~N[2022-06-15 10:30:00], resolution: :day)
      {:ok, ~o"2022-06-15"}

  """
  @spec from_elixir(term(), keyword()) :: {:ok, t() | Duration.t()} | {:error, error()}
  def from_elixir(value, options \\ []) do
    with :ok <- Options.check(options, [:resolution], "Tempo.from_elixir/2"),
         do: Interop.from(value, options)
  end

  @doc """
  `from_elixir/2`, returning the value or raising.

  ### Arguments

  * The arguments are those of `from_elixir/2`.

  ### Options

  * The options of `from_elixir/2`.

  ### Returns

  * What `from_elixir/2` returns as `{:ok, answer}`, the answer alone. The
    error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> Tempo.from_elixir!(~T[10:30:00])
      ~o"T10:30:00"

  """
  @spec from_elixir!(term(), keyword()) :: t() | Duration.t()
  def from_elixir!(value, options \\ []) do
    case from_elixir(value, options) do
      {:ok, tempo} -> tempo
      {:error, exception} -> raise exception
    end
  end

  for {name, struct, example, answer} <- [
        {:from_date, Date, "~D[2022-06-15]", ~s(~o"2022-06-15")},
        {:from_time, Time, "~T[10:30:00]", ~s(~o"T10:30:00")},
        {:from_naive_datetime, NaiveDateTime, "~N[2022-06-15 10:30:00]",
         ~s(~o"2022-06-15T10:30:00")},
        {:from_datetime, DateTime, "~U[2022-06-15 10:30:00Z]", ~s(~o"2022-06-15T10:30:00Z")}
      ] do
    @doc """
    A Tempo value from a `#{inspect(struct)}`, as `from_elixir/2` reads one.

    ### Arguments

    * `value` is a `t:#{inspect(struct)}.t/0`.

    ### Returns

    * The value, a `t:t/0`. Anything but a `#{inspect(struct)}` raises a
      `Tempo.ConversionError`.

    ### Examples

        iex> Tempo.#{name}(#{example})
        #{answer}

    """
    @spec unquote(name)(unquote(struct).t()) :: t()
    def unquote(name)(%unquote(struct){} = value) do
      from_elixir!(value)
    end

    def unquote(name)(other) do
      raise(ConversionError.exception(value: other, reason: :not_an_elixir_value))
    end
  end

  @doc """
  The Elixir struct a value fills: a `Date` for a day, a `Time` for a time
  of day, a `NaiveDateTime` for a floating date and time, a `DateTime` for
  one with a zone or a shift, and an Elixir `Duration` for a duration. A
  day is a day however it is written: a calendar date, an ordinal date, a
  week date, or a date of a traditional month. An interval of two dates is
  the `Date.Range` of them, which holds its last day as the interval does;
  one with a duration for an end is the range of the dates it runs between.

  ### Arguments

  * `value` is a `t:t/0` or a `t:Tempo.Duration.t/0`.

  ### Returns

  * `{:ok, struct}`, or `{:ok, range}` with a `t:Date.Range.t/0` for an
    interval of two dates.

  * `{:error, %Tempo.ConversionError{}}` for a value coarser than a day, a
    value that names several, an interval whose ends are not both dates, or
    any other expression.

  ### Examples

      iex> Tempo.to_elixir(~o"2026-06-15")
      {:ok, ~D[2026-06-15]}

      iex> Tempo.to_elixir(~o"2026-06-15T10:30")
      {:ok, ~N[2026-06-15 10:30:00]}

      iex> Tempo.to_elixir(~o"2026-06-15T10:30:00Z")
      {:ok, ~U[2026-06-15 10:30:00Z]}

      iex> Tempo.to_elixir(~o"PT8H")
      {:ok, Duration.new!(hour: 8)}

      iex> Tempo.to_elixir(~o"2026-06-15/2026-06-20")
      {:ok, Date.range(~D[2026-06-15], ~D[2026-06-20])}

      iex> Tempo.to_elixir(~o"2026-06-15/P6D")
      {:ok, Date.range(~D[2026-06-15], ~D[2026-06-20])}

      iex> Tempo.to_elixir(~o"2026-W23-4T10:30")
      {:ok, ~N[2026-06-04 10:30:00]}

      iex> {:error, %Tempo.ConversionError{}} = Tempo.to_elixir(~o"2026-06")

  """
  @spec to_elixir(t() | Duration.t()) :: {:ok, struct()} | {:error, error()}
  # A span with a duration for an end is the span of its two ends first.
  def to_elixir(%__MODULE__{form: {:span, from, to}} = span)
      when is_struct(from, Duration) or is_struct(to, Duration) do
    with {:ok, resolved} <- to_interval(span), do: Interop.to(resolved)
  end

  def to_elixir(value) do
    Interop.to(value)
  end

  @doc """
  The `Date` of a value written to the day or finer, on any axis. A span of
  exactly one period, such as a day a recurrence falls on, is the value
  `inspect/1` shows it as.

  ### Arguments

  * `value` is a `t:t/0`.

  ### Returns

  * `{:ok, date}`, a `t:Date.t/0`.

  * `{:error, %Tempo.ConversionError{}}` for a value coarser than a day, a
    value with no date, a span of more than one period, or any other
    expression.

  ### Examples

      iex> Tempo.to_date(~o"2026-06-15T10:30")
      {:ok, ~D[2026-06-15]}

      iex> Tempo.to_date(~o"2026-W25-3")
      {:ok, ~D[2026-06-17]}

      iex> {:ok, in_2027} = Tempo.to_interval(~o"R/../P1Y/FL11M4K4IN", within: ~o"2027")
      iex> {:ok, [thanksgiving]} = Tempo.members(in_2027)
      iex> Tempo.to_date(thanksgiving)
      {:ok, ~D[2027-11-25]}

  """
  @spec to_date(t()) :: {:ok, Date.t()} | {:error, error()}
  def to_date(value) when is_expression(value) do
    Interop.to_date(value)
  end

  def to_date(other) do
    not_an_expression(other)
  end

  @doc """
  The `Time` of a value with a time of day; units it does not write are zero.
  A span of exactly one period is the value `inspect/1` shows it as.

  ### Arguments

  * `value` is a `t:t/0`.

  ### Returns

  * `{:ok, time}`, a `t:Time.t/0`.

  * `{:error, %Tempo.ConversionError{}}` for a value with no time of day,
    a span of more than one period, or any other expression.

  ### Examples

      iex> Tempo.to_time(~o"2026-06-15T10:30")
      {:ok, ~T[10:30:00]}

  """
  @spec to_time(t()) :: {:ok, Time.t()} | {:error, error()}
  def to_time(value) when is_expression(value) do
    Interop.to_time(value)
  end

  def to_time(other) do
    not_an_expression(other)
  end

  @doc """
  The `NaiveDateTime` of a value written to the day or finer; units it does
  not write are zero, and a zone is dropped. A span of exactly one period
  is the value `inspect/1` shows it as.

  ### Arguments

  * `value` is a `t:t/0`.

  ### Returns

  * `{:ok, datetime}`, a `t:NaiveDateTime.t/0`.

  * `{:error, %Tempo.ConversionError{}}` for a value coarser than a day, a
    value with no date, a span of more than one period, or any other
    expression.

  ### Examples

      iex> Tempo.to_naive_datetime(~o"2026-06-15")
      {:ok, ~N[2026-06-15 00:00:00]}

  """
  @spec to_naive_datetime(t()) :: {:ok, NaiveDateTime.t()} | {:error, error()}
  def to_naive_datetime(value) when is_expression(value) do
    Interop.to_naive(value)
  end

  def to_naive_datetime(other) do
    not_an_expression(other)
  end

  @doc """
  The `DateTime` of a value with a zone or a time shift. A span of exactly
  one period is the value `inspect/1` shows it as.

  ### Arguments

  * `value` is a `t:t/0`.

  ### Returns

  * `{:ok, datetime}`, in the value's zone, or in UTC for a shift.

  * `{:error, %Tempo.ConversionError{reason: :floating}}` for a value with
    neither.

  * `{:error, %Tempo.ConversionError{}}` for a span of more than one
    period, or any other expression.

  ### Examples

      iex> {:ok, paris} = Tempo.to_datetime(~o"2026-06-15T10:30[Europe/Paris]")
      iex> {paris.time_zone, paris.hour}
      {"Europe/Paris", 10}

      iex> {:error, %Tempo.ConversionError{reason: :floating}} = Tempo.to_datetime(~o"2026-06-15T10:30")

  """
  @spec to_datetime(t()) :: {:ok, DateTime.t()} | {:error, error()}
  def to_datetime(value) when is_expression(value) do
    Interop.to_datetime(value)
  end

  def to_datetime(other) do
    not_an_expression(other)
  end

  # ── Now ───────────────────────────────────────────────────────────────

  @doc """
  The current second in a zone, from the configured `Tempo.Clock`.

  ### Arguments

  * `zone` is an IANA zone name; the default is `"Etc/UTC"`.

  ### Returns

  * `{:ok, value}`, a `t:t/0` at second resolution in the zone.

  * `{:error, %Tempo.ZoneError{}}` for a zone the database does not know.

  ### Examples

      iex> {:ok, now} = Tempo.now("Europe/London")
      iex> Tempo.resolution(now)
      :second

      iex> {:error, %Tempo.ZoneError{}} = Tempo.now("Continent/Imaginary")

  """
  @spec now(String.t()) :: {:ok, t()} | {:error, error()}
  def now(zone \\ "Etc/UTC")

  def now(zone) when is_binary(zone) do
    Interop.now(zone)
  end

  def now(other) do
    not_a_zone(other)
  end

  @doc """
  The current second in UTC.

  ### Returns

  * The current second, a `t:t/0` in `Etc/UTC`.

  ### Examples

      iex> Tempo.zoned?(Tempo.utc_now())
      true

  """
  @spec utc_now() :: t()
  def utc_now do
    {:ok, now} = now("Etc/UTC")
    now
  end

  @doc """
  Today's date in a zone: a floating day.

  ### Arguments

  * `zone` is an IANA zone name; the default is `"Etc/UTC"`.

  ### Returns

  * `{:ok, value}`, a `t:t/0` at day resolution with no zone.

  * `{:error, %Tempo.ZoneError{}}` for a zone the database does not know.

  ### Examples

      iex> {:ok, today} = Tempo.today("Australia/Sydney")
      iex> Tempo.resolution(today)
      :day

  """
  @spec today(String.t()) :: {:ok, t()} | {:error, error()}
  def today(zone \\ "Etc/UTC") do
    with {:ok, now} <- now(zone),
         {:ok, day} <- trunc(now, :day),
         do: {:ok, %{day | zone: nil, shift: nil}}
  end

  @doc """
  Today's date in UTC.

  ### Returns

  * Today's date in UTC, a `t:t/0` at day resolution with no zone.

  ### Examples

      iex> Tempo.floating?(Tempo.utc_today())
      true

  """
  @spec utc_today() :: t()
  def utc_today do
    {:ok, today} = today("Etc/UTC")
    today
  end

  # ── Words ─────────────────────────────────────────────────────────────

  @doc """
  A locale's words for an expression, through Localize and CLDR.

  An expression is shown as the time it covers. A value written to a year,
  a month or a day is that year, month or day, and one written to a clock
  unit is its date and time. A quarter is its number ("Q2 2026"), and one
  before the year 1, which CLDR has no format for, its months. A week runs
  from its first day to its last (a locale numbers its weeks by rules of
  its own), a meteorological season from its first month to its last, an
  astronomical season from its first day to its last, and a decade or a
  century from its first year to its last. A format that asks for a finer field than a value has shows it
  as the finer units it covers: a month in `:yMMMd` is its first day to
  its last. A value with no year and a list is the locale's list of its
  entries, a run of three or more of its finest unit as a range: the days
  of the week `~o"{1..4,7}K"` are "Mon – Thu and Sun". A week or a day of
  the year has words only with its year. An interval runs from its first
  end to its last as the finer of the two is written. An expression of
  several spans is their list, and a one-of set its alternatives. A
  duration is its units. A year before 1 is shown with its era.

  ### Arguments

  * `expression` is a `t:t/0` or a `t:Tempo.Duration.t/0`.

  * `options` is a keyword list of options.

  ### Options

  * `:locale` is a CLDR locale; the default is Localize's.

  * `:format` is a CLDR format (`:short`, `:medium`, `:long`, `:full`) or a
    skeleton (`:yMMMd`).

  * `:within` is a `t:t/0`, the window an expression with no year or no end
    is placed in.

  * `:number_system` and `:prefer` are Localize's: the digits a number is
    written in, and which of a locale's variants of a format is taken.

  * `:except` is a list of the units a duration's words leave out.

  ### Returns

  * `{:ok, words}`.

  * `{:error, exception}`: a `Tempo.ConversionError` with reason `:open`
    for an interval with an open end and `:needs_a_year` for an expression
    with no year that the units alone cannot show (a week, a day of the
    year, a season), an `ArgumentError` for
    an option it does not take, or Localize's own error.

  ### Examples

      iex> Tempo.to_string(~o"2026-06-15")
      {:ok, "Jun 15, 2026"}

      iex> Tempo.to_string(~o"2026-06", format: :long)
      {:ok, "June 2026"}

      iex> Tempo.to_string(~o"2026Y2q")
      {:ok, "Q2 2026"}

      iex> Tempo.to_string(~o"2q", format: :long)
      {:ok, "2nd quarter"}

      iex> Tempo.to_string(~o"2026-06-15", format: :long, locale: "fr")
      {:ok, "15 juin 2026"}

      iex> Tempo.to_string(~o"2026/2028")
      {:ok, "2026 – 2028"}

      iex> Tempo.to_string(~o"R3/2026-06-15/P1D")
      {:ok, "Jun 15, 2026, Jun 16, 2026, and Jun 17, 2026"}

      iex> Tempo.to_string(~o"[2026-06-15,2026-07-04]")
      {:ok, "Jun 15, 2026 or Jul 4, 2026"}

      iex> Tempo.to_string(~o"{1..5}K", format: :long)
      {:ok, "Monday\u2009–\u2009Friday"}

      iex> Tempo.to_string(~o"-0044-03-15")
      {:ok, "Mar 15, 45 BC"}

      iex> Tempo.to_string(~o"P1Y6M")
      {:ok, "1 year, 6 months"}

      iex> {:error, %Tempo.ConversionError{reason: :open}} = Tempo.to_string(~o"2026-06-15/..")

      iex> {:error, %Tempo.ConversionError{reason: :needs_a_year}} = Tempo.to_string(~o"1W")

  """
  @spec to_string(t() | Duration.t(), keyword()) :: {:ok, String.t()} | {:error, error()}
  def to_string(expression, options \\ []) do
    with :ok <- Options.check(options, @words_options, "Tempo.to_string/2"),
         do: Format.to_string(expression, options)
  end

  @doc """
  `to_string/2`, returning the words or raising.

  ### Arguments

  * The arguments are those of `to_string/2`.

  ### Options

  * The options of `to_string/2`.

  ### Returns

  * What `to_string/2` returns as `{:ok, answer}`, the answer alone. The
    error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> Tempo.to_string!(~o"2026-06-15")
      "Jun 15, 2026"

  """
  @spec to_string!(t() | Duration.t(), keyword()) :: String.t()
  def to_string!(expression, options \\ []) do
    case to_string(expression, options) do
      {:ok, words} -> words
      {:error, exception} -> raise exception
    end
  end

  @doc """
  A locale's words for where an expression starts relative to another:
  yesterday, in 3 hours, next year.

  Where no unit is asked for, the difference is counted in the largest unit
  of which a whole one lies between the two starts, and never in one finer
  than the expression is written to: two minutes across midnight are two
  minutes, 1 February is tomorrow from 31 January, and the year a day is in
  is this year. A year, a quarter, a month, a week and a day are counted by
  the calendar's own on the expression's clock, and an hour, a minute and a
  second by those that pass.

  ### Arguments

  * `expression` is a `t:t/0` with a year.

  * `options` is a keyword list of options.

  ### Options

  * `:from` is the `t:t/0` the words are relative to; the default is
    `utc_now/0`.

  * `:unit` is the unit counted in: `:year`, `:quarter`, `:month`, `:week`,
    `:day`, `:hour`, `:minute` or `:second`.

  * `:format` is `:standard` (the default), `:short` or `:narrow`, and
    `:locale` a CLDR locale.

  * `:numeric` is `:auto` (the default), which takes a locale's word for a
    difference it has one for (yesterday, next year), or `:always`, which
    counts it (1 day ago, in 1 year).

  A `:from` of another calendar is brought to the expression's, so a Hebrew
  date is counted in Hebrew months and years from a Gregorian one.

  A floating expression, one with no zone, is counted from a zoned `:from`
  on that zone's clock, and a zoned one from a floating `:from` on its own:
  the day after the day a clock shows is tomorrow, whichever of the two the
  clock belongs to. This is the one place a floating value stands beside a
  zoned one.

  ### Returns

  * `{:ok, words}`.

  * `{:error, %Tempo.ConversionError{reason: :needs_a_year}}` when either
    has no year, and `:open` when the expression has no start.

  * `{:error, %ArgumentError{}}` for an option it does not take or a unit
    it does not count in.

  ### Examples

      iex> now = ~o"2026-06-15T12:00:00Z"
      iex> Tempo.to_relative_string(~o"2026-06-14T12:00:00Z", from: now)
      {:ok, "yesterday"}

      iex> now = ~o"2026-06-15T12:00:00Z"
      iex> Tempo.to_relative_string(~o"2026-06-15T15:00:00Z", from: now)
      {:ok, "in 3 hours"}

      iex> Tempo.to_relative_string(~o"2026-02-01", from: ~o"2026-01-31")
      {:ok, "tomorrow"}

      iex> Tempo.to_relative_string(~o"2026-02-01", from: ~o"2026-01-31", unit: :month)
      {:ok, "next month"}

      iex> Tempo.to_relative_string(~o"2026", from: ~o"2026-06-15")
      {:ok, "this year"}

      iex> Tempo.to_relative_string(~o"2026-06-16", from: ~o"2026-06-15T23:30[Europe/Paris]")
      {:ok, "tomorrow"}

      iex> Tempo.to_relative_string(~o"2026-01-01T00:01", from: ~o"2025-12-31T23:59")
      {:ok, "in 2 minutes"}

      iex> {:error, %Tempo.ConversionError{reason: :needs_a_year}} = Tempo.to_relative_string(~o"T10:30", from: ~o"2026-06-15")

  """
  @spec to_relative_string(t(), keyword()) :: {:ok, String.t()} | {:error, error()}
  def to_relative_string(expression, options \\ []) do
    with :ok <- Options.check(options, @relative_options, "Tempo.to_relative_string/2"),
         :ok <- relative_unit(options[:unit]),
         {:ok, options} <- from_in_calendar(expression, options),
         do: Format.to_relative_string(expression, options)
  end

  defp relative_unit(unit) when unit in @relative_units do
    :ok
  end

  defp relative_unit(unit) do
    counted =
      @relative_units
      |> Enum.reject(&is_nil/1)
      |> Enum.map_join(", ", &inspect/1)

    message = "Tempo.to_relative_string/2 does not count in #{inspect(unit)}: it counts in "
    {:error, ArgumentError.exception(message <> counted)}
  end

  # The reference is brought to the calendar of what is counted from it.
  defp from_in_calendar(%__MODULE__{calendar: calendar}, options) do
    case Keyword.fetch(options, :from) do
      {:ok, %__MODULE__{} = from} ->
        with {:ok, from} <- to_calendar(from, calendar),
             do: {:ok, Keyword.put(options, :from, from)}

      {:ok, other} ->
        {:error, ConversionError.exception(value: other, reason: :not_an_expression)}

      :error ->
        {:ok, options}
    end
  end

  defp from_in_calendar(_other, options) do
    {:ok, options}
  end

  @doc """
  A description of an expression in prose: what it is, the time it covers,
  the frame it is in, and what walking it gives.

  ### Arguments

  * `expression` is a `t:t/0` or a `t:Tempo.Duration.t/0`.

  ### Returns

  * A string of several lines; `Tempo.Explain.lines/1` gives them one by one.

  ### Examples

      iex> Tempo.explain(~o"2026-06-15")
      ...> |> String.split("\\n")
      ...> |> hd()
      "A value written to the day: Jun 15, 2026."

      iex> Tempo.explain(~o"1984/1986")
      ...> |> String.split("\\n")
      ...> |> Enum.take(2)
      ["An interval: 1984 – 1986.", "It covers 1984Y through 1986Y."]

  """
  @spec explain(term()) :: String.t()
  def explain(expression) do
    expression
    |> Explain.lines()
    |> Enum.join("\n")
  end

  # ── Mapping ───────────────────────────────────────────────────────────

  @doc """
  A function applied to each member of an enumerable of expressions, the
  results gathered into a set: `Enum.map/2` that answers a `t:t/0`.

  The function may answer a `t:t/0` or `{:ok, t}`, as the functions of
  this module do, so they map directly.

  ### Arguments

  * `enumerable` is an enumerable of `t:t/0`: a list, a set, a value walked.

  * `fun` is a function of one member.

  ### Returns

  * `{:ok, set}`, a `t:t/0` of the `:all` form holding the results in order.

  * `{:error, exception}`, the first error the function answers.

  * `{:error, %ArgumentError{}}` when `enumerable` is not enumerable or
    `fun` is not a function of one argument.

  ### Examples

      iex> independence_days = [~o"2025-07-04", ~o"2026-07-04", ~o"2027-07-04"]
      iex> {:ok, observed} = Tempo.try_map(independence_days, &Tempo.nearest_workday(&1, :US))
      iex> Tempo.IntervalSet.map(observed, &Tempo.day/1)
      [4, 3, 5]

      iex> {:error, %Tempo.ConversionError{}} = Tempo.try_map([~o"2026"], &Tempo.nearest_workday(&1, :US))

  """
  @spec try_map(Enumerable.t(), (t() -> t() | {:ok, t()} | {:error, error()})) ::
          {:ok, t()} | {:error, error()}
  def try_map(enumerable, fun) when is_function(fun, 1) do
    if Enumerable.impl_for(enumerable) do
      mapping(enumerable, fun)
    else
      {:error, not_enumerable(enumerable)}
    end
  end

  def try_map(_enumerable, fun) do
    {:error, not_a_function(fun)}
  end

  defp mapping(enumerable, fun) do
    enumerable
    |> Enum.reduce_while({:ok, []}, fn member, {:ok, acc} ->
      case fun.(member) do
        {:ok, %__MODULE__{} = result} ->
          {:cont, {:ok, [result | acc]}}

        %__MODULE__{} = result ->
          {:cont, {:ok, [result | acc]}}

        {:error, _} = error ->
          {:halt, error}

        other ->
          {:halt, {:error, ConversionError.exception(value: other, reason: :not_an_expression)}}
      end
    end)
    |> mapped()
  end

  defp not_enumerable(enumerable) do
    ArgumentError.exception("an enumerable of expressions, not #{inspect(enumerable)}")
  end

  defp not_a_function(fun) do
    ArgumentError.exception("a function of one argument, not #{inspect(fun)}")
  end

  defp mapped({:ok, []}) do
    {:ok, %__MODULE__{form: {:all, []}}}
  end

  defp mapped({:ok, reversed}) do
    [first | _] = results = Enum.reverse(reversed)
    {:ok, %__MODULE__{form: {:all, results}, calendar: first.calendar, zone: first.zone}}
  end

  defp mapped(error) do
    error
  end

  @doc """
  `try_map/2`, returning the set or raising.

  ### Arguments

  * The arguments are those of `try_map/2`.

  ### Returns

  * What `try_map/2` returns as `{:ok, answer}`, the answer alone. The
    error it returns as `{:error, exception}` is raised.

  ### Examples

      iex> [~o"2025-07-04", ~o"2026-07-04"]
      ...> |> Tempo.map(&Tempo.nearest_workday(&1, :US))
      ...> |> Tempo.IntervalSet.count()
      2

  """
  @spec map(Enumerable.t(), (t() -> t() | {:ok, t()} | {:error, error()})) :: t()
  def map(enumerable, fun) do
    case try_map(enumerable, fun) do
      {:ok, set} -> set
      {:error, exception} -> raise exception
    end
  end

  # ── Raising forms ─────────────────────────────────────────────────────

  for row <- [
        {:at, [quote(do: t()), quote(do: t())], quote(do: t()),
         ~s|Tempo.at!(~o"2026-01-04", ~o"T10:30")|, ~s|~o"2026-01-04T10:30"|},
        {:on, [quote(do: t()), quote(do: t())], quote(do: t()),
         ~s|Tempo.on!(~o"T10:30", ~o"2026-01-04")|, ~s|~o"2026-01-04T10:30"|},
        {:shift, [quote(do: t()), quote(do: Duration.t() | keyword() | String.t())],
         quote(do: t()), ~s|Tempo.shift!(~o"2026-06-15", day: 1)|, ~s|~o"2026-06-16"|},
        {:trunc, [quote(do: t()), quote(do: unit())], quote(do: t()),
         ~s|Tempo.trunc!(~o"2026-06-15T10:30", :day)|, ~s|~o"2026-06-15"|},
        {:round, [quote(do: t()), quote(do: unit())], quote(do: t()),
         ~s|Tempo.round!(~o"2026-06-15T13:30", :day)|, ~s|~o"2026-06-16"|},
        {:extend, [quote(do: t())], quote(do: t()), ~s|Tempo.extend!(~o"2020")|,
         ~s|~o"2020Y{1..12}M"|},
        {:at_resolution, [quote(do: t()), quote(do: unit())], quote(do: t()),
         ~s|Tempo.at_resolution!(~o"2020", :day)|, ~s|~o"2020-01-01"|},
        {:to_calendar, [quote(do: t()), quote(do: module())], quote(do: t()),
         ~s|Tempo.to_calendar!(~o"2026-06-15", Calendrical.Hebrew)|,
         ~s|~o"5786Y9M30D[u-ca=hebrew]"|},
        {:duration, [quote(do: t()), quote(do: t())], quote(do: Duration.t()),
         ~s|Tempo.duration!(~o"2026-09-28", ~o"2026-11-03")|, ~s|~o"P36D"|},
        {:to_relative_string, [quote(do: t()), quote(do: keyword())], quote(do: String.t()),
         ~s|Tempo.to_relative_string!(~o"2027", from: ~o"2026-07-01")|, ~s|"next year"|},
        {:union, [quote(do: t()), quote(do: t() | [t()]), quote(do: keyword())], quote(do: t()),
         ~s|Tempo.union!(~o"2026-01", ~o"2026-03") \|> Tempo.IntervalSet.count()|, "2", []},
        {:intersection, [quote(do: t()), quote(do: t() | [t()]), quote(do: keyword())],
         quote(do: t()),
         ~s|Tempo.intersection!(~o"2026-01/2026-03", ~o"2026-03/2026-05") \|> Tempo.IntervalSet.count()|,
         "1", []},
        {:difference, [quote(do: t()), quote(do: t() | [t()]), quote(do: keyword())],
         quote(do: t()),
         ~s|Tempo.difference!(~o"2026", ~o"2026-06") \|> Tempo.IntervalSet.count()|, "2", []},
        {:symmetric_difference, [quote(do: t()), quote(do: t()), quote(do: keyword())],
         quote(do: t()),
         ~s|Tempo.symmetric_difference!(~o"2026-06-15/2026-06-17", ~o"2026-06-16/2026-06-18")|,
         ~s|~o"{2026-06-15/2026-06-15,2026-06-18/2026-06-18}"|, []},
        {:complement, [quote(do: t()), quote(do: keyword())], quote(do: t()),
         ~s|Tempo.complement!(~o"2026-06", within: ~o"2026")|,
         ~s|~o"{2026-01/2026-05,2026-07/2026-12}"|},
        {:members_overlapping, [quote(do: t()), quote(do: t()), quote(do: keyword())],
         quote(do: t()),
         ~s|Tempo.members_overlapping!(~o"{2026-06-15,2026-06-17}", ~o"2026-06-17T10")|,
         ~s|~o"{2026-06-17}"|, []},
        {:members_outside, [quote(do: t()), quote(do: t()), quote(do: keyword())], quote(do: t()),
         ~s|Tempo.members_outside!(~o"{2026-06-15,2026-06-17}", ~o"2026-06-17T10")|,
         ~s|~o"{2026-06-15}"|, []},
        {:members_within, [quote(do: t()), quote(do: t()), quote(do: keyword())], quote(do: t()),
         ~s|Tempo.members_within!(~o"{2026-06-15,2026-06-17}", ~o"2026-06-15/2026-06-16")|,
         ~s|~o"{2026-06-15}"|, []},
        {:members_in_exactly_one, [quote(do: t()), quote(do: t()), quote(do: keyword())],
         quote(do: t()),
         ~s|Tempo.members_in_exactly_one!(~o"{2026-06-15,2026-06-17}", ~o"{2026-06-17,2026-06-19}")|,
         ~s|~o"2026Y6M{15,19}D"|, []},
        {:members, [quote(do: t() | Duration.t()), quote(do: keyword())], quote(do: [t()]),
         ~s|Tempo.members!(~o"{2026-06-15,2026-06-17}")|, ~s|[~o"2026-06-15", ~o"2026-06-17"]|,
         []},
        {:walk, [quote(do: t()), quote(do: unit() | {:microsecond, 1..6}), quote(do: keyword())],
         quote(do: Enumerable.t()), ~s|Tempo.walk!(~o"2026-06-15", :hour) \|> Enum.count()|, "24",
         []},
        {:to_week_start, [quote(do: t()), quote(do: 1..7)], quote(do: t()),
         ~s|Tempo.to_week_start!(~o"2026-06-21", 7)|, ~s|~o"2026-06-21[u-fw=sun]"|},
        {:shift_zone, [quote(do: t()), quote(do: String.t())], quote(do: t()),
         ~s|Tempo.shift_zone!(~o"2026-06-15T10:00[Europe/Paris]", "Asia/Tokyo")|,
         ~s|~o"2026-06-15T17:00[Asia/Tokyo]"|},
        {:in_zone, [quote(do: t()), quote(do: String.t())], quote(do: t()),
         ~s|Tempo.in_zone!(~o"2026-06-15T10:00", "Europe/Paris")|,
         ~s|~o"2026-06-15T10:00[Europe/Paris]"|},
        {:to_date, [quote(do: t())], quote(do: Date.t()), ~s|Tempo.to_date!(~o"2026-06-15")|,
         "~D[2026-06-15]"},
        {:to_time, [quote(do: t())], quote(do: Time.t()), ~s|Tempo.to_time!(~o"T10:30")|,
         "~T[10:30:00]"},
        {:to_naive_datetime, [quote(do: t())], quote(do: NaiveDateTime.t()),
         ~s|Tempo.to_naive_datetime!(~o"2026-06-15T10:30")|, "~N[2026-06-15 10:30:00]"},
        {:to_datetime, [quote(do: t())], quote(do: DateTime.t()),
         ~s|Tempo.to_datetime!(~o"2026-06-15T10:30Z")|, "~U[2026-06-15 10:30:00Z]"},
        {:to_elixir, [quote(do: t() | Duration.t())], quote(do: struct()),
         ~s|Tempo.to_elixir!(~o"2026-06-15")|, "~D[2026-06-15]"},
        {:parse_duration, [quote(do: String.t())], quote(do: Duration.t()),
         ~s|Tempo.parse_duration!("P1DT2H")|, ~s|~o"P1DT2H"|},
        {:now, [quote(do: String.t())], quote(do: t()),
         ~s|Tempo.now!("Europe/London") \|> Tempo.resolution()|, ":second", "Etc/UTC"},
        {:today, [quote(do: String.t())], quote(do: t()),
         ~s|Tempo.today!("Australia/Sydney") \|> Tempo.resolution()|, ":day", "Etc/UTC"},
        {:weekends, [quote(do: term())], quote(do: t()), ~s|Tempo.weekends!(:US)|,
         ~s|~o"{6,7}K"|},
        {:count, [quote(do: t()), quote(do: unit() | {:microsecond, 1..6}), quote(do: keyword())],
         quote(do: non_neg_integer()), ~s|Tempo.count!(~o"2026-06", :day)|, "30", []},
        {:count_workdays, [quote(do: t()), quote(do: term()), quote(do: keyword())],
         quote(do: non_neg_integer()), ~s|Tempo.count_workdays!(~o"2026-02", :SA)|, "20",
         {:defaults, [nil, []]}},
        {:add_workdays,
         [quote(do: t()), quote(do: integer()), quote(do: term()), quote(do: keyword())],
         quote(do: t()), ~s|Tempo.add_workdays!(~o"2026-06-19", 1, :AU)|, ~s|~o"2026-06-22"|,
         {:defaults, [nil, []]}},
        {:next_workday, [quote(do: t()), quote(do: term()), quote(do: keyword())], quote(do: t()),
         ~s|Tempo.next_workday!(~o"2026-06-19", :AU)|, ~s|~o"2026-06-22"|,
         {:defaults, [nil, []]}},
        {:previous_workday, [quote(do: t()), quote(do: term()), quote(do: keyword())],
         quote(do: t()), ~s|Tempo.previous_workday!(~o"2026-06-22", :AU)|, ~s|~o"2026-06-19"|,
         {:defaults, [nil, []]}},
        {:nearest_workday, [quote(do: t()), quote(do: term()), quote(do: keyword())],
         quote(do: t()), ~s|Tempo.nearest_workday!(~o"2026-06-20", :AU)|, ~s|~o"2026-06-19"|,
         {:defaults, [nil, []]}},
        {:roll_to_workday, [quote(do: t()), quote(do: term()), quote(do: keyword())],
         quote(do: t()), ~s|Tempo.roll_to_workday!(~o"2026-06-20", :AU)|, ~s|~o"2026-06-22"|,
         {:defaults, [nil, []]}},
        {:day_start, [quote(do: t())], quote(do: t()), ~s|Tempo.day_start!(~o"2026-04-02")|,
         ~s|~o"2026-04-02"|},
        {:selection, [quote(do: keyword()), quote(do: keyword())], quote(do: t()),
         ~s|Tempo.selection!(month: 12, day: 25)|, ~s|~o"L12M25DN"|, []},
        {:every, [quote(do: Duration.t() | keyword()), quote(do: keyword())], quote(do: t()),
         ~s|Tempo.every!(~o"P1W", from: ~o"2026-06-01", count: 3)|, ~s|~o"R3/2026-06-01/P1W"|},
        {:one_of, [quote(do: [t()])], quote(do: t()), ~s|Tempo.one_of!([~o"1984", ~o"1986"])|,
         ~s|~o"[1984,1986]"|}
      ] do
    # A row with a sixth element gives the default of the last argument, as
    # the function it raises for has one, or `{:defaults, list}` those of
    # its last arguments.
    {name, argument_types, answer_type, example, answer, default} =
      case row do
        {name, argument_types, answer_type, example, answer} ->
          {name, argument_types, answer_type, example, answer, :none}

        {_name, _argument_types, _answer_type, _example, _answer, _default} ->
          row
      end

    bang = String.to_atom("#{name}!")
    arity = length(argument_types)
    arguments = Macro.generate_arguments(arity, __MODULE__)

    head =
      case default do
        :none ->
          arguments

        {:defaults, defaults} ->
          {required, optional} = Enum.split(arguments, arity - length(defaults))
          required ++ Enum.zip_with(optional, defaults, &quote(do: unquote(&1) \\ unquote(&2)))

        default ->
          List.update_at(arguments, -1, &quote(do: unquote(&1) \\ unquote(default)))
      end

    @doc """
    `#{name}/#{arity}`, returning its answer or raising the error.

    ### Arguments

    * The arguments are those of `#{name}/#{arity}`.

    ### Returns

    * What `#{name}/#{arity}` returns as `{:ok, answer}`, the answer alone.
      The error it returns as `{:error, exception}` is raised.

    ### Examples

        iex> #{example}
        #{answer}

    """
    @spec unquote(bang)(unquote_splicing(argument_types)) :: unquote(answer_type)
    def unquote(bang)(unquote_splicing(head)) do
      case unquote(name)(unquote_splicing(arguments)) do
        {:ok, answer} -> answer
        {:error, exception} -> raise exception
      end
    end
  end

  defp zone_of(nil) do
    {:ok, nil}
  end

  defp zone_of(%Zone{} = zone) do
    {:ok, zone}
  end

  defp zone_of(name) when is_binary(name) do
    Zone.named(name)
  end

  defp zone_of(other) do
    {:error, ZoneError.exception(zone: other, reason: :unknown)}
  end
end
