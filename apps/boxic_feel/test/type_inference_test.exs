defmodule Boxic.FEEL.TypeInferenceTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  test "optional, variadic, generic and higher-order builtin signatures" do
    for signature <- [
          "date instance of function<number,number,number> -> date",
          "date and time instance of function<date,time,string> -> date and time",
          "time instance of function<number,number,number,days and time duration> -> time",
          "round half up instance of function<number> -> number",
          "substring instance of function<string,number> -> string",
          "matches instance of function<string,string,string> -> boolean",
          "string join instance of function<list<string>> -> string",
          "min instance of function<date,date> -> date",
          "max instance of function<list<string>> -> string",
          "mode instance of function<number,number,number> -> list<number>",
          "append instance of function<list<number>,number,number> -> list<number>",
          "sort instance of function<list<string>,function<string,string> -> boolean> -> list<string>",
          "flatten instance of function<list<list<number>>> -> list<number>",
          "before instance of function<number,range<number>> -> boolean",
          "during instance of function<range<date>,range<date>> -> boolean",
          "get entries instance of function<context<a:number>> -> list<context<key:string,value:Any>>"
        ] do
      assert {:ok, true} = FEEL.evaluate(signature), signature
    end

    for signature <- [
          "min instance of function<list<context<a:string>>> -> string",
          "substring instance of function<string> -> string",
          "append instance of function<list<number>,string> -> list<number>",
          "sort instance of function<list<number>,function<number,number> -> string> -> list<number>",
          "meets instance of function<number,number> -> boolean",
          "before instance of function<number,range<date>> -> boolean",
          "(function(x:number) string length(x)) instance of function<number> -> number"
        ] do
      assert {:ok, false} = FEEL.evaluate(signature), signature
    end
  end

  test "result types follow structural scopes, argument order, temporal arithmetic and iteration" do
    for {body, type} <- [
          {~s|substring(start position: 2, string: "abc")|, "string"},
          {~s|get value({n:1}, "n")|, "number"},
          {~s|context put({n:1},"s","text")|, "context<n:number,s:string>"},
          {"{n:2, result:n+1}.result", "number"},
          {"[{x:1},{x:2}].x", "list<number>"},
          {"[{x:1},{x:2}][x>1].x", "list<number>"},
          {"[1,2][1]", "number"},
          {"[1..3].start", "number"},
          {"[1,null]", "list<number>"},
          {"for i in [1,2] return i + 1", "list<number>"},
          {"every i in [1,2] satisfies i between 0 and 4", "boolean"},
          {"1 in [1,2]", "boolean"},
          {"function(x:string) upper case(x)", "function<string> -> string"},
          {"today() - today()", "days and time duration"},
          {~s|today() + duration("P1M")|, "date"},
          {"now().hour", "number"},
          {"now().time offset", "days and time duration"},
          {"captured.scores[1]", "number"}
        ] do
      expr = "(function() #{body}) instance of function<> -> #{type}"

      assert {:ok, true} = FEEL.evaluate(expr, %{"captured" => %{"scores" => [Decimal.new(1)]}}),
             expr
    end
  end

  test "B-FEEL string arithmetic uses the closure dialect" do
    expr =
      ~s|(function(items:list<number>) "Items: " + count(items)) instance of function<list<number>> -> string|

    assert {:ok, false} = FEEL.evaluate(expr)
    assert {:ok, true} = FEEL.evaluate(expr, %{}, dialect: :b_feel)
  end

  test "type inspection never calls a registered function" do
    registry = FEEL.ExternalFunctions.new([{"probe", fn -> send(self(), :executed) end, []}])
    expression = "(function() {probe result: probe(), n: 1}.n) instance of function<> -> number"
    assert {:ok, true} = FEEL.evaluate(expression, %{}, external_functions: registry)
    refute_received :executed
  end
end
