defmodule Boxic.FEEL.LevelThreeRegressionTest do
  use ExUnit.Case, async: true

  alias Boxic.FEEL
  alias Boxic.FEEL.{Evaluator, Semantics}

  defp legacy(expr) do
    {:ok, ast} = FEEL.parse(expr)
    Semantics.with_profile(:dmn_1_5, fn -> Evaluator.eval(ast, %{}) end)
  end

  defp check_true(expr) do
    assert {:ok, true} = FEEL.evaluate(expr, %{}, error_mode: :strict), expr
  end

  test "Table 55 has no boolean ordering in 1.6" do
    for expr <- ["false < true", "true > false", "true < true"] do
      assert {:ok, nil} =
               FEEL.evaluate(expr, %{}, on_diagnostic: &send(self(), {:comparison, &1}))

      assert_received {:comparison, %{severity: :error, code: :type_error}}
    end

    for expr <- ["min([false])", "max(true,false)", "before(false,true)"] do
      assert {:ok, nil} = FEEL.evaluate(expr)
    end

    check_true("false != true")
    assert {:ok, true} = legacy("false < true")
  end

  test "Table 55 pads shorter strings with NUL only for ordering" do
    for expr <- [
          ~S|not("a" < "a\u0000")|,
          ~S|not("a\u0000\u0000" > "a")|,
          ~S|"a" != "a\u0000"|,
          ~S|not("a" <= "a\u0000")|,
          ~S|"a" < "a\u0000b"|,
          ~S|"a\u0000" < "ab"|
        ],
        do: check_true(expr)

    assert {:ok, true} = legacy(~S|"a" < "a\u0000"|)
  end

  test "Table 55 tie handling also applies to unary tests and interval boundaries" do
    assert {:ok, false} = FEEL.evaluate_unary_test(~S|<= "a"|, "a\0")
    assert {:ok, false} = FEEL.evaluate_unary_test(~S|>= "a\u0000"|, "a")
    assert {:ok, false} = FEEL.evaluate_unary_test(~S|["a".."b"]|, "a\0")
    assert {:ok, false} = FEEL.evaluate_unary_test(~S|["a".."b"]|, "b\0")
    check_true(~S|not("a" in ["a\u0000".."b"])|)
    check_true(~S|not(includes(["a".."b"],"b\u0000"))|)
  end

  test "Table 64 omitted arguments bind to null including the last named parameter" do
    assert {:ok, nil} = FEEL.evaluate("is(null)", %{}, on_diagnostic: &send(self(), &1))
    assert_received %{severity: :error, code: :arity_error}
    assert {:ok, false} = legacy("is(null)")

    for expr <- [
          "list contains(list:[null])",
          "list contains(list:[null],element:null)",
          "insert before(list:[1],position:1) = [null,1]",
          "list replace(position:1,list:[1]) = [null]",
          "index of(list:[null,1,null]) = [1,3]",
          "is(value1:null)",
          "is(value2:null)",
          ~S|number(from:"1,000", grouping separator:",") = 1000|,
          ~S|context put(context:{},key:"x") = {x:null}|
        ],
        do: check_true(expr)
  end

  test "optional arguments and shorter overloads retain their defaults" do
    for expr <- [
          ~S|substring(string:"abc",start position:2) = "bc"|,
          ~S|replace(pattern:"a", input:"aa",replacement:"b") = "bb"|,
          ~S|matches(pattern:"a",input:"aa")|,
          "sublist(list:[1,2],start position:2) = [2]",
          "floor(n:1.75) = 1",
          "round up(n:1.75) = 2",
          "number(from:2) = 2",
          ~S|time(hour:1,minute:2,second:3) = @"01:02:03"|
        ],
        do: check_true(expr)
  end

  test "Tables 64 and 76 apply conversions before dispatching higher-order arguments" do
    for expr <- [
          ~S|list replace(["abc","xyz"], starts with, "a") = ["a","xyz"]|,
          ~S|list replace(["abc","xyz"], function(x,y) starts with(x,y), "a") = ["a","xyz"]|,
          ~S|list replace(match: [starts with], list:"abc", newItem:"a") = ["a"]|,
          "list replace(2,function(x,y) x < y,5) = [5]",
          "list replace([2,4,7], [function(x,y) x < y], 5) = [5,5,7]",
          "list replace([1,2], [2], [3]) = [1,[3]]",
          "sort([3,1],[function(x,y) x<y]) = [1,3]"
        ],
        do: check_true(expr)
  end

  test "Table 60 distinguishes underflow from exact zero at the decimal128 boundary" do
    for expr <- ["1e-6176 / 10", "1e-6176 * 0.1", "-0.1 * 1e-6176"] do
      assert {:ok, nil} =
               FEEL.evaluate(expr, %{}, on_diagnostic: &send(self(), {:underflow, &1}))

      assert_received {:underflow, %{severity: :error}}
    end

    for expr <- [
          "0 / 1e6144 = 0",
          "0 * 1e-6176 = 0",
          "1e-6175 / 10 = 1e-6176",
          "-1e-6175 * 0.1 = -1e-6176"
        ],
        do: check_true(expr)
  end

  test "Table 77 remainder, parity and rounding avoid oversized intermediate quotients" do
    for expr <- [
          "modulo(1e34,6) = 4",
          "modulo(-1e34,6) = 2",
          "modulo(1e34,-6) = -2",
          "modulo(-1e34,-6) = -4",
          "modulo(-10.1,4.5) = 3.4",
          "modulo(1e6144,1e-6176) = 0",
          "even(1e35)",
          "not(odd(-1e35))",
          "floor(9.98e40) = 9.98e40",
          "ceiling(-9.98e40) = -9.98e40"
        ],
        do: check_true(expr)
  end
end
