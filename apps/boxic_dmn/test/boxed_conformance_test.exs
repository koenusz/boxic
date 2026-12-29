defmodule Boxic.DMN.BoxedConformanceTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN

  defp model(body, prelude \\ "", requires \\ "") do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" namespace="urn:boxed" name="Boxed">
      #{prelude}
      <decision name="Result" id="r"><variable name="Result"/>#{requires}#{body}</decision>
    </definitions>
    """

    assert :ok = DMN.Document.validate(xml)
    assert {:ok, model} = DMN.load_xml(xml)
    model
  end

  defp literal(value), do: "<literalExpression><text>#{value}</text></literalExpression>"

  defp function(body) do
    """
    <functionDefinition>
      <formalParameter name="x" typeRef="number"/>
      #{body}
    </functionDefinition>
    """
  end

  defp signature_checks do
    literal("""
    [f instance of function&lt;number&gt; -&gt; number,
     f instance of function&lt;number&gt; -&gt; Any,
     f instance of function&lt;string&gt; -&gt; number,
     f instance of function&lt;number&gt; -&gt; boolean,
     f instance of function&lt;number, number&gt; -&gt; number]
    """)
  end

  test "§10.3.2.9.2 checks boxed arity, contravariant parameters and covariant results without running the body" do
    for body <- [
          literal("x / 0"),
          """
          <decisionTable><input><inputExpression><text>x</text></inputExpression></input><output/>
            <rule><inputEntry><text>-</text></inputEntry><outputEntry><text>x / 0</text></outputEntry></rule>
          </decisionTable>
          """,
          "<context><contextEntry><variable name=\"y\"/>#{literal("x / 0")}</contextEntry><contextEntry>#{literal("y")}</contextEntry></context>"
        ] do
      m =
        model("""
        <context><contextEntry><variable name="f"/>#{function(body)}</contextEntry>
          <contextEntry>#{signature_checks()}</contextEntry>
        </context>
        """)

      assert {:ok, [true, true, false, false, false]} =
               DMN.evaluate(m, "Result", %{}, error_mode: :strict)
    end
  end

  test "§10.3.2.9.2 BKM knowledge requirements expose their signature" do
    bkm = """
    <businessKnowledgeModel id="b" name="f"><variable name="f" typeRef="number"/>
      <encapsulatedLogic><formalParameter name="x" typeRef="number"/>#{literal("x / 0")}</encapsulatedLogic>
    </businessKnowledgeModel>
    """

    req = ~s|<knowledgeRequirement><requiredKnowledge href="#b"/></knowledgeRequirement>|

    assert {:ok, [true, true, false, false, false]} =
             DMN.evaluate(model(signature_checks(), bkm, req), "Result", %{}, error_mode: :strict)
  end

  test "§10.4 service functions expose their input decisions and return declaration" do
    prelude = """
    <decision id="in" name="X"><variable name="X" typeRef="number"/>#{literal(99)}</decision>
    <decision id="out" name="Y"><variable name="Y" typeRef="number"/>
      <informationRequirement><requiredDecision href="#in"/></informationRequirement>#{literal("X+1")}
    </decision>
    <decisionService id="s" name="f"><variable name="f"/>
      <outputDecision href="#out"/><inputDecision href="#in"/>
    </decisionService>
    """

    req = ~s|<knowledgeRequirement><requiredKnowledge href="#s"/></knowledgeRequirement>|

    assert {:ok, [true, true, false, false, false]} =
             DMN.evaluate(model(signature_checks(), prelude, req), "Result", %{},
               error_mode: :strict
             )
  end

  test "§10.4 the body determines an undeclared service result when passed to a typed BKM" do
    prelude = """
    <itemDefinition name="Transform"><functionItem outputTypeRef="number">
      <parameters name="x" typeRef="number"/><parameters name="t" typeRef="number"/></functionItem></itemDefinition>
    <inputData id="x" name="X"><variable name="X" typeRef="number"/></inputData>
    <decision id="in" name="Tax"><variable name="Tax" typeRef="number"/>#{literal(99)}</decision>
    <decision id="hidden" name="Amount"><variable name="Amount"/>
      <informationRequirement><requiredInput href="#x"/></informationRequirement>
      <informationRequirement><requiredDecision href="#in"/></informationRequirement>#{literal("X * Tax")}
    </decision>
    <decision id="out" name="Y"><variable name="Y"/>
      <informationRequirement><requiredDecision href="#hidden"/></informationRequirement>#{literal("Amount")}
    </decision>
    <decisionService id="s" name="f"><variable name="f"/>
      <outputDecision href="#out"/><encapsulatedDecision href="#hidden"/><inputDecision href="#in"/><inputData href="#x"/>
    </decisionService>
    <businessKnowledgeModel id="b" name="Apply"><variable name="Apply"/>
      <encapsulatedLogic><formalParameter name="fn" typeRef="Transform"/>#{literal("fn(5,10) * fn(10,10)")}</encapsulatedLogic>
    </businessKnowledgeModel>
    """

    req =
      ~s|<knowledgeRequirement><requiredKnowledge href="#s"/></knowledgeRequirement><knowledgeRequirement><requiredKnowledge href="#b"/></knowledgeRequirement>|

    assert {:ok, result} =
             DMN.evaluate(model(literal("Apply(f)"), prelude, req), "Result", %{},
               error_mode: :strict
             )

    assert Decimal.equal?(result, 5000)
  end

  test "§10.3.1.4 qualified knowledge and binding names compare by token sequence" do
    ns = "https://www.omg.org/spec/DMN/20240513/MODEL/"

    foreign = """
    <definitions xmlns="#{ns}" name="Rates" namespace="urn:rates">
      <businessKnowledgeModel name="Rate" id="f"><variable name="Rate"/>
        <encapsulatedLogic><formalParameter name="Base Amount"/>#{literal("Base Amount")}</encapsulatedLogic>
      </businessKnowledgeModel>
    </definitions>
    """

    opts = [imports: %{"urn:rates" => foreign}]

    for name <- ["other.Rate", "other . Rate"], key <- ["Base Amount", "Base   Amount"] do
      xml = """
      <definitions xmlns="#{ns}" name="Main" namespace="urn:main">
        <import name="other" namespace="urn:rates" importType="#{ns}"/>
        <decision name="Result" id="d"><variable name="Result"/>
          <knowledgeRequirement><requiredKnowledge href="urn:rates#f"/></knowledgeRequirement>
          <invocation>#{literal(name)}
            <binding><parameter name="#{key}"/>#{literal(4)}</binding>
          </invocation>
        </decision>
      </definitions>
      """

      assert :ok = DMN.Document.validate(xml, opts)
      assert {:ok, m} = DMN.load_xml(xml, opts)
      assert {:ok, %Decimal{coef: 4}} = DMN.evaluate(m, "Result", %{}, error_mode: :strict)
      assert {:ok, %Decimal{coef: 4}} = DMN.evaluate_bkm(m, name, %{key => Decimal.new(4)})
    end
  end

  test "§10.3.1.4 dynamic named calls use the declared spelling when binding the body" do
    expr = """
    <context>
      <contextEntry><variable name="f"/>
        <functionDefinition><formalParameter name="Base   Amount"/>#{literal("Base Amount")}</functionDefinition>
      </contextEntry>
      <contextEntry>#{literal("f(Base Amount:4)")}</contextEntry>
    </context>
    """

    assert {:ok, %Decimal{coef: 4}} =
             DMN.evaluate(model(expr), "Result", %{}, error_mode: :strict)
  end

  test "§10.3.1.4 multi-word temporal primitives use the same tokens in type references" do
    for {type, text} <- [
          {"date   and time", ~s|@"2025-01-02T03:04:05"|},
          {"days and   time duration", ~s|@"P1D"|},
          {"years  and months duration", ~s|@"P1Y"|}
        ] do
      expr = """
      <context><contextEntry><variable name="v" typeRef="#{type}"/>#{literal(text)}</contextEntry>
        <contextEntry>#{literal("v instance of Temporal")}</contextEntry>
      </context>
      """

      m =
        model(
          expr,
          ~s|<itemDefinition name="Temporal"><typeRef>#{type}</typeRef></itemDefinition>|
        )

      assert {:ok, true} = DMN.evaluate(m, "Result", %{}, error_mode: :strict)
    end
  end

  test "§10.3.2.10 COLLECT SUM can never return decimal infinity" do
    m =
      model("""
      <decisionTable hitPolicy="COLLECT" aggregation="SUM">
        <output/>
        <rule><outputEntry><text>9e6144</text></outputEntry></rule>
        <rule><outputEntry><text>9e6144</text></outputEntry></rule>
      </decisionTable>
      """)

    assert {:ok, nil} = DMN.evaluate(m, "Result", %{}, on_diagnostic: &send(self(), &1))
    assert_received %{operation: :decision_table, code: :evaluation_error}
  end

  test "Table 82 observes declared context, relation and output order independently of evaluation order" do
    for {source, reference} <- [
          {"""
           <context>
             <contextEntry><variable name="z"/>#{literal("a+1")}</contextEntry>
             <contextEntry><variable name="a"/>#{literal("1")}</contextEntry>
           </context>
           """, "source"},
          {~s|<relation><column name="z"/><column name="a"/><row>#{literal("a+1")}#{literal(1)}</row></relation>|,
           "source[1]"},
          {"""
           <decisionTable><output name="z"/><output name="a"/>
             <rule><outputEntry><text>a+1</text></outputEntry><outputEntry><text>1</text></outputEntry></rule>
           </decisionTable>
           """, "source"}
        ] do
      m =
        model("""
        <context><contextEntry><variable name="source"/>#{source}</contextEntry>
          <contextEntry>#{literal("get entries(#{reference}).key")}</contextEntry>
        </context>
        """)

      assert {:ok, ["z", "a"]} = DMN.evaluate(m, "Result", %{}, error_mode: :strict)
    end
  end
end
