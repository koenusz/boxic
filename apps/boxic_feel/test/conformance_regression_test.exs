defmodule Boxic.FEEL.ConformanceRegressionTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  test "Table 76 named list calls preserve their positional results" do
    for dialect <- [:feel, :b_feel],
        {name, expected} <- [{"sum", 4}, {"mean", 2}, {"count", 2}, {"min", 1}, {"max", 3}] do
      assert {:ok, result} = FEEL.evaluate("#{name}(list: [1,3])", %{}, dialect: dialect)
      assert Decimal.equal?(result, expected)
      assert {:ok, ^result} = FEEL.evaluate("#{name}([1,3])", %{}, dialect: dialect)
    end
  end

  test "B-FEEL filters named numeric lists after binding" do
    for name <- ~w(sum mean median mode product stddev) do
      assert {:ok, expected} = FEEL.evaluate("#{name}([1,1,3])", %{}, dialect: :b_feel)

      assert {:ok, ^expected} =
               FEEL.evaluate(~s|#{name}(list: [1,1,"bad",3])|, %{}, dialect: :b_feel)
    end

    assert {:ok, nil} = FEEL.evaluate("sum(list: [])")
    assert {:ok, %Decimal{coef: 0}} = FEEL.evaluate("sum(list: [])", %{}, dialect: :b_feel)
    assert {:ok, nil} = FEEL.evaluate("sum(other: [1])")
    assert {:ok, nil} = FEEL.evaluate("sum(list: [1],list: [2])")
  end

  test "Table 64 omitted named parameters bind null and shadow the closure" do
    for dialect <- [:feel, :b_feel] do
      assert {:ok, [nil, %Decimal{coef: 4}, nil]} =
               FEEL.evaluate("(function(x,y,z) [x,y,z])(y: 4)", %{"x" => 1}, dialect: dialect)
    end

    for args <- ["4", "w: 4", "x: 4,x: 5"] do
      assert {:ok, nil} =
               FEEL.evaluate("(function(x,y) x)(#{args})")
    end
  end

  test "Table 50 quantifies over each combination of bindings" do
    for dialect <- [:feel, :b_feel],
        {expression, expected} <- [
          {"some i in [1,2], j in [3,4] satisfies i+j = 5", true},
          {"every i in [1,2], j in [3,4] satisfies i+j < 6", false},
          {"every i in [1,2], j in [i,i+1], k in [j] satisfies k >= i", true},
          {"some i in [1,2], j in [] satisfies true", false},
          {"every i in [1,2], j in [] satisfies false", true}
        ] do
      assert {:ok, ^expected} = FEEL.evaluate(expression, %{}, dialect: dialect)
    end

    assert {:error, %FEEL.Error{code: :invalid_syntax}} =
             FEEL.evaluate("some i in [1], satisfies true")
  end

  test "an entry can read its outer value while siblings see its local result" do
    context = %{"amount" => %{"currency" => "USD", "amount" => "63.20"}}
    original = "{currency: amount.currency, amount: string(number(amount.amount) * 2)}"

    safe =
      "(function(source) {currency: source.currency, amount: string(number(source.amount) * 2)})(amount)"

    for dialect <- [:feel, :b_feel] do
      opts = [dialect: dialect, on_diagnostic: &send(self(), &1)]

      assert {:ok, %{"currency" => nil, "amount" => "126.40"}} =
               FEEL.evaluate(original, context, opts)

      assert_received %{code: :missing_property}

      assert {:ok, %{"currency" => "USD", "amount" => "126.40"}} =
               FEEL.evaluate(safe, context, opts)

      assert {:ok, nil} = FEEL.evaluate("{x:x}", %{}, opts)
      assert_received %{code: :cyclic_context}
    end
  end

  test "context dependencies respect local bindings and report cycles" do
    assert {:ok, Decimal.new(3)} == FEEL.evaluate("{a: b + 1, b: 2}.a")
    assert {:ok, Decimal.new(3)} == FEEL.evaluate("{a: b + 1, b: 2}.a", %{"b" => Decimal.new(9)})
    assert {:ok, [Decimal.new(2)]} == FEEL.evaluate("{x: for x in [2] return x}.x")
    assert {:ok, nil} = FEEL.evaluate("{a:b,b:a}", %{}, on_diagnostic: &send(self(), &1))
    assert_received %{code: :cyclic_context}
  end

  test "quantifiers apply three-valued logic and reject non-Boolean predicates" do
    assert {:ok, nil} = FEEL.evaluate("some x in [1,true] satisfies x")
    assert {:ok, nil} = FEEL.evaluate("some x in [false,null] satisfies x")
    assert {:ok, nil} = FEEL.evaluate("every x in [null,true] satisfies x")
    assert {:ok, true} = FEEL.evaluate("some x in [null,true] satisfies x")
    assert {:ok, false} = FEEL.evaluate("every x in [null,false] satisfies x")
  end

  test "Table 75 indexes Unicode code points including combining characters" do
    for dialect <- [:feel, :b_feel] do
      ctx = %{"s" => "e\u0301👋🏽"}
      assert {:ok, %Decimal{coef: 4}} = FEEL.evaluate("string length(s)", ctx, dialect: dialect)
      assert {:ok, "\u0301"} = FEEL.evaluate("substring(s, 2, 1)", ctx, dialect: dialect)
      assert {:ok, "🏽"} = FEEL.evaluate("substring(s, -1)", ctx, dialect: dialect)
    end
  end
end
