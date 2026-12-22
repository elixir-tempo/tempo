defmodule Tempo.FormatTest do
  use ExUnit.Case, async: true

  import Tempo.Sigils

  alias Tempo.Explain

  # Words, inspection and explanation (`plans/architecture-redesign.md`,
  # section 19). CLDR's thin and narrow spaces are made plain for reading.

  defp words(expression, options \\ []) do
    {:ok, text} = Tempo.to_string(expression, options)
    String.replace(text, [" ", " "], " ")
  end

  describe "to_string/2" do
    test "a year, a month and a day are themselves" do
      assert words(~o"2026") == "2026"
      assert words(~o"2026-06") == "Jun 2026"
      assert words(~o"2026-06", format: :long) == "June 2026"
      assert words(~o"2026-06", format: :long, locale: "fr") == "juin 2026"
      assert words(~o"2026-06-15") == "Jun 15, 2026"
      assert words(~o"-0044") == "45 BC"
      assert words(~o"-0044-03") == "Mar 45 BC"
      assert words(~o"5786Y6M[u-ca=hebrew]") == "Adar 5786"
      assert words(~o"2026-06[Europe/Paris]") == "Jun 2026"
      assert words(~o"2026Y{6,8}M") == "Jun 2026 and Aug 2026"
    end

    test "a value as itself is what its one-period interval says" do
      for value <- [
            ~o"2026",
            ~o"2026Y2q",
            ~o"2026-06",
            ~o"2026-06-15",
            ~o"5786Y6M[u-ca=hebrew]"
          ] do
        assert words(value) == words(Tempo.to_interval!(value))
      end
    end

    test "a coarser unit with no words of its own is the units it is made of" do
      assert words(~o"2026-W25") == "Jun 15 – 21, 2026"
      assert words(~o"2026Y25M") == "Mar 20 – Jun 20, 2026"
      assert words(~o"202X") == "2020 – 2029"
      assert words(~o"20C") == "2000 – 2099"
      assert words(~o"2026-1X") == "Oct – Dec 2026"
    end

    test "a quarter is its number, with its year or without one" do
      assert words(~o"2026Y2q") == "Q2 2026"
      assert words(~o"2026Y2q", format: :long) == "2nd quarter 2026"
      assert words(~o"2026Y2q", format: :long, locale: "de") == "2. Quartal 2026"
      assert words(~o"5784Y4q[u-ca=hebrew]") == "Q4 5784"

      for {quarter, text} <- [{~o"1q", "Q1"}, {~o"2q", "Q2"}, {~o"3q", "Q3"}, {~o"4q", "Q4"}] do
        assert words(quarter) == text
      end

      assert words(~o"1q", format: :long) == "1st quarter"
      assert words(~o"3q", locale: "fr") == "T3"
      assert words(~o"1q?") == "Q1"
    end

    test "quarters are a range or a list" do
      assert words(~o"2026Y1q/2026Y3q") == "Q1 2026 – Q3 2026"
      assert words(~o"2026Y1q/2026Y5M") == "Jan – May 2026"
      assert words(~o"{2026Y1q,2026Y3q}") == "Q1 2026 and Q3 2026"
      assert words(~o"1q/3q") == "Q1 – Q3"
      assert words(Tempo.new!(quarter: [1, 3])) == "Q1 and Q3"
      assert words(Tempo.new!(quarter: [1, 2, 3])) == "Q1 – Q3"
      assert words(Tempo.new!(year: 2026, quarter: [1, 3])) == "Q1 2026 and Q3 2026"
    end

    test "a quarter before the year 1 is its months, CLDR having no format for it" do
      assert words(~o"-0005Y1q") == "Jan – Mar 6 BC"
      assert words(~o"-0005Y1q/-0005Y3q") == "Jan – Sep 6 BC"
    end

    test "a format asking for a finer field shows the finer units covered" do
      assert words(~o"2026-06", format: :yMMMd) == "Jun 1 – 30, 2026"
      assert words(~o"2026", format: :yMMM) == "Jan – Dec 2026"
      assert words(~o"2026", format: :yMMMd) == "Jan 1 – Dec 31, 2026"
      assert words(~o"2026Y2q", format: :yMMM) == "Apr – Jun 2026"
      assert words(~o"2026Y2q", format: :yMMMd) == "Apr 1 – Jun 30, 2026"
      assert words(~o"2026Y1q/2026Y3q", format: :yMMM) == "Jan – Sep 2026"
      assert words(~o"2026-06/2026-08", format: :yMMMd) == "Jun 1 – Aug 31, 2026"
      assert words(~o"2026/2028", format: :yMMM) == "Jan 2026 – Dec 2028"
      assert words(~o"2026-1X", format: :yMMMd) == "Oct 1 – Dec 31, 2026"

      assert {:error, %Localize.DateTimeInvalidInputError{missing: [:hour, :minute]}} =
               Tempo.to_string(~o"2026-06", format: :Hm)
    end

    test "a value written to a clock unit is its reading" do
      assert words(~o"2026-06-15T10:30") == "Jun 15, 2026, 10:30 AM"
      assert words(~o"2026-06-15T10:30:45.5") == "Jun 15, 2026, 10:30:45 AM"
      assert words(~o"T10:30") == "10:30 AM"
    end

    test "an interval runs through a date end and to a clock end" do
      assert words(~o"2026/2026-03") == "Jan – Mar 2026"
      assert words(~o"2026/2028") == "2026 – 2028"
      assert words(~o"2026-06-15T09/2026-06-15T17") == "Jun 15, 2026, 9 AM – 5 PM"

      assert words(~o"2026-06-15T10:00+02:00/2026-06-15T12:00+01:00") ==
               "Jun 15, 2026, 10:00 AM – 12:00 PM"

      assert words(~o"6M/9M") == "Jun – Sep"
    end

    test "several spans are a list, alternatives a choice, and a mask the stretch it covers" do
      assert words(~o"R3/2026-06-15/P1D") == "Jun 15, 2026, Jun 16, 2026, and Jun 17, 2026"
      assert words(~o"[2026-06-15,2026-07-04]") == "Jun 15, 2026 or Jul 4, 2026"
      assert words(~o"{2026,2028}Y6M15D") == "Jun 15, 2026 and Jun 15, 2028"
      assert words(~o"2026-06-1X") == "Jun 10 – 19, 2026"
      assert words(~o"2026YXM15D") =~ "Jan 15, 2026, Feb 15, 2026"
      assert words(~o"L12M25DN", within: ~o"2026/2027") == "Dec 25, 2026 and Dec 25, 2027"
    end

    test "a year before 1 has its era, another calendar its own names, a duration its units" do
      assert words(~o"-0044-03-15") == "Mar 15, 45 BC"
      assert words(~o"-0044/0014") == "45 BC – 14 AD"
      assert words(~o"5786Y6M15D[u-ca=hebrew]") == "15 Adar 5786"
      assert words(~o"P3DT2H", format: :short) == "3 days, 2 hr"
    end

    test "a day of the week is its name, a run of them a range and a selector their list" do
      assert words(~o"1K") == "Mon"
      assert words(~o"1K", format: :long) == "Monday"
      assert words(~o"1K/5K") == "Mon – Fri"
      assert words(~o"7K/1K") == "Sun – Mon"
      assert words(~o"{1..5}K") == "Mon – Fri"
      assert words(~o"{1..5}K", format: :long, locale: "fr") == "lundi – vendredi"
      assert words(~o"{1..4,7}K") == "Mon – Thu and Sun"
      assert words(~o"{1..4,7}K", locale: "de") == "Mo – Do und So"
      assert words(~o"{1,2}K") == "Mon and Tue"
      assert words(Tempo.weekends!(:US), format: :long) == "Saturday and Sunday"
      assert words(~o"{1K,3K}") == "Mon and Wed"
      assert words(~o"[1K,3K]") == "Mon or Wed"
      assert words(~o"1KT9H") == "Mon, 9 AM"
    end

    test "a value with no year and a list is the locale's list of its entries" do
      assert words(~o"{6,8}M") == "Jun and Aug"
      assert words(~o"{6..8}M") == "Jun – Aug"
      assert words(~o"6M{1,15}D") == "Jun 1 and Jun 15"
      assert words(~o"{T9H,T17H}") == "9 AM and 5 PM"
    end

    test "a run of a coarser unit than the value is written to is no span" do
      # 9 AM on each of Monday to Friday is five hours, not Monday 9 AM to Friday 9 AM.
      assert words(~o"{1..3}KT9H") == "Mon, 9 AM, Tue, 9 AM, and Wed, 9 AM"
    end

    test "what has no words is an error" do
      assert {:error, %Tempo.ConversionError{reason: :open}} = Tempo.to_string(~o"2026-06-15/..")
      assert {:error, %Tempo.ConversionError{reason: :needs_a_year}} = Tempo.to_string(~o"X*M")
    end

    test "a unit with no words without a year needs one, and is never left out" do
      for value <- [
            ~o"1W",
            ~o"{1,2}W",
            ~o"{1..3}W",
            ~o"1W/3W",
            ~o"1W3K",
            ~o"1WT9H",
            ~o"6M2W",
            ~o"6M2W3K",
            ~o"6M{1,2}W",
            ~o"6M2W/6M3W",
            ~o"{1K,1W}",
            ~o"100O",
            ~o"{100,200}O",
            ~o"100O/110O",
            ~o"100OT9H",
            ~o"33MT9H",
            ~o"33M15D",
            ~o"25M",
            ~o"1K/2M",
            ~o"1q/2M"
          ] do
        assert {:error, %Tempo.ConversionError{reason: :needs_a_year}} = Tempo.to_string(value)
      end
    end
  end

  describe "to_relative_string/2" do
    test "counts in the first unit the two differ in, or the unit asked" do
      now = ~o"2026-06-15T12:00:00Z"
      assert Tempo.to_relative_string(~o"2026-06-14T12:00:00Z", from: now) == {:ok, "yesterday"}
      assert Tempo.to_relative_string(~o"2026-06-15T15:00:00Z", from: now) == {:ok, "in 3 hours"}
      assert Tempo.to_relative_string(~o"2027", from: ~o"2026-07-01") == {:ok, "next year"}

      assert Tempo.to_relative_string(~o"2026-06-29", from: ~o"2026-06-15", unit: :week) ==
               {:ok, "in 2 weeks"}
    end
  end

  describe "inspect and interpolation" do
    test "an expression is shown as the sigil that reads it" do
      assert inspect(~o"2026-06-15") == ~s(~o"2026Y6M15D")
      assert inspect(~o"5786Y6M[u-ca=hebrew]") == ~s(~o"5786Y6M[u-ca=hebrew]")
      assert inspect(~o"P1D") == ~s(~o"P1D")
      assert "From #{~o"2026-06-15/.."}" == "From 2026Y6M15D/.."
    end
  end

  describe "explain/1" do
    test "says what an expression is, what it covers, its frame and its walk" do
      assert Explain.lines(~o"2026-06-15T10[Europe/Paris]") == [
               "A value written to the hour: Jun 15, 2026, 10 AM.",
               "It covers 2026Y6M15DT10H[Europe/Paris] to 2026Y6M15DT11H[Europe/Paris].",
               "It is in the zone Europe/Paris.",
               "Walking it gives its minutes."
             ]

      assert hd(Explain.lines(~o"R/2026-01-01/P1Y/FL12M25DN")) ==
               "A recurrence with no end. In each repeat of 1 year it selects month 12, day 25."

      assert hd(Explain.lines(~o"R/2026-01-01/P1M/FL{1..5}K-1IN")) ==
               "A recurrence with no end. In each repeat of 1 month it selects Monday to Friday, the last of them."

      assert hd(Explain.lines(~o"R3/2026-06-01/P1W")) == "A recurrence of 3 occurrences."

      assert "Its month is approximate." in Explain.lines(~o"2026Y6~M15D")

      assert Tempo.explain(~o"P1D") ==
               "A duration, a length of time with no place on the time line: 1 day."

      assert Tempo.explain(:nope) == ":nope is not a value Tempo knows."
    end
  end
end
