defmodule Boxic.DMN.ViewTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN.{Document, View}
  @ns "https://www.omg.org/spec/DMN/20240513/MODEL/"
  defp doc(body),
    do: ~s|<definitions xmlns="#{@ns}" name="Risk" namespace="urn:model">#{body}</definitions>|

  test "escaped labels, local references, partial diagrams and service membership" do
    xml =
      doc("""
      <inputData id="x" name="Age"/>
      <knowledgeSource id="p" name="Policy"/>
      <businessKnowledgeModel id="b" name="Score"/>
      <decision id="d" name="Risk">
        <informationRequirement><requiredInput href="#x"/></informationRequirement>
        <knowledgeRequirement><requiredKnowledge href="#b"/></knowledgeRequirement>
        <authorityRequirement><requiredAuthority href="#p"/></authorityRequirement>
        <literalExpression><text>Score(Age)</text></literalExpression>
      </decision>
      <decision id="r" name="Result"/>
      <decisionService id="s" name="Decide">
        <outputDecision href="#r"/><encapsulatedDecision href="#d"/>
      </decisionService>
      <decision name="Report">
        <knowledgeRequirement><requiredKnowledge href="#s"/></knowledgeRequirement>
      </decision>
      <dmndi:DMNDI xmlns:dmndi="https://www.omg.org/spec/DMN/20230324/DMNDI/">
        <dmndi:DMNDiagram>
          <dmndi:DMNShape dmnElementRef="x">
            <dmndi:DMNLabel><dmndi:Text>&lt;script&gt;Years</dmndi:Text></dmndi:DMNLabel>
          </dmndi:DMNShape>
        </dmndi:DMNDiagram>
      </dmndi:DMNDI>
      """)

    assert {:ok, page} = View.html(xml)
    assert page =~ "<span>&lt;script&gt;Years</span>"
    refute page =~ "<script>"
    for kind <- ~w(Information Knowledge Authority), do: assert(page =~ "#{kind} requirement")
    assert page =~ ~s|class="shape decisionService"|
    assert page =~ ~r|<figure class=service>.*?Result.*?<hr>.*?Risk</span>|
    assert page =~ "<code>Score(Age)</code>"
    assert {:ok, root} = Document.read(xml)
    assert {:ok, ^page} = View.html(root)
  end

  test "tables show rules, defaults, annotations and compound outputs" do
    xml =
      doc("""
      <decision name="Price"><decisionTable hitPolicy="FIRST">
        <input><inputExpression><text>Age</text></inputExpression></input>
        <output name="Rate"><outputValues><text>1, 2</text></outputValues><defaultOutputEntry><text>2</text></defaultOutputEntry></output>
        <output name="Code"/>
        <annotation name="Basis"/>
        <rule><inputEntry><text>&lt;18</text></inputEntry><outputEntry><text>1</text></outputEntry>
        <outputEntry><text>"A"</text></outputEntry><annotationEntry><text>Reduced</text></annotationEntry></rule>
      </decisionTable></decision>
      """)

    assert {:ok, page} = View.html(xml)
    assert page =~ "<th>F</th><th class=in>Age</th><th class=out>Rate<small>1, <u>2</u></small>"
    assert page =~ "<th class=out>Code</th><th class=note>Basis</th>"
    assert page =~ "<th>1</th><td class=in><code>&lt;18</code>"
    assert page =~ "<td class=note><code>Reduced</code>"
  end

  test "associations preserve their direction and annotation content" do
    xml =
      doc("""
      <decision name="Decision" id="d"/>
      <textAnnotation id="a"><text>Check &amp; verify</text></textAnnotation>
      <association associationDirection="Both"><sourceRef href="#d"/><targetRef href="#a"/></association>
      """)

    assert {:ok, page} = View.html(xml)
    assert page =~ "Association Both"
    assert page =~ "Check &amp; verify"
    assert page =~ "M10 13 L1 20"
    assert page =~ "M90 13 L99 20"
  end

  test "schema errors and foreign references are explicit" do
    assert {:error, _} = View.html("<definitions/>")

    xml =
      doc(
        ~s|<inputData name="Local" id="x"/><decision name="R"><informationRequirement><requiredInput href="urn:foreign#x"/></informationRequirement></decision>|
      )

    assert {:ok, page} = View.html(xml)
    assert page =~ "Unresolved Information requirement"
    refute page =~ "<figure class=edge>"
  end
end
