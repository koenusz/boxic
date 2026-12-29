defmodule Boxic.FEEL.DiagnosticsTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL
  import ExUnit.CaptureLog

  defp capture(event), do: send(self(), {:event, event})

  test "lenient reports each visited failure, strict stops at the first even in nested calls" do
    expr = ~S|[1 / 0, date("private input"), {a:1,a:2}, 3]|
    assert {:ok, ast} = FEEL.parse(expr)

    assert {:ok, [nil, nil, nil, %Decimal{coef: 3}]} =
             FEEL.evaluate_ast(ast, %{}, on_diagnostic: &capture/1)

    for code <- [:division_by_zero, :evaluation_error, :duplicate_key] do
      assert_received {:event, %{severity: :error, code: ^code}}
    end

    assert {:ok, nil} = FEEL.evaluate(expr, %{}, error_mode: :strict, on_diagnostic: &capture/1)
    assert_received {:event, %{code: :division_by_zero}}
    refute_received {:event, _}
    assert {:error, %{code: :invalid_option}} = FEEL.evaluate("1", %{}, error_mode: :other)
    assert {:error, %{code: :invalid_syntax}} = FEEL.evaluate("1 +")
  end

  test "reported diagnostics carry only stable codes, never argument values" do
    for {expression, code} <- [
          {"sum(wrong: 1)", :arity_error},
          {"1+true", :type_error},
          {~s|date("secret")|, :evaluation_error}
        ] do
      assert {:ok, nil} = FEEL.evaluate(expression, %{}, on_diagnostic: &capture/1)
      assert_received {:event, %{code: ^code} = event}
      assert map_size(event) == 3
    end

    log = capture_log(fn -> FEEL.evaluate(~s|date("secret")|) end)
    assert log =~ "evaluation_error"
    refute log =~ "secret"
  end

  test "B-FEEL warns on recovered errors and stays quiet on valid defaults and inactive branches" do
    opts = [dialect: :b_feel, on_diagnostic: &capture/1]
    assert {:ok, ~D[1970-01-01]} = FEEL.evaluate(~s|date("bad")|, %{}, opts)
    assert_received {:event, %{severity: :warning, code: :evaluation_error}}
    assert {:ok, %Decimal{coef: 0}} = FEEL.evaluate("1/0", %{}, opts)
    assert_received {:event, %{severity: :warning, code: :division_by_zero}}

    assert {:ok, _} =
             FEEL.evaluate(
               ~s|[date("1970-01-01"),if true then 0 else 1/0,sum([1,"bad"])]|,
               %{},
               opts
             )

    refute_received {:event, _}
  end

  test "parallel runs and reentrant calls keep their own handlers and modes" do
    for {:ok, :done} <-
          Task.async_stream(1..20, fn i ->
            handler = fn _ ->
              {:ok, [nil, nil]} = FEEL.evaluate("[1/0,2/0]", %{}, on_diagnostic: fn _ -> :ok end)
              send(self(), i)
            end

            assert {:ok, nil} =
                     FEEL.evaluate("[1/0,2/0]", %{}, error_mode: :strict, on_diagnostic: handler)

            assert_received ^i
            refute_received ^i
            :done
          end),
        do: :done
  end
end
