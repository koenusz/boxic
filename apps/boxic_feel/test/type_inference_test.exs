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

  test "indirect invocation specializes a lexical closure without leaking the caller scope" do
    assert {:ok, fun} =
             FEEL.evaluate("function(x, y:number) if choice then x else y", %{"choice" => true})

    context = %{"f" => fun, "choice" => false, "span" => "P3M", "key" => "n"}

    for {body, type} <- [
          {~s|f(y: 2, x: "a")|, "string"},
          {~s|{f: function(x) x, n:f(x:2)}.n|, "number"},
          {"(function(f) f(3))(function(n) n + 4)", "number"},
          {"(function(x) function(y) x + y)(2)(3)", "number"},
          {"(function(x) function(y) x + y)(2)", "function<number> -> number"},
          {"(function(f) f(3))(abs)", "number"},
          {"duration(span)", "years and months duration"},
          {~s|{s:"P3D",v:duration(s)}.v|, "days and time duration"},
          {~s|(function(text) range(text))("[1..3]")|, "range<number>"},
          {"get value({n:2},key)", "number"},
          {"if choice then 1 else true", "boolean"}
        ] do
      expr = "(function() #{body}) instance of function<> -> #{type}"
      assert {:ok, true} = FEEL.evaluate(expr, context), expr
    end
  end

  test "invocations convert typed inputs without weakening signature variance" do
    for {body, type} <- [
          {"(function(n:number) n)([1])", "number"},
          {"(function(ns:list<number>) ns)(1)", "list<number>"},
          {"(function(d:date and time) d)(today())", "date and time"},
          {"(function(d:date and time) d.hour)([today()])", "number"},
          {~s|string length(["one"])|, "number"}
        ] do
      expr = "(function() #{body}) instance of function<> -> #{type}"
      assert {:ok, true} = FEEL.evaluate(expr), expr
    end

    for expr <- [
          "(function(x:number) x) instance of function<list<number>> -> number",
          "(function() (function(x:number) x)([1,2])) instance of function<> -> number",
          "(function() (function(x) x)(y: 2)) instance of function<> -> number",
          "(function() (function(f) f(f))(function(f) f(f))) instance of function<> -> number",
          "(function(x:string) duration(x)) instance of function<string> -> days and time duration"
        ] do
      assert {:ok, false} = FEEL.evaluate(expr), expr
    end
  end

  test "an unknown branch preserves only guaranteed structural fields" do
    expr =
      "(function(flag:boolean) if flag then {n:1,a:true} else {n:2,b:3}) instance of function<boolean> -> "

    assert {:ok, true} = FEEL.evaluate(expr <> "context<n:number>")
    assert {:ok, false} = FEEL.evaluate(expr <> "context<a:boolean>")
  end

  test "registered contracts drive type inference without dispatching callbacks" do
    probe = fn _ -> send(self(), :called) end

    registry =
      FEEL.ExternalFunctions.new([
        {"label", probe, [parameters: [:integer], returns: :string]},
        {"positive", probe, [parameters: [{:varargs, :number}], returns: :boolean]},
        {"opaque", probe, [parameters: [:feel]]}
      ])

    for {body, type, result} <- [
          {"label(1)", "string", true},
          {"label(true)", "string", false},
          {"label(1)", "number", false},
          {"positive(1,2)", "boolean", true},
          {"opaque(1)", "number", false}
        ] do
      expr = "(function() #{body}) instance of function<> -> #{type}"
      assert {:ok, ^result} = FEEL.evaluate(expr, %{}, external_functions: registry), expr
    end

    refute_received :called
  end

  test "Table 62 preserves the result of a known branch, list position or literal concatenation" do
    for {body, type} <- [
          {~s|[1,"x"][1]|, "number"},
          {~s|[1,"x"][-1]|, "string"},
          {~s|if 1 = 1 then 1 else "x"|, "number"},
          {~s|if 1.0 != 1 then 1 else "x"|, "string"},
          {~s|duration("P" + "1D")|, "days and time duration"},
          {~s|duration("P" + ["1D","3M"][2])|, "years and months duration"}
        ] do
      assert {:ok, true} = FEEL.evaluate("(function() #{body}) instance of function<> -> #{type}"),
             body
    end

    assert {:ok, false} =
             FEEL.evaluate(~s|(function() [1,"x"][1]) instance of function<> -> string|)
  end

  test "type inspection skips calls in predicates and in unselected literals" do
    registry = FEEL.ExternalFunctions.new([{"probe", fn -> send(self(), :called) end, []}])

    for body <- ["if 1 = 1 then 1 else probe()", "[probe(),1][2]", "if probe() = 1 then 1 else 2"] do
      assert {:ok, true} =
               FEEL.evaluate("(function() #{body}) instance of function<> -> number", %{},
                 external_functions: registry
               )
    end

    refute_received :called
  end

  test "context constructors retain ordered fields and nested path replacements" do
    for {body, type} <- [
          {~s|context([{label:"x",key:label,value:2}])|, "context<x:number>"},
          {~s|context({key:"x",value:2})|, "context<x:number>"},
          {"context merge([{a:1},{b:2}])", "context<a:number,b:number>"},
          {~s|context merge(contexts:[{a:1,b:2},{a:"updated"}])|, "context<a:string,b:number>"},
          {~s|context([{key:"a",value:1},{key:"b",value:true,extra:3}])|,
           "context<a:number,b:boolean>"},
          {~s|context put({n:1,a:{x:1,y:true}},["a","x"],"v")|,
           "context<n:number,a:context<x:string,y:boolean>>"},
          {~s|context put(value:true,keys:["nested","key"],context:{nested:{n:2}})|,
           "context<nested:context<n:number,key:boolean>>"},
          {"context(get entries({x:1,y:true}))", "context<x:number,y:boolean>"},
          {"get entries({a:1,b:2})", "list<context<key:string,value:number>>"},
          {"context merge(captured)", "context<a:string,b:number>"},
          {~s|(function(xs) context(xs))([{key:"one",value:1}])|, "context<one:number>"}
        ] do
      expr = "(function() #{body}) instance of function<> -> #{type}"

      assert {:ok, true} =
               FEEL.evaluate(expr, %{"captured" => [%{"a" => "abc"}, %{"b" => Decimal.new(2)}]}),
             expr
    end

    for body <- [
          ~s|context merge([{a:1},{a:"text"}])|,
          ~s|context([{key:"a",value:1},{key:"a",value:2}])|,
          ~s|context put({a:1},["a","b"],2)|,
          ~s|context put({a:1},[],2)|
        ] do
      expr = "(function() #{body}) instance of function<> -> context<a:number>"
      assert {:ok, false} = FEEL.evaluate(expr), expr
    end
  end
end
