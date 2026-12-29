defmodule Boxic.DMN.ViewTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN.{Document, View}
  @ns "https://www.omg.org/spec/DMN/20240513/MODEL/"
  defp doc(body),
    do: ~s|<definitions xmlns="#{@ns}" name="Risk" namespace="urn:model">#{body}</definitions>|

  test "the view omits the properties panel and raw model metadata" do
    xml = doc("<description>Internal model notes</description>")
    assert {:ok, page} = View.html(xml)
    assert page =~ "<h1>Risk</h1>"
    refute page =~ "<details"
    refute page =~ "Internal model notes"
    assert {:ok, tree} = Document.read(xml)
    assert {:ok, rendered} = Document.render(tree)
    assert rendered =~ "Internal model notes"
  end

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
    assert page =~ ~r|<figure class=service>.*?Result.*?<hr>.*?>Risk</a></span>|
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
    assert page =~ "<th rowspan=2>F</th><th class=in>Age</th><th class=out>Rate</th>"
    assert page =~ "<th class=out>Code</th><th class=note rowspan=2>Basis</th>"

    assert page =~
             "<tr><td class=in></td><td class=out><small>1, <u>2</u></small></td><td class=out></td></tr>"

    assert page =~ "<th>1</th><td class=in><code>&lt;18</code>"
    assert page =~ "<td class=note><code>Reduced</code>"
  end

  test "§8.2.12 underlines an indented default inside its list of output values" do
    xml =
      doc("""
        <decision name="Score"><variable name="Score"/>
          <decisionTable>
            <input><inputExpression><text>2</text></inputExpression></input>
            <output><outputValues><text>"A,B", "C"</text></outputValues>
              <defaultOutputEntry><text>
                "A,B"
              </text></defaultOutputEntry>
            </output>
            <rule><inputEntry><text>1</text></inputEntry><outputEntry><text>"C"</text></outputEntry></rule>
          </decisionTable>
        </decision>
      """)

    assert :ok = Document.validate(xml)
    assert {:ok, page} = View.html(xml)
    assert page =~ ~s(<small><u>"A,B"</u>, "C"</small>)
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
    assert page =~ ~s|<div class="shape decision"><span>R</span>|
    refute page =~ "<figure class=edge>"
  end

  test "shape links use the original logic name, local references and escaped edge labels" do
    xml =
      doc("""
      <inputData id="x" name="Original"/>
      <decision id="d" name="Amount">
        <informationRequirement id="link"><requiredInput href="#x"/></informationRequirement>
        <literalExpression><text>Original</text></literalExpression>
      </decision>
      <textAnnotation id="a"><text>Note</text></textAnnotation>
      <association id="assoc"><sourceRef href="#d"/><targetRef href="#a"/></association>
      <dmndi:DMNDI xmlns:dmndi="https://www.omg.org/spec/DMN/20230324/DMNDI/" xmlns:model="urn:model">
        <dmndi:DMNDiagram>
          <dmndi:DMNShape dmnElementRef="model:d">
            <dmndi:DMNLabel><dmndi:Text>Price</dmndi:Text></dmndi:DMNLabel>
          </dmndi:DMNShape>
          <dmndi:DMNShape dmnElementRef="model:x" xmlns:model="urn:other">
            <dmndi:DMNLabel><dmndi:Text>Foreign</dmndi:Text></dmndi:DMNLabel>
          </dmndi:DMNShape>
          <dmndi:DMNEdge dmnElementRef="model:link">
            <dmndi:DMNLabel><dmndi:Text>&lt;input&gt; &amp; tax</dmndi:Text></dmndi:DMNLabel>
          </dmndi:DMNEdge>
          <dmndi:DMNEdge dmnElementRef="assoc">
            <dmndi:DMNLabel><dmndi:Text>Explains</dmndi:Text></dmndi:DMNLabel>
          </dmndi:DMNEdge>
        </dmndi:DMNDiagram>
      </dmndi:DMNDI>
      """)

    assert {:ok, page} = View.html(xml)
    assert page =~ "<span>Original</span>"
    assert page =~ "<a href=#logic-2>Price</a>"
    assert page =~ "<div class=title id=logic-2>Amount</div>"
    assert page =~ "<figcaption>&lt;input&gt; &amp; tax</figcaption>"
    assert page =~ "<figcaption>Explains</figcaption>"
  end

  test "a service partitions members by identity across equivalent local reference forms" do
    xml =
      doc("""
      <decision id="out" name="Result"/>
      <decisionService name="Calculate">
        <outputDecision href="#out"/>
        <encapsulatedDecision href="urn:model#out"/>
      </decisionService>
      """)

    assert {:ok, page} = View.html(xml)
    assert page =~ "<figure class=service>"
    refute page =~ "<hr>"
  end

  test "collect symbols, input domains and consecutive rule numbers use their own cells" do
    for {op, symbol} <- [{"SUM", "+"}, {"MIN", "&lt;"}, {"MAX", "&gt;"}, {"COUNT", "#"}] do
      xml =
        doc("""
        <decision name="Score"><decisionTable hitPolicy="COLLECT" aggregation="#{op}" outputLabel="Points">
          <input><inputExpression><text>Age</text></inputExpression><inputValues><text>&gt;0</text></inputValues></input>
          <output/>
          <rule><inputEntry><text>-</text></inputEntry><outputEntry><text>1</text></outputEntry></rule>
          <rule><inputEntry><text>18</text></inputEntry><outputEntry><text>2</text></outputEntry></rule>
        </decisionTable></decision>
        """)

      assert {:ok, page} = View.html(xml)
      assert page =~ "<th rowspan=2>C#{symbol}</th><th class=in>Age</th><th class=out>Points</th>"
      assert page =~ "<tr><td class=in><small>&gt;0</small></td><td class=out></td></tr>"
      assert page =~ "<tr><th>1</th><td class=in><code>-</code>"
      assert page =~ "<tr><th>2</th><td class=in><code>18</code>"
    end
  end

  test "boxed functions use the kind initial and filters enclose the predicate in its own row" do
    for kind <- ~w(FEEL Java PMML ONNX) do
      xml =
        doc("""
        <businessKnowledgeModel name="Select">
          <encapsulatedLogic kind="#{kind}"><formalParameter name="xs"/>
            <filter>
              <in><list><literalExpression><text>1</text></literalExpression><literalExpression><text>2</text></literalExpression></list></in>
              <match><literalExpression><text>item &gt; 1</text></literalExpression></match>
            </filter>
          </encapsulatedLogic>
        </businessKnowledgeModel>
        """)

      assert {:ok, page} = View.html(xml)

      assert page =~
               "<table class=function><tbody><tr><th>#{String.first(kind)}</th><td>(xs)</td></tr>"

      assert page =~ "<table class=filter><tbody><tr><td colspan=3><table class=items>"
      assert page =~ "<tr><th>[</th><td><code>item &gt; 1</code></td><th>]</th></tr>"
    end
  end

  test "XML 1.0 names containing a middle dot round-trip through the editor and renderer" do
    xml = """
    <d·m:definitions xmlns:d·m="https://www.omg.org/spec/DMN/20240513/MODEL/" namespace="urn:test" name="Audit">
      <d·m:decision name="Rating"><d·m:variable name="Rating"/></d·m:decision>
    </d·m:definitions>
    """

    assert {:ok, tree} = Boxic.DMN.Document.read(xml)
    assert {:ok, emitted} = Boxic.DMN.Document.render(tree)
    assert {:ok, ^tree} = Boxic.DMN.Document.read(emitted)
    assert {:ok, page} = Boxic.DMN.View.html(xml)
    assert page =~ "<span>Rating</span>"
  end

  test "§6.2.5 displays imported service members in the right partition under colliding IDs" do
    foreign = """
    <definitions xmlns="#{@ns}" name="Foreign" namespace="urn:prices">
      <decision id="d" name="Price"><variable name="Price"/><literalExpression><text>1</text></literalExpression></decision>
    </definitions>
    """

    declaration = ~s|<import namespace="urn:prices" name="Partner" importType="#{@ns}"/>|

    xml =
      doc("""
      #{declaration}
      <decision id="d" name="Internal"><variable name="Internal"/>
        <informationRequirement><requiredDecision href="urn:prices#d"/></informationRequirement>
        <literalExpression><text>Partner.Price</text></literalExpression>
      </decision>
      <decisionService name="Service"><variable name="Service"/>
        <outputDecision href="urn:prices#d"/>
        <encapsulatedDecision href="urn:prices#d"/>
        <encapsulatedDecision href="#d"/>
      </decisionService>
      <dmndi:DMNDI xmlns:dmndi="https://www.omg.org/spec/DMN/20230324/DMNDI/" xmlns:partner="urn:prices">
        <dmndi:DMNDiagram>
          <dmndi:DMNShape dmnElementRef="partner:d">
            <dmndi:DMNLabel><dmndi:Text>Price &amp; tax</dmndi:Text></dmndi:DMNLabel>
          </dmndi:DMNShape>
          <dmndi:DMNShape dmnElementRef="d">
            <dmndi:DMNLabel><dmndi:Text>Local</dmndi:Text></dmndi:DMNLabel>
          </dmndi:DMNShape>
        </dmndi:DMNDiagram>
      </dmndi:DMNDI>
      """)

    imports = %{"urn:prices" => foreign}
    assert :ok = Document.validate(xml, imports: imports)
    assert {:ok, page} = View.html(xml, imports: imports)

    assert page =~
             ~r|<figure class=service>.*?<span>Price &amp; tax</span>.*?<hr>.*?<a href=#logic-2>Local</a>|

    assert page =~
             ~r|<figure class=edge>.*?<span>Price &amp; tax</span>.*?Information requirement.*?Local|

    refute page =~ "Unresolved"
    assert {:ok, tree} = Document.read(foreign)
    assert {:ok, ^page} = View.html(xml, imports: %{"urn:prices" => tree})
    assert {:error, :invalid_import_namespace} = View.html(xml, imports: %{"urn:other" => tree})
    assert {:ok, unlinked} = View.html(String.replace(xml, declaration, ""), imports: imports)
    assert unlinked =~ "Unresolved decision urn:prices#d"
  end
end
