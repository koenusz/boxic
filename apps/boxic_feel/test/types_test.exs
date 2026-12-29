defmodule Boxic.FEEL.TypesTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  test "Table 62 distinguishes Null and unmappable types" do
    assert {:ok, true} = FEEL.evaluate("null instance of Null")
    assert {:ok, false} = FEEL.evaluate("null instance of Any")

    for expression <- [
          "123 instance of list",
          "[] instance of list<Unknown>",
          "1 instance of Missing"
        ] do
      assert {:ok, nil} = FEEL.evaluate(expression, %{}, on_diagnostic: &send(self(), &1))
      assert_received %{code: :type_error, operation: :instance_of}
    end
  end

  test "nested collection and context types check every element and field" do
    for {value, expected} <- [
          {~s|[{a: {b: 1, c: "x"}, d: true}]|, true},
          {~s|[{a: {b: 1, c: 2}, d: true}]|, false},
          {"[{d:true}]", false}
        ] do
      assert {:ok, ^expected} =
               FEEL.evaluate(
                 value <> " instance of list<context<a:context<b:number,c:string>,d:boolean>>"
               )
    end
  end

  test "function conformance checks arity, contravariant arguments and covariant results" do
    for {expr, expected} <- [
          {"(function(x:number) x) instance of function<string> -> number", false},
          {"(function(x:number,y:number) x) instance of function<number> -> number", false},
          {"(function(x:context<a:string>) {b:x.a,c:1}) instance of function<context<a:string,b:number>> -> context<b:string>",
           true},
          {"(function(x:context<a:string,b:number>) true) instance of function<context<a:string>> -> boolean",
           false},
          {"(function() 42) instance of function<> -> string", false},
          {"(function(a:list<number>) {b:1}) instance of function<list<number>> -> context<b:number,c:number>",
           false},
          {"(function(x:number) if x > 0 then x * factor else 0) instance of function<number> -> number",
           true}
        ] do
      assert {:ok, ^expected} = FEEL.evaluate(expr, %{"factor" => Decimal.new(2)}), expr
    end
  end

  test "builtin signatures and calls respect the enclosing scope" do
    for {expression, expected} <- [
          {"abs instance of function<number> -> number", true},
          {"abs instance of function<string> -> number", false},
          {"abs instance of function<days and time duration> -> days and time duration", true},
          {"(function(x:number) abs(x)) instance of function<number> -> number", true},
          {"string length instance of function<string> -> number", true},
          {"string length instance of function<number> -> number", false},
          {"string length instance of function<> -> number", false},
          {"(function(x:string) string length(x)) instance of function<string> -> number", true},
          {"(function(f:function<number> -> boolean) f(1)) instance of function<function<number> -> boolean> -> boolean",
           true}
        ] do
      assert {:ok, ^expected} = FEEL.evaluate(expression), expression
    end
  end

  test "typed arguments apply singleton and date conversions before invocation" do
    assert {:ok, [one]} = FEEL.evaluate("(function(x:list<number>) x)(1)")
    assert Decimal.equal?(one, 1)
    assert {:ok, ^one} = FEEL.evaluate("(function(x:number) x)([1])")

    assert {:ok, %Boxic.FEEL.DateTime{}} =
             FEEL.evaluate(~s|(function(x:date and time) x)(date("2026-01-01"))|)

    assert {:ok, true} = FEEL.evaluate("(function(x:context<a:boolean>) x.a)({a:true,b:1})")
    assert {:ok, nil} = FEEL.evaluate(~s|(function(x:list<number>) x)(["a"])|)
  end
end
