defmodule Boxic.DMN.LevelThreeTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN

  @model "https://www.omg.org/spec/DMN/20240513/MODEL/"
  defp doc(namespace, body),
    do:
      ~s|<definitions xmlns="#{@model}" namespace="#{namespace}" id="defs" name="model">#{body}</definitions>|

  defp import_xml(ns, prefix),
    do: ~s|<import name="#{prefix}" namespace="#{ns}" importType="#{@model}"/>|

  defp decision(name, expression, requirements \\ "", type \\ "") do
    """
    <decision id="#{name}" name="#{name}"><variable name="#{name}" #{type}/>
      #{requirements}<literalExpression><text>#{expression}</text></literalExpression>
    </decision>
    """
  end

  defp requires(id),
    do: ~s|<informationRequirement><requiredDecision href="#{id}"/></informationRequirement>|

  test "1.6 output validation rejects illegal attributes without silently dropping them" do
    path = Path.join(__DIR__, "fixtures/interchange/decision_table.dmn")

    xml =
      File.read!(path)
      |> String.replace(
        ~s|id="classification_output"|,
        ~s|id="classification_output" name="result" typeRef="string"|
      )

    for version <- ["20230324", "20240513"] do
      assert {:ok, m} = DMN.load_xml(String.replace(xml, "20230324", version))
      assert {:error, errors} = DMN.encode_xml(m, target_version: "1.6")

      assert Enum.map(errors, &{&1.code, List.last(&1.path)}) == [
               {:invalid_output_clause, :name},
               {:invalid_output_clause, :type_ref}
             ]
    end
  end

  test "a dependency failure propagates through the evaluation and strict stops before the next error" do
    a =
      doc(
        "urn:a",
        decision("Child", "1 / 0") <>
          decision("Parent", "[Child, date(&quot;bad&quot;), 3]", requires("#Child"))
      )

    assert {:ok, m} = DMN.load_xml(a)
    report = fn event -> send(self(), {:report, event.code}) end

    assert {:ok, [nil, nil, %Decimal{coef: 3}]} =
             DMN.evaluate(m, "Parent", %{}, on_diagnostic: report)

    assert_received {:report, :division_by_zero}
    assert_received {:report, :evaluation_error}
    assert {:ok, nil} = DMN.evaluate(m, "Parent", %{}, error_mode: :strict, on_diagnostic: report)
    assert_received {:report, :division_by_zero}
    refute_received {:report, _}
  end

  test "typeConstraint checks the whole collection and allowedValues checks each element" do
    for {collection, rule, values, expected} <- [
          {false, "<typeConstraint><text>&gt;0</text></typeConstraint>", "-1", nil},
          {false, "<typeConstraint><text>&gt;0</text></typeConstraint>", "1", Decimal.new(1)},
          {true, "<typeConstraint><text>count(?) &gt; 1</text></typeConstraint>", "[1]", nil},
          {true, "<typeConstraint><text>count(?) &gt; 1</text></typeConstraint>", "[1,2]",
           [Decimal.new(1), Decimal.new(2)]},
          {true, "<allowedValues><text>1,2</text></allowedValues>", "[1,3]", nil},
          {true, "<allowedValues><text>1,2</text></allowedValues>", "[2]", [Decimal.new(2)]}
        ] do
      item =
        ~s|<itemDefinition name="Domain" isCollection="#{collection}"><typeRef>number</typeRef>#{rule}</itemDefinition>|

      xml = doc("urn:a", item <> decision("Result", values, "", ~s|typeRef="Domain"|))
      assert {:ok, model} = DMN.load_xml(xml)
      assert {:ok, ^expected} = DMN.evaluate(model, "Result")
    end
  end

  test "same names and IDs in distinct namespaces are memoized independently" do
    for requirements <- [
          requires("#Amount") <> requires("urn:b#Amount"),
          requires("urn:b#Amount") <> requires("#Amount")
        ] do
      a =
        doc(
          "urn:a",
          import_xml("urn:b", "b") <>
            decision("Amount", "1") <> decision("Total", "Amount + b.Amount", requirements)
        )

      b = doc("urn:b", import_xml("urn:a", "a") <> decision("Amount", "2"))
      assert {:ok, m} = DMN.load_xml(a, imports: %{"urn:b" => b})
      assert {:ok, Decimal.new(3)} == DMN.evaluate(m, "Total")
      assert {:ok, Decimal.new(1)} == DMN.evaluate(m, "Amount")
      assert {:ok, Decimal.new(2)} == DMN.evaluate(m, "b.Amount")
    end
  end

  test "decision cycles across models are still rejected" do
    a = doc("urn:a", import_xml("urn:b", "b") <> decision("A", "b.B", requires("urn:b#B")))
    b = doc("urn:b", import_xml("urn:a", "a") <> decision("B", "a.A", requires("urn:a#A")))
    assert {:ok, m} = DMN.load_xml(a, imports: %{"urn:b" => b})
    assert {:error, {:cyclic_decision_dependency, "A"}} = DMN.evaluate(m, "A")
  end

  test "empty prefix keeps local precedence" do
    a = doc("urn:a", import_xml("urn:b", "") <> decision("Amount", "1"))
    b = doc("urn:b", decision("Amount", "2"))
    assert {:ok, m} = DMN.load_xml(a, imports: %{"urn:b" => b})
    assert {:ok, Decimal.new(1)} == DMN.evaluate(m, "Amount")
  end
end
