defmodule Tempo.InteropTest do
  use ExUnit.Case, async: true

  import Tempo.Sigils

  alias Tempo.IntervalSet

  describe "to_datetime/1" do
    test "a zoned value keeps its zone and its reading" do
      assert {:ok, datetime} = Tempo.to_datetime(~o"2030-03-01T08:00:00[Europe/Paris]")
      assert datetime.time_zone == "Europe/Paris"
      assert DateTime.to_naive(datetime) == ~N[2030-03-01 08:00:00]
    end

    test "a shift the zone does not have, read with offset: :use, gives the moment on the zone's clock" do
      value = Tempo.from_iso8601!("2030-03-01T08:00:00+03:00[Europe/Paris]", offset: :use)

      assert {:ok, datetime} = Tempo.to_datetime(value)
      assert DateTime.compare(datetime, ~U[2030-03-01 05:00:00Z]) == :eq
      assert DateTime.to_naive(datetime) == ~N[2030-03-01 06:00:00]

      {:ok, utc} = Tempo.shift_zone(value, "Etc/UTC")
      assert Tempo.to_naive_datetime(utc) == {:ok, ~N[2030-03-01 05:00:00]}
    end

    test "a shift chooses between the two readings of an hour shown twice" do
      assert {:ok, first} = Tempo.to_datetime(~o"2026-10-25T02:30:00+02:00[Europe/Paris]")
      assert {:ok, second} = Tempo.to_datetime(~o"2026-10-25T02:30:00+01:00[Europe/Paris]")
      assert DateTime.diff(second, first) == 3600
    end

    test "a shifted value with no zone is its moment in UTC" do
      assert Tempo.to_datetime(~o"2030-03-01T08:00:00+05:30") == {:ok, ~U[2030-03-01 02:30:00Z]}
    end

    test "a floating value has no moment" do
      assert {:error, %Tempo.ConversionError{reason: :floating}} =
               Tempo.to_datetime(~o"2030-03-01T08:00:00")
    end
  end

  describe "in_zone/2 and shift_zone/2" do
    test "each refuses the other's operand and says which to use" do
      assert {:error, %Tempo.FrameError{reason: :zoned} = zoned} =
               Tempo.in_zone(~o"2030-03-01T08:00[Europe/Paris]", "Europe/London")

      assert Exception.message(zoned) =~ "Tempo.shift_zone/2"

      assert {:error, %Tempo.FrameError{reason: :floating} = floating} =
               Tempo.shift_zone(~o"2030-03-01T08:00", "Europe/London")

      assert Exception.message(floating) =~ "Tempo.in_zone/2"
    end
  end

  describe "one set, one calendar, one zone" do
    test "members in several zones are moved to the first named, keeping their metadata" do
      london = ~o"2026-06-01T09/2026-06-01T10[Europe/London]"

      new_york =
        Tempo.put_metadata(~o"2026-06-01T09/2026-06-01T10[America/New_York]", %{who: :ny})

      utc = ~o"2026-06-01T12Z/2026-06-01T13Z"

      assert {:ok, set} = IntervalSet.new([london, new_york, utc])

      assert Tempo.to_iso8601!(set) ==
               "{2026Y6M1DT9H/T10H,2026Y6M1DT14H/T15H,2026Y6M1DT13H/T14H}[Europe/London]"

      assert IntervalSet.map(set, &Tempo.metadata/1) == [%{}, %{who: :ny}, %{}]
    end

    test "a union is in its first operand's zone" do
      london = ~o"2026-06-01T09/2026-06-01T10[Europe/London]"
      new_york = ~o"2026-06-01T09/2026-06-01T10[America/New_York]"

      assert Tempo.union(new_york, london) ==
               {:ok,
                ~o"{2026-06-01T04/2026-06-01T05,2026-06-01T09/2026-06-01T10}[America/New_York]"}
    end

    test "members that carry shifts alone keep them" do
      assert {:ok, set} =
               IntervalSet.new([
                 ~o"2026-06-01T12Z/2026-06-01T13Z",
                 ~o"2026-06-01T12+02:00/2026-06-01T13+02:00"
               ])

      assert IntervalSet.count(set) == 2
      assert is_nil(set.zone)
    end

    test "a member with no zone beside a zoned one is refused" do
      assert {:error, %Tempo.FrameError{reason: :floating_and_zoned}} =
               IntervalSet.new([
                 ~o"2026-06-01T09/2026-06-01T10[Europe/London]",
                 ~o"2026-06-01T12/2026-06-01T13"
               ])
    end

    test "members of another calendar are brought to the first's" do
      assert IntervalSet.new([~o"2026-06-15", ~o"5786-09-30[u-ca=hebrew]"]) ==
               {:ok, ~o"{2026-06-15,2026-06-15}"}
    end
  end

  describe "from_elixir/2 and back" do
    test "a DateTime in a zone returns as itself" do
      datetime = DateTime.new!(~D[2022-06-15], ~T[10:30:00], "Europe/Paris")
      assert {:ok, value} = Tempo.from_elixir(datetime)
      assert Tempo.to_datetime(value) == {:ok, datetime}
    end

    test "a DateTime at either showing of a reading the clock shows twice returns as itself" do
      {:ambiguous, first, second} =
        DateTime.from_naive(~N[2026-10-25 02:30:00], "Europe/Amsterdam", Tz.TimeZoneDatabase)

      for datetime <- [first, second] do
        assert {:ok, value} = Tempo.from_elixir(datetime)
        assert Tempo.to_datetime(value) == {:ok, datetime}
      end
    end
  end

  describe "an interval of two dates" do
    test "is the range of them, and a range is the interval back" do
      range = Date.range(~D[2026-06-15], ~D[2026-06-20])
      assert Tempo.to_elixir(~o"2026-06-15/2026-06-20") == {:ok, range}
      assert Tempo.to_elixir(~o"2026-06-15/20") == {:ok, range}
      assert Tempo.to_elixir(Tempo.from_elixir!(range)) == {:ok, range}
    end

    test "is a range of its own calendar" do
      {:ok, range} = Tempo.to_elixir(~o"5786-07-15/5786-07-20[u-ca=hebrew]")
      assert range.first == Date.new!(5786, 7, 15, Calendrical.Hebrew)
      assert Enum.count(range) == 6
    end
  end

  describe "a day however it is written" do
    test "an ordinal date and a week date are the Date they name" do
      assert Tempo.to_elixir(~o"2026-181") == {:ok, ~D[2026-06-30]}
      assert Tempo.to_elixir(~o"2026-W23-4") == {:ok, ~D[2026-06-04]}
    end

    test "a time of one is on its date, where the date was once dropped" do
      assert Tempo.to_elixir(~o"2026-181T10:30") == {:ok, ~N[2026-06-30 10:30:00]}
      assert Tempo.to_elixir(~o"2026-W23-4T10:30") == {:ok, ~N[2026-06-04 10:30:00]}
      assert Tempo.to_elixir(~o"2026-181T10:30Z") == {:ok, ~U[2026-06-30 10:30:00Z]}

      assert {:ok, %DateTime{time_zone: "Europe/Paris"} = paris} =
               Tempo.to_elixir(~o"2026-181T10[Europe/Paris]")

      assert DateTime.to_naive(paris) == ~N[2026-06-30 10:00:00]
    end

    test "an interval of ordinal or week dates is the range of them" do
      assert Tempo.to_elixir(~o"2026-181/2026-185") ==
               {:ok, Date.range(~D[2026-06-30], ~D[2026-07-04])}

      assert Tempo.to_elixir(~o"2026-W23-4/2026-W24-1") ==
               {:ok, Date.range(~D[2026-06-04], ~D[2026-06-08])}
    end

    test "an interval of traditional months is the range of the dates they name" do
      # 5787 has a leap month after the fifth, so its seventh traditional
      # month is its eighth month.
      {:ok, first} = Date.new(5787, 8, 15, Calendrical.Hebrew)
      {:ok, last} = Date.new(5787, 8, 22, Calendrical.Hebrew)

      assert Tempo.to_elixir(Tempo.from_iso8601!("5787Y7m15D/7m22D[u-ca=hebrew]")) ==
               {:ok, Date.range(first, last)}

      {:ok, first} = Date.new(4722, 5, 1, Calendrical.Chinese)
      {:ok, last} = Date.new(4722, 5, 3, Calendrical.Chinese)

      assert Tempo.to_elixir(Tempo.from_iso8601!("4722Y5m1D/5m3D[u-ca=chinese]")) ==
               {:ok, Date.range(first, last)}
    end

    test "a week, a month and a set of days in a month are no one date" do
      for value <- [~o"2026-W23", ~o"2026-06", ~o"2026Y6M2K"] do
        assert {:error, %Tempo.ConversionError{reason: :not_an_elixir_value}} =
                 Tempo.to_elixir(value)
      end
    end
  end

  describe "a span of exactly one period" do
    test "converts as the value it is shown as, for each conversion" do
      values = [
        ~o"2027-11-25",
        ~o"2027-11-25T10",
        ~o"2027-11-25T10:30[Europe/Paris]",
        ~o"2027-11-25T10:30+02:00",
        ~o"2027-W47-4",
        ~o"5788-03-01[u-ca=hebrew]"
      ]

      for value <- values,
          convert <- [
            &Tempo.to_date/1,
            &Tempo.to_time/1,
            &Tempo.to_naive_datetime/1,
            &Tempo.to_datetime/1
          ] do
        {:ok, span} = Tempo.to_interval(value)
        assert inspect(span) == inspect(value)
        assert convert.(span) == convert.(value)
      end
    end

    test "a member of a recurrence placed in a year is its date" do
      {:ok, in_2027} = Tempo.to_interval(~o"R/../P1Y/FL11M4K4IN", within: ~o"2027")
      {:ok, [thanksgiving]} = Tempo.members(in_2027)

      assert Tempo.to_date(thanksgiving) == {:ok, ~D[2027-11-25]}
    end

    test "a span of more than one period, with an open end or a duration for an end, is no one value" do
      for result <- [
            Tempo.to_date(~o"2027-11-25/2027-11-26"),
            Tempo.to_time(~o"2027-11-25T09/T17"),
            Tempo.to_naive_datetime(~o"2027-11-25T09/T17"),
            Tempo.to_datetime(~o"2027-11-25T09:00Z/T17:00Z"),
            Tempo.to_date(~o"2027-11-25/.."),
            Tempo.to_date(~o"2027-11-25/P1D"),
            Tempo.to_date(~o"{2027-11-25}")
          ] do
        assert {:error, %Tempo.ConversionError{reason: :not_an_elixir_value}} = result
      end
    end

    test "to_elixir/1 keeps a span of one day the range of it" do
      {:ok, span} = Tempo.to_interval(~o"2027-11-25")

      assert Tempo.to_elixir(span) == {:ok, Date.range(~D[2027-11-25], ~D[2027-11-25])}
    end
  end

  describe "what has no Elixir value" do
    test "is an error that says so, for each conversion" do
      for result <- [
            Tempo.to_date(~o"T10"),
            Tempo.to_date(~o"2026-06"),
            Tempo.to_time(~o"2026-06-15"),
            Tempo.to_naive_datetime(~o"2026-06"),
            Tempo.to_elixir(~o"2026-06"),
            Tempo.to_elixir(~o"2026-06/2026-07"),
            Tempo.to_elixir(~o"2026-06-15T09/2026-06-15T17"),
            Tempo.to_elixir(~o"2026-06-15/.."),
            Tempo.from_elixir(:nonsense)
          ] do
        assert {:error, %Tempo.ConversionError{reason: :not_an_elixir_value}} = result
      end
    end

    test "a floating value is no moment" do
      assert {:error, %Tempo.ConversionError{reason: :floating}} =
               Tempo.to_datetime(~o"2026-06-15T10:00:00")
    end
  end

  describe "a duration" do
    test "goes to Elixir's and comes back" do
      assert Tempo.to_elixir(~o"P1DT2H") == {:ok, Duration.new!(day: 1, hour: 2)}
      assert Tempo.from_elixir(Duration.new!(day: 1, hour: 2)) == {:ok, ~o"P1DT2H"}
    end
  end

  describe "a part of a second" do
    test "keeps its precision both ways" do
      assert Tempo.from_elixir(~T[10:30:00.5]) == {:ok, ~o"T10:30:00.5"}
      assert Tempo.to_elixir(~o"T10:30:00.5") == {:ok, ~T[10:30:00.5]}
      assert Tempo.to_time(~o"T10:30:00") == {:ok, ~T[10:30:00]}
    end
  end

  describe "an hour a clock shows twice" do
    test "is its first showing, as Elixir's own conversion gives" do
      assert {:ok, first} = Tempo.to_datetime(~o"2026-11-01T01:30:00[America/New_York]")
      assert first.zone_abbr == "EDT"
    end
  end

  describe "the raising forms" do
    test "return the value, or raise the error" do
      assert Tempo.from_elixir!(~D[2026-06-15]) == ~o"2026-06-15"
      assert_raise Tempo.ConversionError, fn -> Tempo.from_elixir!(:nonsense) end
    end
  end

  test "a date or a time counted in a quarter or a group is the one it names" do
    for value <- [~o"2026Y34M50D", ~o"2026Y2G3MU50D", ~o"2026Y34M2M20D"] do
      assert Tempo.to_date(value) == {:ok, ~D[2026-05-20]}
      assert Tempo.to_elixir(value) == {:ok, ~D[2026-05-20]}
      assert Tempo.to_naive_datetime(value) == {:ok, ~N[2026-05-20 00:00:00]}
    end

    assert Tempo.to_elixir(~o"2026Y34M1M1D/10D") ==
             {:ok, Date.range(~D[2026-04-01], ~D[2026-04-10])}

    assert Tempo.to_datetime(~o"2026Y34M50DT9HZ") == {:ok, ~U[2026-05-20 09:00:00Z]}
    assert Tempo.to_time(~o"T3GT8HU1H30M") == {:ok, ~T[17:30:00]}
    assert Tempo.to_naive_datetime(~o"2018Y9M2DT3GT8HU0H30M") == {:ok, ~N[2018-09-02 16:30:00]}
  end
end
