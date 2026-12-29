defmodule Boxic.FEEL.FilterAndArithmeticTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  test "a predicate runs only with a bound item, once per element" do
    registry =
      FEEL.ExternalFunctions.new([
        {"probe",
         fn x ->
           send(self(), {:called, x})
           true
         end, ["x"]}
      ])

    for mode <- [:strict, :lenient] do
      opts = [
        error_mode: mode,
        on_diagnostic: &send(self(), {:event, &1}),
        external_functions: registry
      ]

      assert {:ok, [%Decimal{coef: 2}, %Decimal{coef: 3}]} =
               FEEL.evaluate("[1,2,3][item > 1]", %{}, opts)

      assert {:ok, [%{"x" => %Decimal{coef: 2}}]} =
               FEEL.evaluate("[{x:1},{x:2}][x > 1]", %{}, opts)

      assert {:ok, []} = FEEL.evaluate("[][item > 1]", %{}, opts)
      assert {:ok, nil} = FEEL.evaluate("[][1]", %{}, opts)
      assert {:ok, nil} = FEEL.evaluate("[][count([1])]", %{}, opts)
      assert {:ok, [_, _]} = FEEL.evaluate("[1,2][probe(item)]", %{}, opts)
      assert_received {:called, %Decimal{coef: 1}}
      assert_received {:called, %Decimal{coef: 2}}
      refute_received {:called, _}
      refute_received {:event, _}
    end
  end

  test "Table 60 divides duration magnitudes without rounding a reciprocal first" do
    for expr <- [
          ~S|@"P3M" / 3 = @"P1M"|,
          ~S|@"PT3S" / 3 = @"PT1S"|,
          ~S|@"P3M" / -3 = @"-P1M"|,
          ~S|@"PT3S" / 0 = null|
        ] do
      assert {:ok, true} = FEEL.evaluate(expr), expr
    end
  end

  test "named zones retain fractional seconds across zero, borrowing and DST" do
    for {base, op, expected} <- [
          {"2026-01-02T03:04:05.75", "+", "2026-01-02T03:04:05.75"},
          {"2026-01-02T03:04:00", "-", "2026-01-02T03:03:59.5"},
          {"2026-03-29T01:59:59.75", "+", "2026-03-29T03:00:00.25"}
        ] do
      delta = if base == expected, do: "PT0S", else: "PT0.5S"
      expr = ~s|@"#{base}@Europe/Paris" #{op} @"#{delta}" = @"#{expected}@Europe/Paris"|
      assert {:ok, true} = FEEL.evaluate(expr), expr
    end
  end

  test "enforce year bounds, 24-hour rollover and offset limits in all constructors" do
    for expr <- [
          ~S|@"999999999-12-31T23:59:59Z" + @"PT1S"|,
          ~S|@"999999999-12-31" + @"P1D"|,
          ~S|@"-999999999-01-01" - @"P1M"|,
          ~S|date and time("2024-01-01T24:00:00.5")|,
          ~S|date and time("999999999-12-31T24:00:00")|,
          ~S|date and time(@"2024-01-01", @"00:00:00", "+14:30")|,
          ~S|date and time(@"2024-01-01", @"00:00:00", "-14:01")|
        ] do
      assert {:ok, nil} = FEEL.evaluate(expr), expr
    end

    assert {:ok, true} =
             FEEL.evaluate(
               ~S|date and time("2024-01-01T24:00:00.000Z") = @"2024-01-02T00:00:00Z"|
             )
  end
end
