defmodule Boxic.FEEL.IntervalDelimiterTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  test "rule 11 closes a signed endpoint before the next test or enclosing parenthesis" do
    for {n, expected} <- [{-5, false}, {-4, true}, {-1, false}, {0, false}, {3, true}] do
      value = Decimal.new(n)
      assert {:ok, ^expected} = FEEL.evaluate_unary_test("]-5..-1[, [1..3]", value)
      assert {:ok, not expected} == FEEL.evaluate_unary_test("not(]-5..-1[, [1..3])", value)
    end
  end

  test "the alternate delimiter works after compound and temporal endpoints" do
    for expr <- [
          "includes([-5..-3 + 2[, -2)",
          "(-5 in [-5..-1[)",
          "[-5..-1[.end = -1",
          ~S|includes([@"2025-01-01"..@"2025-02-01"[, @"2025-01-15")|
        ] do
      assert {:ok, true} == FEEL.evaluate(expr), expr
    end
  end

  test "an endpoint can itself include a filter and incomplete filters remain invalid" do
    assert {:ok, true} = FEEL.evaluate("2 in [1..values[1]]", %{"values" => [Decimal.new(2)]})

    for source <- ["a[", "a[1", "a[, 1", "[1..a[1]"] do
      assert {:error, %{code: :invalid_syntax}} = FEEL.parse(source)
    end
  end

  test "rule 16 permits a full expression at either endpoint and in comparison tests" do
    for source <- [
          "2 in [1..if true then 3 else 4]",
          "2 in [if false then 5 else 1..3]",
          "2 in (< if true then 3 else 4)",
          "2 in (< 1, > if true then 1 else 3)",
          "2 in [1..if true then 2 else 1 / 0]",
          "1 in [1..if some x in [1] satisfies x = 1 then 2 else 0]",
          "2 in < if true then 3 else 4",
          "2 in > 1 and 2 in < 3"
        ] do
      assert {:ok, true} == FEEL.evaluate(source), source
    end

    assert {:ok, true} = FEEL.evaluate_unary_test("< if true then 3 else 4", Decimal.new(2))
    assert {:error, _} = FEEL.parse("2 in (1,)")
    assert {:error, _} = FEEL.parse("(1,2)")
  end

  test "nested membership lists consume the first expression only once" do
    source = Enum.reduce(1..32, "true", fn _, inner -> "true in (" <> inner <> ",false)" end)
    assert {:ok, true} = FEEL.evaluate(source)
  end
end
