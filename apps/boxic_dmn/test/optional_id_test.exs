defmodule Boxic.DMN.OptionalIdTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN

  defp doc(body),
    do:
      ~s|<definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" namespace="urn:m" name="Model">#{body}</definitions>|

  defp decision(id, name, text, requirements \\ "") do
    attr = if id, do: ~s|id="#{id}"|, else: ""

    """
    <decision #{attr} name="#{name}"><variable name="#{name}" typeRef="number"/>
      #{requirements}
      <literalExpression><text>#{text}</text></literalExpression>
    </decision>
    """
  end

  test "an optional ID never masks an explicit requirement target in either order" do
    a = decision("B", "A", "1")
    b = decision(nil, "B", "2")

    c =
      decision(
        "result",
        "C",
        "A + 2",
        ~s|<informationRequirement><requiredDecision href="#B"/></informationRequirement>|
      )

    for xml <- [doc(a <> b <> c), doc(b <> a <> c)] do
      assert :ok = DMN.Document.validate(xml)
      assert {:ok, tree} = DMN.Document.read(xml)
      assert {:ok, rendered} = DMN.Document.render(tree)
      assert {:ok, ^tree} = DMN.Document.read(rendered)
      assert {:ok, model} = DMN.load_xml(xml)
      assert {:ok, ^model} = DMN.load_xml(xml)
      assert map_size(model.decisions) == 3
      assert model.decisions["B"].name == "A"

      for {name, expected} <- [{"A", 1}, {"B", 2}, {"C", 3}, {"result", 3}] do
        assert {:ok, result} = DMN.evaluate(model, name, %{})
        assert Decimal.equal?(result, expected)
      end
    end
  end

  test "generated IDs avoid existing IDs across kinds, including the first fallback" do
    xml =
      doc(
        ~s|<inputData id="B" name="Input"><variable id="_boxic_decision_1" name="Input" typeRef="number"/></inputData>| <>
          decision(nil, "B", "2")
      )

    assert {:ok, model} = DMN.load_xml(xml)
    assert Map.keys(model.decisions) == ["_boxic_decision_1_"]
    assert {:ok, result} = DMN.evaluate(model, "B", %{})
    assert Decimal.equal?(result, 2)
  end

  test "public names take precedence over unrelated XML IDs after normalized serialization" do
    xml = doc(decision("B", "A", "1") <> decision("other", "B", "2"))
    assert {:ok, model} = DMN.load_xml(xml)
    assert {:ok, output} = DMN.encode_xml(model)
    assert {:ok, reloaded} = DMN.load_xml(output)
    assert {:ok, ^output} = DMN.encode_xml(reloaded)
    assert {:ok, result} = DMN.evaluate(reloaded, "B", %{})
    assert Decimal.equal?(result, 2)
  end
end
