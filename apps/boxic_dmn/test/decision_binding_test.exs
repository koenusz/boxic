defmodule Boxic.DMN.DecisionBindingTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN

  defp load(body) do
    xml =
      ~s|<definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" namespace="urn:s" name="M">#{body}</definitions>|

    assert :ok = DMN.Document.validate(xml)
    assert {:ok, model} = DMN.load_xml(xml)
    model
  end

  test "XML ids and untrusted input keys cannot replace required decisions" do
    for id <- ["a", "B"], reverse <- [true, false] do
      refs = [id, "b"]

      requirements =
        Enum.map_join(
          if(reverse, do: Enum.reverse(refs), else: refs),
          &~s|<informationRequirement><requiredDecision href="##{&1}"/></informationRequirement>|
        )

      model =
        load("""
        <decision id="#{id}" name="A"><variable name="A" typeRef="number"/><literalExpression><text>1</text></literalExpression></decision>
        <decision id="b" name="B"><variable name="B" typeRef="number"/><literalExpression><text>2</text></literalExpression></decision>
        <decision id="c" name="Total"><variable name="Total" typeRef="number"/>
        #{requirements}<literalExpression><text>A+B</text></literalExpression></decision>
        """)

      for inputs <- [%{}, %{"A" => Decimal.new(80), "b" => nil}] do
        assert {:ok, %Decimal{coef: 3}} = DMN.evaluate(model, "Total", inputs)
      end
    end
  end

  test "explicit imported decision inputs are limited to the DMN 1.5 host profile" do
    for {version, expected} <- [{"20230324", 9}, {"20240513", 11}] do
      ns = "https://www.omg.org/spec/DMN/#{version}/MODEL/"

      imported = """
      <definitions xmlns="#{ns}" name="Other" namespace="urn:b">
        <decision id="d" name="A"><variable name="A" typeRef="number"/>
          <literalExpression><text>7</text></literalExpression></decision>
      </definitions>
      """

      xml = """
      <definitions xmlns="#{ns}" name="Root" namespace="urn:a">
        <import name="b" namespace="urn:b" importType="#{ns}"/>
        <inputData id="x" name="A"><variable name="A" typeRef="number"/></inputData>
        <decision id="total" name="Total"><variable name="Total" typeRef="number"/>
          <informationRequirement><requiredInput href="#x"/></informationRequirement>
          <informationRequirement><requiredDecision href="urn:b#d"/></informationRequirement>
          <literalExpression><text>A + b.A</text></literalExpression></decision>
      </definitions>
      """

      assert {:ok, model} = DMN.load_xml(xml, imports: %{"urn:b" => imported})
      inputs = %{"A" => Decimal.new(4), "urn:b" => %{"A" => Decimal.new(5)}}
      assert {:ok, %Decimal{coef: ^expected}} = DMN.evaluate(model, "Total", inputs)
    end
  end

  test "missing host components have the same behavior with or without an XML id" do
    for marker <- ["", ~s|id="info"|] do
      model =
        load("""
        <itemDefinition #{marker} name="Info"><itemComponent name="x"><typeRef>number</typeRef></itemComponent></itemDefinition>
        <inputData id="a" name="A"><variable name="A" typeRef="Info"/></inputData>
        <decision id="c" name="Total"><variable name="Total"/><informationRequirement><requiredInput href="#a"/></informationRequirement>
        <literalExpression><text>A</text></literalExpression></decision>
        """)

      assert {:ok, nil} = DMN.evaluate(model, "Total", %{"A" => %{}})
    end
  end
end
