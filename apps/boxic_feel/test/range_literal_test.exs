defmodule Boxic.FEEL.RangeLiteralTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  test "Table 73 one-sided ranges, signed endpoints and alternate delimiters" do
    for expression <- [
          ~s|2 in range("[2..)")|,
          ~s|1 in range("(..2)")|,
          ~s|not(2 in range("(..2)"))|,
          ~s|range("]..-1]").start = null|,
          ~s|range("[-2..[").end = null|,
          ~s|range("[-2..-1]").start = -2|,
          ~s|range("[2..)") instance of range<number>|,
          ~s|range("[2..)") = range("[2..[")|,
          ~s|includes(range("[2..)"), 300)|,
          ~s|before(range("(..2)"),range("[2..)"))|,
          ~s|string(range("(..2)")) = "(..2)"|,
          ~s|(function() range("[-2..)")) instance of function<> -> range<number>|
        ] do
      assert {:ok, true} = FEEL.evaluate(expression), expression
    end
  end

  test "missing bounds must be open and both cannot be missing" do
    for text <- ["(..)", "[..2]", "[2..]", "[true..false]", "[1+2..4]", "(..null)", "[5..3]"] do
      assert {:ok, nil} = FEEL.evaluate("range(s)", %{"s" => text})
    end
  end
end
