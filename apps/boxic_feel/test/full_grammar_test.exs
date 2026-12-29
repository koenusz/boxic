defmodule Boxic.FEEL.FullGrammarTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  # §10.3.1.2. Each group combines productions in a public operation and
  # checks the value. Syntax errors are separate from semantic diagnostics.
  test "rules 1–6, 16–24 and 31–37 compose arithmetic, grouping and literal lists" do
    for expr <- [
          "[(3+1)*2/4, -2**2, 1.25e+2, .5] = [2,4,125,0.5]",
          "3-1-1 = 1",
          "2**3**2 = 64",
          ~S|[true,false,null,"X"][4] = "X"|
        ] do
      assert {:ok, true} == FEEL.evaluate(expr), expr
    end
  end

  test "rules 2h, 7–18 and 66–67 allow comparisons as stored values and interval arguments" do
    for expr <- [
          ~s|(>= 2) = range("[2..)")|,
          ~s|(< 3) = range("(..3)")|,
          "includes(>= 1, 2)",
          "before(< 2, >= 2)",
          "(> 1) instance of range<number>",
          "(<= 2).end included",
          "(> 1).end = null",
          "2 in [<1,>=2]",
          "{r:>= 1+1, hit:3 in r}.hit",
          "{r:!= 1, hit:3 in r}.hit",
          "2 in (=1,!=3)",
          "0 in ]-1..1["
        ] do
      assert {:ok, true} == FEEL.evaluate(expr), expr
    end

    assert {:ok, %FEEL.Range{start: :unbounded, end_inclusive: true}} = FEEL.evaluate("<= 10")

    for test <- ["-", "1, 2", "not(<1, >2)", "[-1..1+1]"] do
      assert {:ok, true} == FEEL.evaluate_unary_test(test, Decimal.new(2)), test
    end
  end

  test "rules 25–30, 38–43 and 53–59 cover lexical bindings, calls, contexts and names" do
    for expr <- [
          ~s|{ "α·2":3, rate: function(a:number,b:number) a/b }.rate(b:2,a:4) = 2|,
          "(function() 42)() = 42",
          "(function(x) x+1)(1) = 2",
          "{gross pay: 3, net pay: gross pay - 1}.net pay = 2",
          "items[1].amount = 2",
          "[] = []",
          "{} = {}"
        ] do
      assert {:ok, true} == FEEL.evaluate(expr, %{"items" => [%{"amount" => Decimal.new(2)}]}),
             expr
    end
  end

  test "rules 44–52, 60–65 and 68 combine filters, scopes, type constructors and escapes" do
    for expr <- [
          "(for i in 2..1, j in [1,2] return i+j) = [3,4,2,3]",
          "if 2 between 1 and 2 then true else false",
          "some i in [1,2], j in [2,3] satisfies i = j",
          "every x in [1,2] satisfies x >= 1 and x < 3 or x = 5",
          "[{n:1},{n:2}][n > 1].n = [2]",
          "[{n:2}] instance of list<context<n:number>>",
          "(function(x:number) x) instance of function<number> -> number",
          ~S|@"2024-02-29" = date(2024,2,29)|,
          ~S|"\u03b1" = "α"|,
          "\t 1 \r\n = 1",
          "{x:{cost:3}}...cost = [3]"
        ] do
      assert {:ok, true} == FEEL.evaluate(expr), expr
    end
  end

  test "incomplete alternatives are rejected" do
    for expr <- [
          "1 +",
          "[1..",
          ">",
          "f(a:)",
          "if true then 1",
          "for i in 1.. return i",
          "every i in [] satisfies",
          "{x:}",
          "function(x:)",
          "1 instance of list<",
          "x...",
          ~S|"unterminated|
        ] do
      assert match?({:error, _}, FEEL.parse(expr)), expr
    end
  end
end
