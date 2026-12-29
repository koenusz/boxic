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

  test "the numeric time constructor converts seconds to integers starting in 1.6" do
    xml = doc("urn:seconds", decision("Result", "time(12,59,1.3).second"))

    for {version, expected} <- [{"20230324", "1.3"}, {"20240513", "1"}] do
      assert {:ok, model} = DMN.load_xml(String.replace(xml, "20240513", version))
      assert {:ok, result} = DMN.evaluate(model, "Result")
      assert Decimal.equal?(result, Decimal.new(expected))
    end
  end

  test "binding a FEEL string does not implicitly invoke a constructor" do
    types = """
    <itemDefinition name="Amount"><typeRef>number</typeRef></itemDefinition>
    <itemDefinition name="Invoice"><itemComponent name="amount"><typeRef>Amount</typeRef></itemComponent></itemDefinition>
    """

    for {type, text} <- [
          {"number", ~s|"123"|},
          {"boolean", ~s|"true"|},
          {"Amount", ~s|["123"]|},
          {"Invoice", ~s|{amount:"123"}|}
        ] do
      body = types <> decision("Result", text, "", ~s|typeRef="#{type}"|)
      assert {:ok, m} = DMN.load_xml(doc("urn:binding", body))
      assert {:ok, nil} = DMN.evaluate(m, "Result")
    end

    body = decision("Result", ~s|number("123")|, "", ~s|typeRef="number"|)
    assert {:ok, m} = DMN.load_xml(doc("urn:binding", body))
    assert {:ok, value} = DMN.evaluate(m, "Result")
    assert Decimal.equal?(value, 123)
  end

  test "boxed contexts order dependencies through nested lists and reject cycles" do
    for next <- ["41", "first[1]"] do
      body = """
      <decision id="Result" name="Result"><variable name="Result"/><context>
        <contextEntry><variable name="first"/><list><literalExpression><text>later value + 1</text></literalExpression></list></contextEntry>
        <contextEntry><variable name="later value"/><literalExpression><text>#{next}</text></literalExpression></contextEntry>
        <contextEntry><literalExpression><text>first[1]</text></literalExpression></contextEntry>
      </context></decision>
      """

      assert {:ok, m} = DMN.load_xml(doc("urn:order", body))
      assert {:ok, value} = DMN.evaluate(m, "Result")
      if next == "41", do: assert(Decimal.equal?(value, 42)), else: assert(is_nil(value))
    end
  end

  defp requires(id),
    do: ~s|<informationRequirement><requiredDecision href="#{id}"/></informationRequirement>|

  test "a misspelled strict option cannot silently select lenient evaluation" do
    assert {:ok, m} = DMN.load_xml(doc("urn:self", decision("result", "1/0")))
    assert {:error, {:invalid_options, _}} = DMN.evaluate(m, "result", %{}, error_mod: :strict)

    assert {:error, %{code: :invalid_option}} =
             Boxic.FEEL.evaluate("1/0", %{}, error_mod: :strict)
  end

  test "only self references can resolve a qualified fragment locally" do
    model = fn ns ->
      doc(
        "urn:self",
        decision("source", "42") <> decision("result", "source", requires(ns <> "#source"))
      )
    end

    assert {:ok, m} = DMN.load_xml(model.("urn:self"))
    assert {:ok, value} = DMN.evaluate(m, "result", %{})
    assert Decimal.equal?(value, 42)
    assert {:error, [%{code: :unresolved_reference}]} = DMN.load_xml(model.("urn:other"))
  end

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

  test "FIRST evaluates only the selected output even when another rule matches" do
    xml =
      doc("urn:a", """
        <decision name="Decision" id="d"><variable name="Decision"/>
          <decisionTable hitPolicy="FIRST">
            <input><inputExpression><text>1</text></inputExpression></input><output/>
            <rule><inputEntry><text>-</text></inputEntry><outputEntry><text>7</text></outputEntry></rule>
            <rule><inputEntry><text>-</text></inputEntry><outputEntry><text>1/0</text></outputEntry></rule>
          </decisionTable>
        </decision>
      """)

    assert {:ok, m} = DMN.load_xml(xml)

    assert {:ok, Decimal.new(7)} ==
             DMN.evaluate(m, "Decision", %{},
               error_mode: :strict,
               on_diagnostic: fn _ -> flunk("ran unselected output") end
             )
  end

  test "nested boxed expressions across lists, relation cells and invocation bindings survive export" do
    xml =
      doc("urn:a", """
      <decision id="d" name="Result"><variable name="Result"/><list>
        <relation><column name="values"/><row><list><literalExpression><text>1</text></literalExpression></list></row></relation>
        <invocation>
          <functionDefinition><formalParameter name="x"/><literalExpression><text>sum(x)</text></literalExpression></functionDefinition>
          <binding><parameter name="x"/><list><literalExpression><text>2</text></literalExpression></list></binding>
        </invocation>
      </list></decision>
      """)

    assert {:ok, m} = DMN.load_xml(xml)
    assert {:ok, output} = DMN.encode_xml(m)
    assert {:ok, again} = DMN.load_xml(output)

    for model <- [m, again] do
      assert {:ok, [[%{"values" => [Decimal.new(1)]}], Decimal.new(2)]} ==
               DMN.evaluate(model, "Result")
    end
  end

  test "type aliases resolve in their declaring namespace and cycles fail before conversion" do
    item = fn name, base ->
      ~s|<itemDefinition name="#{name}"><typeRef>#{base}</typeRef></itemDefinition>|
    end

    remote = doc("urn:b", item.("Base", "number") <> item.("Amount", "Base"))

    local =
      doc(
        "urn:a",
        import_xml("urn:b", "ext") <>
          item.("Base", "boolean") <>
          decision("Result", "[3]", "", ~s|typeRef="ext.Amount"|)
      )

    assert {:ok, model} = DMN.load_xml(local, imports: %{"urn:b" => remote})
    assert {:ok, %Decimal{coef: 3}} = DMN.evaluate(model, "Result")

    check =
      doc(
        "urn:a",
        import_xml("urn:b", "ext") <>
          item.("Base", "boolean") <>
          decision(
            "Result",
            "[3 instance of ext.Amount, true instance of ext.Amount, [3] instance of list&lt;ext.Amount&gt;, true instance of Base]"
          )
      )

    assert {:ok, scoped} = DMN.load_xml(check, imports: %{"urn:b" => remote})
    assert {:ok, [true, false, true, true]} = DMN.evaluate(scoped, "Result")

    cyclic =
      doc(
        "urn:c",
        item.("A", "B") <> item.("B", "A") <> decision("Result", "3", "", ~s|typeRef="A"|)
      )

    assert {:error, errors} = DMN.load_xml(cyclic)
    assert Enum.any?(errors, &(&1.code == :cyclic_type_alias))
  end

  test "a service may qualify an output with its own namespace" do
    xml =
      doc(
        "urn:s",
        decision("Answer", "2") <>
          ~s|<decisionService name="Serve" id="s"><variable name="Serve"/><outputDecision href="urn:s#Answer"/></decisionService>|
      )

    assert {:ok, model} = DMN.load_xml(xml)
    assert {:ok, %Decimal{coef: 2}} = DMN.evaluate_service(model, "Serve", [])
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
    assert {:error, [%{code: :cyclic_requirement}]} = DMN.load_xml(a, imports: %{"urn:b" => b})
  end

  test "requirements through service outputs and BKMs cannot be cyclic" do
    require_b = ~s|<knowledgeRequirement><requiredKnowledge href="#b"/></knowledgeRequirement>|

    service =
      ~s|<decisionService name="Serve" id="b"><variable name="Serve"/><outputDecision href="#Answer"/></decisionService>|

    body = decision("Answer", "Serve()", require_b) <> service
    assert {:error, [%{code: :cyclic_requirement}]} = DMN.load_xml(doc("urn:s", body))

    bkm =
      ~s|<businessKnowledgeModel id="b" name="F"><variable name="F"/><encapsulatedLogic><literalExpression><text>1</text></literalExpression></encapsulatedLogic>#{require_b}</businessKnowledgeModel>|

    assert {:error, [%{code: :cyclic_requirement}]} = DMN.load_xml(doc("urn:b", bkm))
  end

  test "default namespaces follow declaration order even when requirements are reversed" do
    a =
      doc(
        "urn:a",
        import_xml("urn:z", "") <>
          import_xml("urn:b", "") <>
          decision("Answer", "Amount", requires("urn:b#Amount") <> requires("urn:z#Amount"))
      )

    imports = %{
      "urn:b" => doc("urn:b", decision("Amount", "2")),
      "urn:z" => doc("urn:z", decision("Amount", "1"))
    }

    assert {:ok, m} = DMN.load_xml(a, imports: imports)
    for name <- ["Answer", "Amount"], do: assert({:ok, %Decimal{coef: 1}} = DMN.evaluate(m, name))
  end

  test "no input clauses means unconditional rules, and annotations round-trip without evaluation" do
    xml =
      doc("urn:t", """
        <decision name="Result" id="r"><variable name="Result"/>
        <decisionTable><output name="n" typeRef="number"/><output name="flag" typeRef="boolean"/>
        <annotation name="Reason"/><annotation name="Notes"/>
        <rule><outputEntry><text>[3]</text></outputEntry><outputEntry><text>true</text></outputEntry>
        <annotationEntry><text>1 / 0</text></annotationEntry><annotationEntry/></rule>
        </decisionTable></decision>
      """)

    assert {:ok, m} = DMN.load_xml(xml)
    assert {:ok, encoded} = DMN.encode_xml(m)
    assert {:ok, reloaded} = DMN.load_xml(encoded)
    assert reloaded.decisions["r"].expression.annotations == ["Reason", "Notes"]
    assert hd(reloaded.decisions["r"].expression.rules).annotation_entries == ["1 / 0", nil]

    assert {:ok, %{"n" => %Decimal{coef: 3}, "flag" => true}} =
             DMN.evaluate(reloaded, "Result", %{}, error_mode: :strict)
  end

  test "service membership survives export" do
    xml =
      doc(
        "urn:s",
        decision("Hidden", "1") <>
          decision("Out", "Hidden", requires("#Hidden")) <>
          ~s|<decisionService id="s" name="Serve"><variable name="Serve"/><outputDecision href="#Out"/><encapsulatedDecision href="#Hidden"/></decisionService>|
      )

    assert {:ok, m} = DMN.load_xml(xml)
    assert {:ok, encoded} = DMN.encode_xml(m)
    assert {:ok, copy} = DMN.load_xml(encoded)
    assert copy.decision_services["s"].encapsulated_decisions == ["Hidden"]
    assert {:ok, %Decimal{coef: 1}} = DMN.evaluate_service(copy, "Serve", [])
  end

  test "empty prefix keeps local precedence" do
    a = doc("urn:a", import_xml("urn:b", "") <> decision("Amount", "1"))
    b = doc("urn:b", decision("Amount", "2"))
    assert {:ok, m} = DMN.load_xml(a, imports: %{"urn:b" => b})
    assert {:ok, Decimal.new(1)} == DMN.evaluate(m, "Amount")
  end
end
