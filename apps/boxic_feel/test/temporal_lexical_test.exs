defmodule Boxic.FEEL.TemporalLexicalTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL.{Duration, Time}

  test "the two duration subtypes have separate lexical spaces even for zero components" do
    for literal <- ~w(P1Y1D P1M1DT2H P1DT P1YT P0Y0D P0MT0S PT P) do
      assert {:error, :invalid_duration} = Duration.parse_iso8601(literal)
    end

    assert {:ok, %{kind: :year_month, months: -14}} = Duration.parse_iso8601("-P1Y2M")

    for {literal, expected} <- [{"PT.5S", "0.5"}, {"P1DT1.S", "86401"}] do
      assert {:ok, %{kind: :day_time, seconds: seconds}} = Duration.parse_iso8601(literal)
      assert Decimal.equal?(seconds, Decimal.new(expected))
    end
  end

  test "time literals retain fractional seconds beyond nanoseconds" do
    assert {:ok, time} = Time.parse("12:59:01.123456789123Z")
    assert Decimal.equal?(time.second, Decimal.new("1.123456789123"))
  end
end
