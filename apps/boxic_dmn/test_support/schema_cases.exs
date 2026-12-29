defmodule Boxic.SchemaCases do
  @moduledoc false

  def cases(namespace) do
    for {expected, body} <- bodies() ++ diagram_cases() ++ attributes() do
      xml = """
      <definitions xmlns="#{namespace}" xmlns:m="#{namespace}" name="Model"
        xmlns:d="https://www.omg.org/spec/DMN/20230324/DMNDI/"
        xmlns:c="http://www.omg.org/spec/DMN/20180521/DC/"
        xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
        xmlns:v="urn:vendor" namespace="urn:example">#{body}</definitions>
      """

      {expected, body, xml}
    end
  end

  defp bodies do
    [
      {true, ""},
      {true, ~s(<import name="Shared" namespace="urn:shared" importType="urn:dmn"/>)},
      {false, ~s(<import name="Shared" namespace="urn:shared"/>)},
      {false, ~s(<import name="Shared" namespace="urn:bad%zz" importType="urn:dmn"/>)},
      {true, ~s(<extensionElements><v:a xmlns:v="urn:other" a="x"/></extensionElements>)},
      {true, ~s(<decision name="D"><description>one &amp; two</description></decision>)},
      {false,
       ~s(<decision name="D"><description>a</description><description>b</description></decision>)},
      {false,
       ~s(<decision name="D"><variable name="v"/><description>late</description></decision>)},
      {true,
       ~s(<m:decision name="Decision"><m:literalExpression><text>1</text></m:literalExpression></m:decision>)},
      {true, ~s(<itemDefinition name="X"/>)},
      {true,
       ~s(<itemDefinition name="X"><typeRef>number</typeRef><allowedValues><text>1</text></allowedValues></itemDefinition>)},
      {false,
       ~s(<itemDefinition name="X"><typeRef>number</typeRef><itemComponent name="a"/></itemDefinition>)},
      {false, ~s(<decision name="D"/><itemDefinition name="X"/>)},
      {false, ~s(<decision name="D"><informationRequirement/></decision>)},
      {false,
       ~s(<decision name="D"><informationRequirement><requiredInput href="#x"/><requiredDecision href="#y"/></informationRequirement></decision>)},
      {false, ~s(<decision name="D"><expression/></decision>)},
      {false, ~s(<decision name="D"><literalExpression/><literalExpression/></decision>)},
      {false, ~s(<decision name="D"><decisionTable/></decision>)},
      {true,
       ~s(<decision name="D"><decisionTable hitPolicy="RULE ORDER"><output/><output/></decisionTable></decision>)},
      {false,
       ~s(<decision name="D"><decisionTable hitPolicy="rule order"><output/></decisionTable></decision>)},
      {false, ~s(<decision name="D">content</decision>)},
      {false, ~s(<description><text/></description>)},
      {false, ~s(<description extra="X"/>)},
      {false, ~s(<decision xmlns="urn:other" name="D"/>)},
      {false, ~s(<decision name="D"/><inputData name="x" id="a"/><inputData name="y" id="a"/>)},
      {true, ~s(<extensionElements><v:payload v:flag="ok">text</v:payload></extensionElements>)},
      {false, ~s(<extensionElements><payload xmlns=""/></extensionElements>)},
      {false, ~s(<extensionElements><decision name="D"/></extensionElements>)},
      {false, ~s(<extensionElements><c:Point x="0"/></extensionElements>)},
      {true, ~s(<extensionElements><c:Point x="-.1E2" y="INF"/></extensionElements>)},
      {false, ~s(<extensionElements><c:Point x="zero" y="1"/></extensionElements>)},
      {true, ~s(<itemDefinition name="T" isCollection=" 1 "/>)},
      {false, ~s(<itemDefinition name="T" isCollection="yes"/>)}
    ]
  end

  defp attributes do
    for {expected, attr} <- [
          {true, ~s(id="é_1")},
          {false, ~s(id="1bad")},
          {false, ~s(id="x:y")},
          {true, ~s(v:extra="true")},
          {false, ~s(m:extra="true")},
          {false, ~s(extra="true")},
          {true, ~s(xsi:type="m:tDecision")},
          {false, ~s(xsi:type="m:tNamedElement")},
          {false, ~s(xsi:nil="false")},
          {false, ~s(xsi:nil="true")},
          {true, ~s(xsi:schemaLocation="urn:x https://example.invalid/s.xsd")}
        ],
        do: {expected, ~s(<decision name="D" #{attr}/>)}
  end

  defp diagram_cases do
    for {expected, body} <- [
          {true, ~s(<d:DMNDiagram><d:DMNShape dmnElementRef="m:D"/></d:DMNDiagram>)},
          {false, ~s(<d:DMNDiagram><d:DMNShape dmnElementRef="unbound:D"/></d:DMNDiagram>)},
          {false, ~s(<d:DMNDiagram><d:DMNShape/></d:DMNDiagram>)},
          {false, ~s(<d:DMNDiagram><d:DMNDiagramElement/></d:DMNDiagram>)},
          {true,
           ~s(<d:DMNStyle fontSize="NaN"><d:FillColor red="+255" green="00" blue="1"/></d:DMNStyle>)},
          {false, ~s(<d:DMNStyle><d:FillColor red="256" green="0" blue="1"/></d:DMNStyle>)},
          {false, ~s(<d:DMNStyle><d:FillColor red="2.0" green="0" blue="1"/></d:DMNStyle>)}
        ],
        do: {expected, "<d:DMNDI>#{body}</d:DMNDI>"}
  end
end
