defmodule Boxic.FEEL.NamesTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  test "longest in-scope token sequence wins, punctuation disambiguates arithmetic" do
    ctx = %{
      "a" => Decimal.new(5),
      "b" => Decimal.new(3),
      "a-b" => Decimal.new(8),
      "a-b + c" => 12,
      "Profit and loss" => 2
    }

    assert {:ok, %Decimal{coef: 8}} = FEEL.evaluate("a - b", ctx)
    assert {:ok, 12} = FEEL.evaluate("a - b+c", ctx)
    assert {:ok, n} = FEEL.evaluate("(a)-(b)", ctx)
    assert Decimal.equal?(n, 2)
    assert {:ok, ast} = FEEL.parse("Profit  and\tloss", ctx)
    assert {:ok, 2} = FEEL.evaluate_ast(ast, ctx)
    assert {:ok, true} = FEEL.evaluate_unary_test("> a - b", Decimal.new(9), ctx)
    assert {:ok, "a-b"} = FEEL.evaluate(~S|"a-b"|, ctx)
    assert {:ok, %Decimal{coef: 8}} = FEEL.evaluate("a /* - b */ - b", ctx)
  end

  test "nested names shadow arithmetic only where in scope" do
    ctx = %{"invoice" => %{"a-b" => true}, "a" => Decimal.new(3), "b" => Decimal.new(2)}
    assert {:ok, [true, %Decimal{coef: 1}]} = FEEL.evaluate("[invoice.a - b, a - b]", ctx)

    assert {:ok, [true, %Decimal{coef: 1}]} =
             FEEL.evaluate("[{result: a - b, a-b: true}.result, a - b]", ctx)

    assert {:ok, true} = FEEL.evaluate("{Profit and loss: true}.Profit and loss")
    assert {:ok, true} = FEEL.evaluate("{a-b: true}.a - b")
  end

  test "token boundaries and Unicode whitespace in names, projections and builtins" do
    for cp <-
          Enum.to_list(9..13) ++
            Enum.to_list(0x2000..0x200B) ++
            [0x85, 0xA0, 0x1680, 0x180E, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF] do
      sep = <<cp::utf8>>
      assert {:ok, %Decimal{coef: 2}} = FEEL.evaluate("string#{sep}length(\"xy\")")
      assert {:ok, true} = FEEL.evaluate("{Phone Number: true}.Phone#{sep}Number")
    end

    assert {:ok, 4} = FEEL.evaluate("string lengthened", %{"string lengthened" => 4})
    assert {:ok, 3} = FEEL.evaluate("?value", %{"?value" => 3})
    assert {:ok, 1} = FEEL.evaluate("a·b", %{"a·b" => 1})
    assert {:error, _} = FEEL.parse("·b")
    assert {:error, _} = FEEL.parse("×")
    assert {:error, _} = FEEL.parse("{if: true}")
  end

  test "vertical space is excluded from strings, escaped characters remain valid" do
    for c <- 10..13, do: assert({:error, _} = FEEL.parse(<<34, c, 34>>))
    assert {:ok, "'\n"} = FEEL.evaluate(~S|"\'\n"|)
    assert {:ok, %Decimal{coef: 2}} = FEEL.evaluate("1 + // note\r1")
  end

  test "dollar qualification requires the matching name in the current scope" do
    ctx = %{"order" => %{"p$price" => true}, "elsewhere" => %{"p$price2" => true}}
    assert {:ok, true} = FEEL.evaluate("order.p$price", ctx)
    assert {:ok, "p$price"} = FEEL.evaluate(~s|"p$price"|, ctx)

    for expr <- [
          "p$price",
          "order.q$price",
          "elsewhere.p$price",
          "order.p$price2",
          "order.p $price",
          "order.p$ price",
          "order.p$$price",
          "$price"
        ] do
      assert {:error, %{code: :invalid_syntax}} = FEEL.parse(expr, ctx), expr
    end
  end
end
