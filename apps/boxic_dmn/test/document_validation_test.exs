defmodule Boxic.DMN.DocumentValidationTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN
  alias Boxic.DMN.{Document, View}
  @model "https://www.omg.org/spec/DMN/20240513/MODEL/"
  defp doc(body, ns \\ "urn:m"),
    do: ~s|<definitions xmlns="#{@model}" name="Model" namespace="#{ns}">#{body}</definitions>|

  defp decision(body),
    do: ~s|<decision id="d" name="D"><variable name="D" typeRef="number"/>#{body}</decision>|

  defp literal(value), do: "<literalExpression><text>#{value}</text></literalExpression>"

  defp errors(xml) do
    assert {:ok, tree} = Document.read(xml)
    assert {:error, issues} = Document.validate(tree)
    assert {:error, ^issues} = Document.validate(xml)

    for issue <- issues do
      assert issue.category == :dmn_model
      assert is_binary(issue.clause) and issue.clause != ""
      assert ["urn:m" | _] = issue.path
      assert is_map(DMN.Diagnostic.to_map(issue))
      issue.code
    end
  end

  test "incomplete documents remain editable with validation of completion as a separate step" do
    xml = doc(~s|<decisionService name="Service"/>|)
    assert {:ok, _} = View.html(xml)
    assert errors(xml) == [:missing_variable, :missing_service_output, :missing_service_boundary]

    service =
      ~s|<decisionService id="s" name="Service"><variable name="Service"/></decisionService>|

    assert {:error, [%{code: :missing_service_output}]} =
             DMN.load_xml(doc(decision(literal(1)) <> service))

    assert [:invocable_name_mismatch] =
             errors(
               doc("""
                 <decision name="Inner" id="i"><variable name="Inner"/></decision>
                 #{decision(literal(1))}
                 <decisionService name="Service"><variable name="Wrong"/>
                   <outputDecision href="#d"/><encapsulatedDecision href="#i"/>
                 </decisionService>
               """)
             )
  end

  test "Table 2 distinguishes authority sources and rejects dangling business references" do
    xml =
      doc("""
      <inputData id="x" name="X"><variable name="X"/></inputData>
      <knowledgeSource id="p" name="Policy" locationURI="urn:policy">
        <authorityRequirement><requiredInput href="#x"/></authorityRequirement>
        <owner href="#team"/>
      </knowledgeSource>
      <decision id="d" name="D"><variable name="D"/>
        <authorityRequirement><requiredAuthority href="#p"/></authorityRequirement>
        <impactedPerformanceIndicator href="#kpi"/><decisionOwner href="#team"/>
      </decision>
      <elementCollection name="Model parts"><drgElement href="#d"/></elementCollection>
      <organizationUnit id="team" name="Team"><decisionOwned href="#d"/></organizationUnit>
      <performanceIndicator id="kpi" name="Quality"><impactingDecision href="#d"/></performanceIndicator>
      """)

    assert :ok = Document.validate(xml)
    assert [:wrong_reference_kind] = errors(String.replace(xml, ~s|href="#p"|, ~s|href="#x"|))

    assert [:invalid_authority_source] =
             errors(
               String.replace(xml, ~s|requiredAuthority href="#p"|, ~s|requiredInput href="#x"|)
             )

    assert [:unresolved_reference] = errors(String.replace(xml, "#kpi", "#unknown"))
    assert :ok = Document.validate(String.replace(xml, "urn:policy", ""))
    assert [:invalid_uri] = errors(String.replace(xml, "urn:policy", "bad URI"))
  end

  test "import resolution is explicit, scoped and checks cycles across documents" do
    make = fn ns, other ->
      doc(
        """
        <import name="other" namespace="#{other}" importType="#{@model}"/>
        #{decision(~s|<informationRequirement><requiredDecision href="#{other}#d"/></informationRequirement>|)}
        """,
        ns
      )
    end

    a = make.("urn:m", "urn:b")
    b = doc(decision(literal(1)), "urn:b")
    assert [:unresolved_reference] = errors(a)
    assert :ok = Document.validate(a, imports: %{"urn:b" => b})

    assert {:error, :invalid_import_namespace} =
             Document.validate(a, imports: %{"urn:wrong" => b})

    assert {:error, [%{code: :cyclic_requirement}]} =
             Document.validate(a, imports: %{"urn:b" => make.("urn:b", "urn:m")})

    assert [:undeclared_import] = errors(String.replace(a, "urn:b#d", "urn:z#d"))
  end

  test "declarations and unary tests preserve distinctions absent from the XSD" do
    xml =
      doc("""
      <itemDefinition name="Empty"/>
      <itemDefinition name="N"><typeRef>feel:number</typeRef><allowedValues typeRef="number"><text>1,2</text></allowedValues></itemDefinition>
      <itemDefinition name="Fn"><functionItem><parameters name="x"/><parameters name="x"/></functionItem></itemDefinition>
      #{decision(~s|<literalExpression typeRef="string"><text>"1"</text></literalExpression>|)}
      """)

    assert errors(xml) == [
             :invalid_item_definition,
             :prefixed_builtin_type,
             :unary_test_type_ref,
             :invalid_local_names,
             :decision_type_mismatch
           ]
  end

  test "boxed BKM binding completeness is separate from textual named calls" do
    bkm = """
    <businessKnowledgeModel name="F" id="f"><variable name="F"/>
      <encapsulatedLogic><formalParameter name="x"/>#{literal("x")}</encapsulatedLogic>
    </businessKnowledgeModel>
    """

    required = ~s|<knowledgeRequirement><requiredKnowledge href="#f"/></knowledgeRequirement>|
    binding = ~s|<binding><parameter name="x"/>#{literal(3)}</binding>|
    invocation = "<invocation>#{literal("F")}#{binding}</invocation>"
    xml = doc(bkm <> decision(required <> invocation))
    assert :ok = Document.validate(xml)
    assert [:missing_knowledge_requirement] = errors(String.replace(xml, required, ""))
    assert [:binding_mismatch] = errors(String.replace(xml, binding, ""))
    assert [:invalid_local_names] = errors(String.replace(xml, binding, binding <> binding))
    assert [:missing_binding_formula] = errors(String.replace(xml, literal(3), ""))
  end

  test "table constraints apply inside nested logic including the execution-only OUTPUT ORDER restriction" do
    xml =
      doc(
        decision("""
          <list>
            <decisionTable><output name="not allowed" typeRef="number"/></decisionTable>
            <decisionTable hitPolicy="OUTPUT ORDER" aggregation="SUM">
              <output name="one"/><output name="two"/>
              <rule><outputEntry><text>1</text></outputEntry></rule>
            </decisionTable>
          </list>
        """)
      )

    assert errors(xml) == [
             :single_output_attribute,
             :single_output_attribute,
             :missing_rules,
             :invalid_aggregation,
             :compound_output_order,
             :missing_output_priorities,
             :rule_width
           ]
  end

  test "knowledge requirements on a BKM follow its encapsulated logic during export" do
    xml =
      doc("""
        <businessKnowledgeModel name="F" id="f"><variable name="F"/>
          <encapsulatedLogic>#{literal(1)}</encapsulatedLogic>
        </businessKnowledgeModel>
        <businessKnowledgeModel name="G" id="g"><variable name="G"/>
          <encapsulatedLogic>#{literal("F()")}</encapsulatedLogic>
          <knowledgeRequirement><requiredKnowledge href="#f"/></knowledgeRequirement>
        </businessKnowledgeModel>
      """)

    assert {:ok, m} = DMN.load_xml(xml)
    assert {:ok, saved} = DMN.encode_xml(m)
    assert :ok = Document.validate(saved)
    assert {:ok, copy} = DMN.load_xml(saved)
    assert {:ok, one} = DMN.evaluate_bkm(copy, "G", [])
    assert Decimal.equal?(one, 1)
  end

  test "Table 8 checks both association endpoints, including nested DMNElements" do
    xml =
      doc("""
        #{decision(~s|<literalExpression id="expr"><text>2</text></literalExpression>|)}
        <textAnnotation id="note"><text>Result</text></textAnnotation>
        <association><sourceRef href="#expr"/><targetRef href="#note"/></association>
      """)

    assert :ok = Document.validate(xml)
    assert [:unresolved_reference] = errors(String.replace(xml, "#expr", "#missing"))
    assert [:unresolved_reference] = errors(String.replace(xml, "#note", "#missing"))
    assert [:undeclared_import] = errors(String.replace(xml, "#note", "urn:other#note"))
  end

  test "§8.3.2 requires the annotation clause to have a name" do
    xml =
      doc(
        decision("""
          <decisionTable><output/><annotation name="Basis"/>
            <rule><outputEntry><text>2</text></outputEntry><annotationEntry><text>OK</text></annotationEntry></rule>
          </decisionTable>
        """)
      )

    assert :ok = Document.validate(xml)
    assert [:missing_annotation_name] = errors(String.replace(xml, ~s|name="Basis"|, ""))
    assert [:missing_annotation_name] = errors(String.replace(xml, "Basis", "  "))
  end

  test "§7.3.3 checks type references in their declaration scope" do
    item = ~s|<itemDefinition name="X"><typeRef>other.Amount</typeRef></itemDefinition>|

    imported =
      doc(
        ~s|<itemDefinition name="Amount"><typeRef>number</typeRef></itemDefinition>|,
        "urn:other"
      )

    imports = %{"urn:other" => imported}
    declaration = ~s|<import name="other" namespace="urn:other" importType="#{@model}"/>|
    xml = doc(declaration <> item <> String.replace(decision(literal(2)), "number", "X"))
    assert :ok = Document.validate(xml, imports: imports)
    assert [:unresolved_type] = errors(doc(item))
    assert [:unresolved_type] = errors(xml)

    assert {:error, [%{code: :unresolved_type}]} =
             Document.validate(String.replace(xml, "other.Amount", "other.Missing"),
               imports: imports
             )

    collision =
      xml
      |> String.replace(~s|name="other"|, ~s|name="X"|)
      |> String.replace("other.Amount", "X.Amount")

    assert {:error, [%{code: :import_name_collision}]} =
             Document.validate(collision, imports: imports)

    unqualified =
      xml
      |> String.replace(~s|name="other"|, ~s|name=""|)
      |> String.replace("other.Amount", "Amount")

    assert :ok = Document.validate(unqualified, imports: imports)
  end

  test "foreign type systems are opaque only within their declared scope" do
    external =
      ~s|<import name="other" namespace="urn:external" importType="http://www.w3.org/2001/XMLSchema"/>|

    item = ~s|<itemDefinition name="X"><typeRef>other.Amount</typeRef></itemDefinition>|

    custom =
      String.replace(item, "<itemDefinition", ~s|<itemDefinition typeLanguage="urn:custom"|)

    assert :ok = Document.validate(doc(custom))
    assert :ok = Document.validate(doc(external <> item))
    assert [:unresolved_type] = errors(doc(String.replace(external, "other", "") <> item))

    assert [:unresolved_type] =
             errors(doc(String.replace(decision(literal(1)), "number", "Missing")))
  end

  test "§7.1 FEEL variable names and §10.3.1.4 scope equality compare token sequences" do
    input = ~s|<inputData name="Base Amount"><variable name="Base   Amount"/></inputData>|
    assert :ok = Document.validate(doc(input))

    assert [:variable_name_mismatch] =
             errors(doc(String.replace(input, "Base   Amount", "Other")))

    assert [:variable_name_mismatch] =
             errors(
               doc(
                 String.replace(
                   decision(literal(1)),
                   ~s|variable name="D"|,
                   ~s|variable name="Other"|
                 )
               )
             )

    duplicate = ~s|<decision name="Base Amount"><variable name="Base Amount"/></decision>|
    assert [:invalid_local_names] = errors(doc(input <> duplicate))
  end

  test "§10.3.1.6 matches qualified imported types as FEEL token sequences" do
    types =
      doc(
        ~s|<itemDefinition name="Net Amount"><typeRef>number</typeRef></itemDefinition>|,
        "urn:prices"
      )

    xml =
      doc("""
        <import name="Price Book" namespace="urn:prices" importType="#{@model}"/>
        <decision id="d" name="D"><variable name="D" typeRef="Price Book.Net Amount"/>
          <literalExpression typeRef="Price  Book . Net  Amount"><text>1</text></literalExpression>
        </decision>
      """)

    assert :ok = Document.validate(xml, imports: %{"urn:prices" => types})

    assert :ok =
             Document.validate(
               doc(
                 ~s|<itemDefinition name="Instant"><typeRef>date   and time</typeRef></itemDefinition>|
               )
             )
  end

  test "§6.3.6.3 text annotations require a MIME type and allow quoted parameters" do
    for format <- [
          "text/plain",
          "text/html; charset=UTF-8",
          "application/vnd.test+xml; param=&quot;x;y&quot;"
        ] do
      assert :ok =
               Document.validate(
                 doc(~s|<textAnnotation textFormat="#{format}"><text>OK</text></textAnnotation>|)
               )
    end

    for format <- ["", "not a MIME type", "/xml", "text/", "text/plain; charset"] do
      assert [:invalid_text_format] =
               errors(
                 doc(~s|<textAnnotation textFormat="#{format}"><text>OK</text></textAnnotation>|)
               )
    end
  end

  test "§7.3.6 applies knowledge requirements and exact bindings to imported BKMs" do
    bkm =
      doc(
        """
          <businessKnowledgeModel name="Rate" id="f"><variable name="Rate"/>
            <encapsulatedLogic><formalParameter name="Base Amount"/>#{literal("Base Amount")}</encapsulatedLogic>
          </businessKnowledgeModel>
        """,
        "urn:rates"
      )

    opts = [imports: %{"urn:rates" => bkm}]

    link =
      ~s|<knowledgeRequirement><requiredKnowledge href="urn:rates#f"/></knowledgeRequirement>|

    invoke = """
      <invocation>#{literal("other . Rate")}
        <binding><parameter name="Base   Amount"/>#{literal(4)}</binding>
      </invocation>
    """

    xml =
      doc(
        ~s|<import name="other" namespace="urn:rates" importType="#{@model}"/>| <>
          decision(link <> invoke)
      )

    assert :ok = Document.validate(xml, opts)

    assert {:error, [%{code: :missing_knowledge_requirement}]} =
             Document.validate(String.replace(xml, link, ""), opts)

    assert {:error, [%{code: :binding_mismatch}]} =
             Document.validate(String.replace(xml, "Base   Amount", "Wrong"), opts)
  end
end
