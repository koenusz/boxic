defmodule Boxic.FEEL.AuthoringTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL
  alias Boxic.FEEL.{Builtins, ExternalFunctions}

  test "references retain complete paths and separate bound and dynamic names" do
    context = %{"threshold" => nil}
    expr = "rows[amount > threshold and item.active].price"
    assert {:ok, refs} = FEEL.references(expr, context)

    assert refs == %{
             inputs: [["rows"], ["threshold"]],
             bound: [["item", "active"]],
             dynamic: [["amount"]],
             functions: []
           }

    assert {:ok, ast} = FEEL.parse(expr, context)
    assert {:ok, ^refs} = FEEL.references_ast(ast, context)
    assert {:error, %{code: :invalid_ast}} = FEEL.references_ast({:bad})

    assert {:ok, %{inputs: [["customer", "address", "city"]]}} =
             FEEL.references("customer.address.city")

    assert {:ok, %{inputs: [["a-b"]]}} = FEEL.references("a-b", %{"a-b" => nil})
  end

  test "lexical bindings do not leak across calls, context entries or iterations" do
    assert {:ok, %{inputs: [["tax"]], bound: [["a"], ["b"], ["x"]]}} =
             FEEL.references("{a: b + tax, b: 1, f: function(x) x + a}")

    assert {:ok,
            %{
              functions: [["count"]],
              bound: [["partial"], ["x", "items"], ["y", "price"]],
              inputs: [["rows"], ["tax"]]
            }} =
             FEEL.references("for x in rows, y in x.items return y.price * tax + count(partial)")

    assert {:ok, %{functions: [["substring"]], inputs: [["offset"], ["s"]]}} =
             FEEL.references("substring(string: s, start position: offset)")

    assert {:ok, %{inputs: [["rows"]], bound: [["x", "price"]]}} =
             FEEL.references("some x in rows satisfies x.price > 0")

    assert {:ok, %{inputs: [["amount", "value"]], bound: [["amount"]]}} =
             FEEL.references("{x: amount, amount: amount.value}", %{"amount" => nil})
  end

  test "missing inputs are reported only on selected branches, separately from null" do
    for dialect <- [:feel, :b_feel] do
      opts = [dialect: dialect, on_diagnostic: &send(self(), &1)]
      assert {:ok, nil} = FEEL.evaluate("missing", %{}, opts)
      opts = Keyword.put(opts, :missing_input, :report)
      assert {:ok, nil} = FEEL.evaluate("if true then x else absent", %{"x" => nil}, opts)
      assert {:ok, _} = FEEL.evaluate("sum([1])", %{}, opts)
      refute_received %{code: :missing_input}
      assert {:ok, nil} = FEEL.evaluate("absent", %{}, opts)
      assert_received %{code: :missing_input, operation: :identifier, severity: :error}
      assert {:ok, nil} = FEEL.evaluate("[missing, 1]", %{}, [error_mode: :strict] ++ opts)
      assert_received %{code: :missing_input}
    end

    assert {:error, %{code: :invalid_option}} = FEEL.evaluate("x", %{}, missing_input: true)
  end

  test "every runtime built-in has parseable spelling and typed overloads" do
    catalog = FEEL.functions()
    assert Enum.sort(Enum.map(catalog, & &1.id)) == Enum.sort(Builtins.names())

    for %{id: id, name: name, overloads: overloads} <- catalog do
      assert {:ok, {:builtin, ^id}} = Builtins.resolve(id)

      unless id == "not",
        do: assert({:ok, {:call, {:identifier, ^id}, []}} = FEEL.parse(name <> "()"))

      assert overloads != []

      for %{parameters: params, result: result} <- overloads do
        assert result != nil
        assert Enum.all?(params, &(&1.name != "" and &1.type != nil))

        args =
          Enum.map(params, fn p -> {:named_arg, String.replace(p.name, " ", "_"), :sample} end)

        assert {:ok, ordered} = Builtins.normalize_args(id, args)
        assert length(ordered) == length(params)
      end
    end
  end

  test "catalog distinguishes optional, generic, variadic and named overloads" do
    by_name = Map.new(FEEL.functions(), &{&1.name, &1.overloads})

    assert Enum.any?(by_name["substring"], fn overload ->
             match?(%{name: "length", optional: true}, List.last(overload.parameters))
           end)

    assert Enum.any?(by_name["sum"], fn overload ->
             match?([%{type: "number", variadic: true}], overload.parameters)
           end)

    assert [%{parameters: [_, %{variadic: true}]}] = by_name["append"]

    assert Enum.map(by_name["list replace"], &Enum.at(&1.parameters, 1).name) == [
             "match",
             "position"
           ]

    assert {:ok, "bc"} = FEEL.evaluate(~S|substring(string: "abc", start position: 2)|)
    assert {:ok, %Decimal{coef: 6}} = FEEL.evaluate("sum(1,2,3)")
  end

  test "typed analysis projects contexts and preserves function and list types" do
    env = %{"orders" => "list<context<total: number, paid: boolean>>"}

    for {expression, type} <- [
          {"orders[paid].total", {:list, "number"}},
          {"sum(orders.total)", "number"},
          {"for x in orders return x.total * 2", {:list, "number"}},
          {"{a: b + 1, b: 2}", {:context, %{"a" => "number", "b" => "number"}}},
          {"(function(x: number) {x: x + 1}.x)(2)", "number"},
          {"function(x: number) x + 1", {:function, ["number"], "number"}},
          {"(function(x) x.total)(orders[1])", "number"},
          {"today()", "date"},
          {"now()", "date_time"},
          {"[1..3]", {:range, "number"}},
          {"substring(string: \"abc\", start position: 1)", "string"}
        ] do
      assert {:ok, %{type: ^type, diagnostics: []}} = FEEL.analyze(expression, env)
    end

    assert {:ok, %{type: "string"}} = FEEL.analyze("a + 2", %{"a" => "string"}, dialect: :b_feel)

    assert {:ok, %{type: :unknown, diagnostics: [%{code: :invalid_operands}]}} =
             FEEL.analyze("a + 2", %{"a" => "string"})
  end

  test "analysis handles unresolved row fields, inactive branches and invalid declarations" do
    assert {:ok, %{diagnostics: [], references: %{dynamic: [["price"]]}}} =
             FEEL.analyze("rows[price > 1]", %{"rows" => "list<Any>"})

    assert {:ok, %{type: "number", diagnostics: [%{code: :unknown_function}]}} =
             FEEL.analyze("if true then 1 else absent()")

    assert {:error, %{code: :invalid_type}} = FEEL.analyze("x", %{"x" => {:declared, "number"}})
    assert {:ok, %{functions: [["not"]]}} = FEEL.references("not(true)")
  end

  test "analysis reports errors without leaking callbacks or executing them" do
    registry =
      ExternalFunctions.new([
        {"probe", fn _ -> send(self(), :called) end, parameters: [:number], returns: :string}
      ])

    opts = [external_functions: registry]
    assert {:ok, %{type: "string", diagnostics: []}} = FEEL.analyze("probe(2)", %{}, opts)

    assert {:ok, %{type: :unknown, diagnostics: [%{code: :invalid_arguments}]}} =
             FEEL.analyze("probe(false)", %{}, opts)

    assert {:ok, %{diagnostics: [%{code: :invalid_arguments}]}} = FEEL.analyze("substring(1,2)")
    assert {:ok, %{diagnostics: [%{code: :arity_error}]}} = FEEL.analyze("substring(1)")
    assert {:ok, %{diagnostics: [%{code: :unknown_name}]}} = FEEL.analyze("unknown")
    assert {:ok, %{diagnostics: [%{code: :unknown_function}]}} = FEEL.analyze("absent()")
    assert {:error, %{code: :invalid_type}} = FEEL.analyze("x", %{"x" => "nonsense"})
    assert {:error, _} = FEEL.analyze("1 +")
    assert {:ok, _} = FEEL.references("probe(2)", %{"probe" => fn -> send(self(), :called) end})
    refute_received :called
  end
end
