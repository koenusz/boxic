defmodule Boxic.DMN.HitPolicyEqualityTest do
  use ExUnit.Case, async: true

  alias Boxic.DMN.Model.{DecisionRule, DecisionTable, OutputClause}

  defp evaluate(policy, expressions) do
    table = %DecisionTable{
      hit_policy: policy,
      outputs: [%OutputClause{allowed_values: "1, 2"}],
      rules: Enum.map(expressions, &%DecisionRule{id: &1, output_entries: [&1]})
    }

    Boxic.DMN.DecisionTable.evaluate(table, %{})
  end

  test "ANY accepts numerically equal results with different scales" do
    assert {:ok, result} = evaluate("ANY", ["1", "1.0"])
    assert Decimal.equal?(result, 1)
  end

  test "ANY rejects incomparable results" do
    assert {:error, {:any_hit_policy_violation, _}} = evaluate("ANY", ["1", ~s("1")])
  end

  test "priority policies rank scalar decimals by FEEL value" do
    assert {:ok, result} = evaluate("PRIORITY", ["2", "1.0"])
    assert Decimal.equal?(result, 1)
    assert {:ok, [first, second]} = evaluate("OUTPUT_ORDER", ["2", "1.0"])
    assert Decimal.equal?(first, 1)
    assert Decimal.equal?(second, 2)
  end

  test "incomparable outputs have no priority" do
    assert {:error, :output_not_in_priority_values} = evaluate("PRIORITY", [~s("1")])
  end
end
