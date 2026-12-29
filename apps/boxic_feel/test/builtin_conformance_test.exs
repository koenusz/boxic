defmodule Boxic.FEEL.BuiltinConformanceTest do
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

  test "Table 73 uses rule 35 after grouping and decimal separator normalization" do
    for expr <- [
          ~S|number("+1")|,
          ~S|number("1.")|,
          ~S|number("1.e-1")|,
          ~S|number("1 000,", " ", ",")|,
          ~S|number(".")|
        ] do
      assert {:ok, nil} = FEEL.evaluate(expr, %{}, on_diagnostic: &send(self(), &1)), expr
      assert_received %{severity: :error, operation: :builtin}
    end

    for expr <- [
          ~S|number("-.1e+1") = -1|,
          ~S|number(".5E-1") = 0.05|,
          ~S|number("1 000,5", " ", ",") = 1000.5|,
          ~S|number("1,000", ",", ".") = 1000|
        ],
        do: check_true(expr)

    assert {:ok, true} = legacy(~S|number("+1") = 1|)
  end

  test "Table 73 time offset must have the days and time subtype even at zero" do
    assert {:ok, nil} = FEEL.evaluate(~S|time(1,2,3,@"P0M")|)
    check_true(~S|time(1,2,3,@"PT0S") = @"01:02:03Z"|)
    check_true(~S|time(1,2,3,null) = @"01:02:03"|)
  end

  test "Table 76 rounds representable aggregates after cancellation and averaging" do
    for expr <- [
          "mean([9e6144,9e6144]) = 9e6144",
          "median([9e6144,9e6144]) = 9e6144",
          "stddev([1e-5000,2e-5000,3e-5000]) = 1e-5000",
          "stddev([1e5000,2e5000,3e5000]) = 1e5000",
          "mean([1e200,1,-1e200]) = 1/3",
          "sum([1e6144,1e-6176,-1e6144]) = 1e-6176",
          "sum([9e6144,9e6144,-9e6144]) = 9e6144",
          "product([1e5000,1e5000,1e-5000]) = 1e5000",
          "product([1e5000,1e5000,0]) = 0"
        ],
        do: check_true(expr)

    for expr <- ["sum([9e6144,9e6144])", "product([1e6144,10])", "product([1e-6176,0.1])"] do
      assert {:ok, nil} = FEEL.evaluate(expr), expr
    end
  end

  test "Table 77 negative rounding scales do not expand integral coefficients" do
    for name <- [
          "floor",
          "ceiling",
          "round up",
          "round down",
          "round half up",
          "round half down",
          "decimal"
        ] do
      check_true("#{name}(9.98e40,-1) = 9.98e40")
    end

    check_true("round up(9.98e40,-41) = 1e41")
    check_true("floor(-1e-6176,-6111) = -1e6111")
  end

  test "Tables 64, 76 and 79 convert singleton arguments before comparing values" do
    for expr <- [
          "min(2,[1]) = 1",
          "max([1],[2]) = 2",
          "before([1],[2])",
          "after(point1:[2],point2:[1])",
          "includes([1..3],[2])",
          "starts([1],[[1..3]])",
          "during([2],[1..3])",
          "coincides([1],1)",
          "meets([[1..2]],[[2..3]])"
        ],
        do: check_true(expr)

    for expr <- ["before([[1]],2)", "includes([1..3],[[2]])", "min([[1]],2)"] do
      assert {:ok, nil} = FEEL.evaluate(expr), expr
    end

    check_true("coincides instance of function<boolean,boolean> -> boolean")
    assert {:ok, true} = legacy("coincides({a:1},{a:1})")
    assert {:ok, false} = FEEL.evaluate("min instance of function<boolean,boolean> -> boolean")
    assert {:ok, true} = legacy("min instance of function<boolean,boolean> -> boolean")
  end

  test "Table 82 context put preserves positions and appends new keys" do
    assert {:ok, ["z", "a", "m"]} =
             FEEL.evaluate(~S|get entries(context put({z:1,a:2},"m",3)).key|)

    assert {:ok, ["z", "a", "m"]} =
             FEEL.evaluate(~S|get entries(context put({z:1,a:2,m:3},"z",4)).key|)

    assert {:ok, ["z", "a", "m"]} =
             FEEL.evaluate(
               ~S|get entries(context put({nested:{z:1,a:2}},["nested","m"],3).nested).key|
             )

    check_true(~S|context put({},[""],1) = context put({},"",1)|)
    check_true(~S|context put(context:{},key:["z"],value:3) = {z:3}|)
    assert {:ok, nil} = FEEL.evaluate(~S|context put(context:{},key:["z","a"],value:3)|)
  end

  test "Table 82 construction and merging expose order without exposing metadata" do
    assert {:ok, ["z", "a"]} =
             FEEL.evaluate(~S|get entries(context([{key:"z",value:1},{key:"a",value:2}])).key|)

    assert {:ok, "{z: 4, a: 2, m: 3, b: 5}"} =
             FEEL.evaluate(~S|string(context merge([{z:1,a:2},{m:3,z:4,b:5}]))|)

    assert {:ok, ["a", "z"]} = legacy(~S|get entries(context put({z:1},"a",2)).key|)
    check_true("is({z:1,a:2},{a:2,z:1})")
    check_true("is([{z:1,a:2}],[{a:2,z:1}])")

    assert {:ok, [%{"z" => Decimal.new(1), "a" => Decimal.new(2)}]} ==
             FEEL.evaluate(~S|[context merge([{z:1},{a:2}])]|)
  end
end
