defmodule Boxic.FEEL.SimpleGrammarTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  test "§9.2 rules 1–4, 16–21 and 35 cover arithmetic and comparisons" do
    for expr <- [
          "1 + 2 = 3",
          "7 - 3 != 2",
          "2 * 3 > 4",
          "3 / 2 >= 1.5",
          "2 ** 3 <= 8",
          "-.5 < 0",
          "-4 ** 2 = 16",
          "2 ** 3 ** 2 = 64"
        ] do
      assert {:ok, true} == FEEL.evaluate(expr), expr
    end
  end

  test "rules 5–15 cover interval boundaries, lists, negation, wildcard and qualified endpoints" do
    context = %{"Limits" => %{"Lower bound" => Decimal.new(1), "Upper bound" => Decimal.new(3)}}

    for left <- ["(", "]", "["],
        right <- [")", "[", "]"],
        {n, expected} <- [{1, left == "["}, {2, true}, {3, right == "]"}] do
      test = left <> "Limits.Lower bound..Limits.Upper bound" <> right
      assert {:ok, expected} == FEEL.evaluate_unary_test(test, Decimal.new(n), context), test
    end

    for expr <- ["-", "2", "< 3", "<= 2", "> 1", ">= 2", "1, 2, 3", "not(< 2, > 2)"] do
      assert {:ok, true} == FEEL.evaluate_unary_test(expr, Decimal.new(2)), expr
    end

    for expr <- ["not()", "not(1,)", "1,,2", "[1..2", ">"] do
      assert {:error, _} = FEEL.evaluate_unary_test(expr, Decimal.new(2))
    end
  end

  test "rules 22–27 recognize names including separators and additional symbols" do
    for name <- [
          "?input",
          "_input2",
          "αβ",
          "café",
          "a\u0301",
          "a·b",
          "A B",
          "a.b",
          "a/b",
          "a-b",
          "a’b",
          "a+b",
          "a*b"
        ] do
      assert {:ok, true} == FEEL.evaluate(name, %{name => true}), name
    end
  end

  test "rules 28–34 and 36–38 cover literals, spacing and escapes" do
    assert {:ok, "a'\"\\\n\r\tα"} = FEEL.evaluate(~S|"a\'\"\\\n\r\t\u03b1"|)

    for expr <- [
          "true",
          "false = false",
          "\t.5\n= 0.5",
          "1234.56 = 1234.56",
          ~S|date("2026-01-01").day = 1|,
          ~S|time("12:00:00").hour = 12|,
          ~S|duration("P2D").days = 2|
        ] do
      assert {:ok, true} == FEEL.evaluate(expr), expr
    end

    for expr <- ["123.", "1 +", "\"unfinished", "\"raw\nnewline\""] do
      assert {:error, _} = FEEL.parse(expr)
    end
  end
end
