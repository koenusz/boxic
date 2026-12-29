defmodule Boxic.MoneyTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  @opts [extensions: [Boxic.Money]]
  @portable %{"amount" => "63.20", "currency" => "USD"}

  test "rejects malformed portable contexts and invalid constructor arities" do
    assert {:error, :invalid_money} = Boxic.Money.cast(Map.put(@portable, "extra", true))
    assert {:error, :invalid_money} = Boxic.Money.dump(nil)
    opts = [on_diagnostic: &send(self(), &1)] ++ @opts
    assert {:ok, nil} = FEEL.evaluate("money()", %{}, opts)
    assert_received %{code: :arity_error}
    assert {:ok, nil} = FEEL.evaluate("money(input).missing", %{"input" => @portable}, opts)
    assert {:ok, nil} = FEEL.evaluate("money(input)", %{"input" => "invalid"}, opts)
    assert_received %{code: :invalid_money}
  end

  test "portable strings round trip without losing scale or currency" do
    assert {:ok, %Money{} = value} = Boxic.Money.cast(@portable)
    assert {:ok, @portable} = Boxic.Money.dump(value)
    assert {:ok, ^value} = FEEL.evaluate("money(input)", %{"input" => @portable}, @opts)
    assert {:ok, ^value} = FEEL.evaluate(~S|money({currency:"USD", amount:63.20})|, %{}, @opts)

    for amount <- [1.01, "NaN", "1e2", "01", "1.0x", "2\n", nil] do
      assert {:error, :invalid_amount} = Boxic.Money.cast(%{@portable | "amount" => amount})
    end

    for currency <- ["usd", "ZZZ", "USD\n", nil] do
      assert {:error, :invalid_currency} = Boxic.Money.cast(%{@portable | "currency" => currency})
    end
  end

  test "native values support arithmetic, projection and comparisons in both dialects" do
    ctx = %{"invoice" => %{"total" => Money.new(:USD, "63.20")}}

    for dialect <- [:feel, :b_feel] do
      opts = Keyword.put(@opts, :dialect, dialect)

      for {expr, expected} <- [
            {"invoice.total * 1.21", "76.4720"},
            {"2 * invoice.total", "126.40"},
            {"invoice.total / 2", "31.60"},
            {"-invoice.total", "-63.20"},
            {~S|invoice.total + money("USD", 0.01)|, "63.21"},
            {~S|invoice.total - money("USD", "1.20")|, "62.00"}
          ] do
        assert {:ok, value} = FEEL.evaluate(expr, ctx, opts)
        assert {:ok, %{"currency" => "USD", "amount" => ^expected}} = Boxic.Money.dump(value)
      end

      for expr <- [
            "invoice.total instance of money",
            ~S|invoice.total.currency = "USD"|,
            "invoice.total.amount = 63.2",
            ~S|invoice.total = money("USD",63.2)|,
            ~S|invoice.total > money("USD",60)|,
            ~S|invoice.total in [money("USD",60)..money("USD",70)]|
          ] do
        assert {:ok, true} = FEEL.evaluate(expr, ctx, opts)
      end

      assert {:ok, true} =
               FEEL.evaluate_unary_test(
                 ~S|>= money("USD",60)|,
                 ctx["invoice"]["total"],
                 %{},
                 opts
               )
    end
  end

  test "errors report a code without producing a default amount" do
    for dialect <- [:feel, :b_feel],
        {expression, code} <- [
          {~S|money("USD",1) + money("EUR",1)|, :currency_mismatch},
          {~S|money("USD",1) / 0|, :division_by_zero},
          {~S|money("USD",1) + 1|, :type_error},
          {~S|money("USD","no")|, :invalid_amount}
        ] do
      opts = [dialect: dialect, on_diagnostic: &send(self(), &1)] ++ @opts
      assert {:ok, nil} = FEEL.evaluate(expression, %{}, opts)
      assert_received %{severity: :error, code: ^code}
    end
  end

  test "strict mode stops on invalid arithmetic and restores the standard scope" do
    ctx = %{"a" => Money.new(:USD, "1"), "b" => Money.new(:EUR, "1")}
    opts = [error_mode: :strict, on_diagnostic: &send(self(), &1)] ++ @opts
    assert {:ok, nil} = FEEL.evaluate("[a - b, 5]", ctx, opts)
    assert_received %{code: :currency_mismatch}
    assert {:ok, nil} = FEEL.evaluate("a > b", ctx, opts)
    assert_received %{code: :type_error}
    assert {:ok, nil} = FEEL.evaluate("a.amount", ctx)
    assert {:ok, :unknown} = FEEL.infer_scalar("a", ctx)
  end

  test "a portable input can be doubled without shadowing its currency" do
    ctx = %{"amount" => @portable}
    assert {:ok, total} = FEEL.evaluate("money(amount) * 2", ctx, [dialect: :b_feel] ++ @opts)
    assert {:ok, %{"currency" => "USD", "amount" => "126.40"}} = Boxic.Money.dump(total)
  end

  test "metadata and scalar inference use the same definitions" do
    assert {:ok, %{"money" => d}} = FEEL.Extension.catalog([Boxic.Money])
    assert {:ok, ["money"]} = FEEL.Extension.completions([Boxic.Money], nil, "mo")
    assert {:ok, ["amount", "currency"]} = FEEL.Extension.completions([Boxic.Money], "money", "")
    assert {:ok, ["currency"]} = FEEL.Extension.completions([Boxic.Money], "money", "cu")
    assert {:ok, []} = FEEL.Extension.completions([], "money", "")
    assert d.properties == %{"currency" => "string", "amount" => "number"}
    ctx = %{"invoice" => %{"total" => Money.new(:USD, "1")}}

    assert {:ok, %{type: "money", diagnostics: []}} =
             FEEL.analyze(
               ~S|invoice.total + money("USD", 3)|,
               %{"invoice" => "context<total: money>"},
               @opts
             )

    assert {:ok, "money"} = FEEL.infer_scalar("invoice.total * 2", ctx, @opts)
    assert {:ok, "number"} = FEEL.infer_scalar(~S|money("USD", 3).amount|, %{}, @opts)
    assert {:ok, :unknown} = FEEL.infer_scalar("invoice.total + 2", ctx, @opts)
  end

  test "extension state is isolated across nested evaluations and rejected when ambiguous" do
    source = ~S|money("USD", 1)|
    assert {:error, %{code: :unknown_identifier}} = FEEL.evaluate(source)

    registry =
      FEEL.ExternalFunctions.new([
        {"nested", fn -> match?({:error, _}, FEEL.evaluate(source)) end, []}
      ])

    assert {:ok, true} =
             FEEL.evaluate(
               "nested() and (money(\"USD\",1).amount = 1)",
               %{},
               [external_functions: registry] ++ @opts
             )

    assert {:error, %{code: :unknown_identifier}} = FEEL.evaluate(source)

    for ext <- [Boxic.Money, [String], [Boxic.Money, Boxic.Money]] do
      assert {:error, %{code: :invalid_option}} = FEEL.evaluate(source, %{}, extensions: ext)
    end
  end

  test "a B-FEEL decision table evaluates money tests and returns native amounts" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" namespace="urn:money" name="Model"
      expressionLanguage="https://www.omg.org/spec/DMN/20240513/B-FEEL/">
      <inputData id="input" name="total"><variable name="total"/></inputData>
      <decision id="d" name="Result"><variable name="Result"/>
        <informationRequirement><requiredInput href="#input"/></informationRequirement>
        <decisionTable>
          <input><inputExpression><text>total</text></inputExpression></input>
          <output/>
          <rule><inputEntry><text>&gt; money("USD", 10)</text></inputEntry>
          <outputEntry><text>total * 2</text></outputEntry></rule>
        </decisionTable>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)
    ctx = %{"total" => Money.new(:USD, "63.20")}
    assert {:ok, result} = Boxic.DMN.evaluate(model, "Result", ctx, @opts)
    assert {:ok, %{"amount" => "126.40", "currency" => "USD"}} = Boxic.Money.dump(result)
  end
end
