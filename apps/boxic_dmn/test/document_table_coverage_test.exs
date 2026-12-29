defmodule Boxic.DMN.DocumentTableCoverageTest do
  use ExUnit.Case, async: true

  alias Boxic.DMN.Document

  defp validate(inputs, rows, opts \\ []) do
    default = if opts[:default], do: "<defaultOutputEntry><text>2</text></defaultOutputEntry>"
    language = if opts[:language], do: ~s| expressionLanguage="#{opts[:language]}"|
    policy = if opts[:policy], do: ~s| hitPolicy="#{opts[:policy]}"|

    clauses =
      Enum.map_join(inputs, fn {expr, domain} ->
        values = if domain, do: "<inputValues><text>#{domain}</text></inputValues>"
        "<input><inputExpression><text>#{expr}</text></inputExpression>#{values}</input>"
      end)

    rules =
      Enum.map_join(rows, fn row ->
        entries = Enum.map_join(row, &"<inputEntry><text>#{&1}</text></inputEntry>")
        "<rule>#{entries}<outputEntry><text>1</text></outputEntry></rule>"
      end)

    Document.validate("""
    <definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" name="Model" namespace="urn:m"#{language}>
      <decision id="d" name="D"><variable name="D" typeRef="number"/>
        <decisionTable#{policy}>#{clauses}<output>#{default}</output>#{rules}</decisionTable>
      </decision>
    </definitions>
    """)
  end

  test "a universal rule makes the table complete even without input clauses" do
    for {inputs, row} <- [
          {[], []},
          {[{"1", nil}], [" - "]},
          {[{"x", "1, 2"}, {"true", nil}], ["-", "-"]}
        ] do
      assert :ok = validate(inputs, [row])

      assert {:error, [%{code: :default_on_complete_table, clause: "10.3.2.10"}]} =
               validate(inputs, [row], default: true)
    end
  end

  test "overlapping universal rules violate only UNIQUE, including the implicit policy" do
    for {inputs, row} <- [{[], []}, {[{"1", nil}], ["-"]}] do
      for policy <- [nil, "UNIQUE"] do
        assert {:error, [%{code: :overlapping_unique_rules, clause: "8.2.11"}]} =
                 validate(inputs, [row, row], policy: policy)
      end

      assert :ok = validate(inputs, [row, row], policy: "FIRST")
    end
  end

  test "a dash can miss null without a domain and a partial row does not establish coverage" do
    for expr <- ["null", "x", "1 / 0"] do
      assert :ok = validate([{expr, nil}], [["-"]], default: true)
    end

    assert :ok = validate([{"x", "1, 2"}, {"y", "1, 2"}], [["-", "1"]], default: true)
    assert :ok = validate([{"x", "1, 2"}], [["1"], ["2"]])
    assert {:error, [%{code: :rule_width}]} = validate([{"1", nil}], [[]], default: true)
  end

  test "finite domains cover all combinations and compare numbers by FEEL value" do
    inputs = [{"x", "-1, 2"}, {"y", "true, false"}]
    rows = [["-1.0", "-"], ["2", "true"], ["2", "false"]]
    assert :ok = validate(inputs, rows)
    assert :ok = validate(inputs, tl(rows), default: true)
    assert {:error, [%{code: :default_on_complete_table}]} = validate(inputs, rows, default: true)

    assert {:error, [%{code: :overlapping_unique_rules}]} =
             validate(inputs, [["-1, 2", "true"], ["2.0", "true"]])
  end

  test "foreign languages and dynamic domains are not interpreted as literal FEEL" do
    assert :ok = validate([{"x", "1, 2"}], [["-"]], default: true, language: "urn:other")
    assert :ok = validate([{"x", "1, 1 / 0"}], [["1"]], default: true)
    assert :ok = validate([{"x", "1, 2"}], [["1"], ["f()"]], default: true)
  end
end
