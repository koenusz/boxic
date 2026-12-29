defmodule Boxic.FEEL.InvocationDomainsTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  test "Table 64 singleton conversions respect formal parameter positions" do
    for {expression, expected} <- [
          {"count(1)", "1"},
          {"reverse(1)", "[1]"},
          {"index of(1,1)", "[1]"},
          {"list contains(2,2)", "true"},
          {"append(1,[2])", "[1,[2]]"},
          {"insert before([2],[1],[3])", "[[3],2]"},
          {"sublist([2],[1],[1])", "[2]"},
          {"concatenate(1,[2],3)", "[1,2,3]"},
          {"union(1,[1],2)", "[1,2]"},
          {"sort(2,function(x,y) x < y)", "[2]"},
          {~s|string join("abc")|, ~s|"abc"|},
          {~s|string join(["a"], [","])|, ~s|"a"|},
          {~s|range(["[2..3]"])|, "[2..3]"},
          {~s|contains(["foobar"], "of")|, "false"}
        ] do
      result = FEEL.evaluate(expected)
      assert FEEL.evaluate(expression) == result, expression
    end
  end

  test "conversions cannot invent a comparator or recursively unwrap nested lists" do
    for expr <- ["sort(1, false)", "sort([], function(x) true)", ~s|range([["[1..3]"]])|] do
      assert {:ok, nil} = FEEL.evaluate(expr, %{}, on_diagnostic: &send(self(), &1))
      assert_received %{severity: :error}
    end
  end

  test "Table 73 truncates numeric components but preserves fractional ISO seconds" do
    assert {:ok, Decimal.new(1)} == FEEL.evaluate("time(9.9,1.9,1.9).second")
    assert {:ok, Decimal.new(1)} == FEEL.evaluate(~s|time(9.9,1.9,1.9,@"PT1H").second|)
    assert {:ok, Decimal.new("1.9")} == FEEL.evaluate(~s|time("09:01:01.9").second|)

    assert {:ok, [Decimal.new(2024), Decimal.new(2025)]} ==
             FEEL.evaluate(~s|[@"2024-01-01",@"2025-01-01"].year|)
  end

  test "§10.3.2.7 requires ordered, comparable endpoint types" do
    for expr <- ["[3..1]", "[false..true]", "[1..null]", ~s|["a"..1]|, ~s|[@"P1Y"..@"P1D"]|] do
      assert {:ok, nil} = FEEL.evaluate(expr, %{}, on_diagnostic: &send(self(), &1))
      assert_received %{severity: :error, operation: :range}
    end

    assert {:ok, %FEEL.Range{}} = FEEL.evaluate("[1..1]")
    assert {:ok, [Decimal.new(2), Decimal.new(1)]} == FEEL.evaluate("for i in 2..1 return i")
  end
end
