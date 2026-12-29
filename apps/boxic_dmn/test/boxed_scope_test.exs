defmodule Boxic.DMN.BoxedScopeTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN
  alias Boxic.DMN.Authoring.DecisionTable

  @feel "https://www.omg.org/spec/DMN/20240513/FEEL/"
  @business "https://www.omg.org/spec/DMN/20240513/B-FEEL/"

  defp xml(expression) do
    """
    <definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" namespace="urn:scope" name="Model">
      <decision id="d" name="Result"><variable name="Result"/>#{expression}</decision>
    </definitions>
    """
  end

  defp load(expression) do
    assert {:ok, model} = DMN.load_xml(xml(expression))
    model
  end

  defp literal(text), do: "<literalExpression><text>#{text}</text></literalExpression>"

  defp table(x, y) do
    """
    <decisionTable>
      <output name="A" typeRef="number"/><output name="B" typeRef="number"/>
      <rule><outputEntry><text>#{x}</text></outputEntry><outputEntry><text>#{y}</text></outputEntry></rule>
    </decisionTable>
    """
  end

  defp relation(x, y) do
    """
    <relation>
      <column name="A" typeRef="number"/><column name="B" typeRef="number"/>
      <row>#{literal(x)}#{literal(y)}</row>
    </relation>
    """
  end

  defp outer(inner) do
    """
    <context>
      <contextEntry><variable name="A"/>#{literal("40")}</contextEntry>
      <contextEntry><variable name="B"/>#{literal("50")}</contextEntry>
      <contextEntry>#{inner}</contextEntry>
    </context>
    """
  end

  test "compound outputs and relation cells depend on row-local values in either order" do
    expected = %{"A" => Decimal.new(1), "B" => Decimal.new(2)}

    for {x, y} <- [{"1", "A + 1"}, {"B - 1", "2"}],
        {box, result} <- [{table(x, y), expected}, {relation(x, y), [expected]}],
        expr <- [box, outer(box)] do
      assert {:ok, ^result} = DMN.evaluate(load(expr), "Result", %{}, error_mode: :strict)
    end
  end

  test "an enclosing context doesn't infer a cycle from a row-local name" do
    for inner <- [table("1", "A + 1"), relation("1", "A + 1")] do
      expr = "<context><contextEntry><variable name=\"A\"/>#{inner}</contextEntry></context>"

      assert {:ok, %{"A" => result}} =
               DMN.evaluate(load(expr), "Result", %{}, error_mode: :strict)

      assert [%{"B" => %Decimal{coef: 2}}] = List.wrap(result)
    end
  end

  test "cyclic rows report a diagnostic and strict mode halts" do
    for box <- [table("B", "A"), relation("B", "A")] do
      assert {:ok, nil} =
               DMN.evaluate(load(box), "Result", %{},
                 error_mode: :strict,
                 on_diagnostic: &send(self(), &1)
               )

      assert_received %{code: :cyclic_context}
    end
  end

  test "boxed filters respect item fields and skip null predicates in lenient mode" do
    for {source, test, expected} <- [
          {"[{item:1},{item:2}]", "item=1", %{"item" => Decimal.new(1)}},
          {"[{x:1,y:2},{x:null,y:3}]", "x &lt; 2",
           %{"x" => Decimal.new(1), "y" => Decimal.new(2)}}
        ] do
      filter = "<filter><in>#{literal(source)}</in><match>#{literal(test)}</match></filter>"

      for expr <- [filter, literal("#{source}[#{test}]")] do
        assert {:ok, [^expected]} = DMN.evaluate(load(expr), "Result")
      end
    end
  end

  test "inventory includes nested BKM expressions, profile defaults and local overrides" do
    model = load("<list>#{literal("1")}</list>")

    bkm = %DMN.Model.BusinessKnowledgeModel{
      expression: %DMN.Model.FunctionDefinition{
        body: %DMN.Model.LiteralExpression{text: "true", expression_language: @business}
      }
    }

    model = %{model | bkms: %{"b" => bkm}}
    assert {:ok, languages} = DMN.expression_languages(model)
    assert languages[{{:bkm, "b", :expression}, :function_body}] == :b_feel
    assert languages[{{:decision, "d", :expression}, :list_item, 0}] == :feel

    assert {:error, [{:unsupported_expression_language, _, @business}]} =
             DMN.expression_languages(%{model | source_profile: :dmn_1_5})
  end

  test "type constraints and component domains inherit the declaring language" do
    model = load(literal("1"))

    item = %DMN.Model.ItemDefinition{
      type_constraint: "true",
      components: [
        %DMN.Model.ItemComponent{name: "x", allowed_values: "1, 2"}
      ]
    }

    assert {:ok, langs} =
             DMN.expression_languages(%{model | item_definitions: %{"Record" => item}})

    root = {:item_definition, "Record"}
    assert langs[{root, :type_constraint}] == :feel
    assert langs[{{root, :component, "x"}, :allowed_values}] == :feel
  end

  test "imported expressions inherit their declaring document's language" do
    model = load(literal("1"))

    imported = %{
      model
      | definitions: %{model.definitions | namespace: "urn:other", expression_language: @business}
    }

    merged = %{
      model
      | decisions: Map.put(model.decisions, "urn:other#d", imported.decisions["d"]),
        scopes: %{"urn:scope" => model, "urn:other" => imported}
    }

    assert {:ok, languages} = DMN.expression_languages(merged)
    assert languages[{:decision, "urn:other#d", :expression}] == :b_feel
    assert languages[{:decision, "d", :expression}] == :feel
  end

  test "boxed sibling sees the local entry while its own initializer reads the input" do
    expression = """
    <context>
      <contextEntry><variable name="first"/>#{literal("amount + 1")}</contextEntry>
      <contextEntry><variable name="amount"/>#{literal("amount * 2")}</contextEntry>
      <contextEntry>#{literal("first")}</contextEntry>
    </context>
    """

    assert {:ok, value} = DMN.evaluate(load(expression), "Result", %{"amount" => Decimal.new(3)})
    assert Decimal.equal?(value, 7)
  end

  test "individual table expressions retain language declarations through editing and export" do
    table = """
    <decisionTable>
      <input id="in"><inputExpression expressionLanguage="#{@business}"><text>"a" = 1</text></inputExpression>
        <inputValues expressionLanguage="#{@feel}"><text>false, true</text></inputValues>
      </input>
      <output id="out">
        <outputValues expressionLanguage="#{@feel}"><text>false, true</text></outputValues>
        <defaultOutputEntry expressionLanguage="#{@business}"><text>"a" = 2</text></defaultOutputEntry>
      </output>
      <rule id="r"><inputEntry expressionLanguage="#{@feel}"><text>false</text></inputEntry>
        <outputEntry expressionLanguage="#{@business}"><text>"a" = 1</text></outputEntry></rule>
    </decisionTable>
    """

    model = load(table)
    root = {:decision, "d", :expression}
    assert {:ok, languages} = DMN.expression_languages(model)

    assert languages == %{
             :definitions => :feel,
             {root, :inputs, 0, :expression} => :b_feel,
             {root, :inputs, 0, :allowed_values} => :feel,
             {root, :outputs, 0, :allowed_values} => :feel,
             {root, :outputs, 0, :default_output} => :b_feel,
             {root, :rules, 0, :input_entries, 0} => :feel,
             {root, :rules, 0, :output_entries, 0} => :b_feel
           }

    assert {:ok, false} = DMN.evaluate(model, "Result", %{}, error_mode: :strict)

    assert {:ok, edited} =
             DecisionTable.put_output_entry(model,
               decision_id: "d",
               rule_id: "r",
               output_id: "out",
               text: ~s|"a" != 1|
             )

    assert {:ok, default} =
             DecisionTable.put_input_entry(edited,
               decision_id: "d",
               rule_id: "r",
               input_id: "in",
               text: "true"
             )

    for {candidate, expected} <- [{model, false}, {edited, true}, {default, false}] do
      assert {:ok, encoded} = DMN.encode_xml(candidate)
      assert {:ok, reloaded} = DMN.load_xml(encoded)
      assert reloaded.decisions == candidate.decisions
      assert {:ok, ^expected} = DMN.evaluate(reloaded, "Result", %{}, error_mode: :strict)
    end
  end

  test "a FEEL output override does not leak to another B-FEEL column" do
    expression = """
    <decisionTable>
      <output name="plain" typeRef="boolean"/><output name="business" typeRef="boolean"/>
      <rule>
        <outputEntry expressionLanguage="#{@feel}"><text>"a" = 1</text></outputEntry>
        <outputEntry><text>"a" = 1</text></outputEntry>
      </rule>
    </decisionTable>
    """

    source =
      String.replace(
        xml(expression),
        "<definitions ",
        ~s|<definitions expressionLanguage="#{@business}" |
      )

    assert {:ok, model} = DMN.load_xml(source)
    root = {:decision, "d", :expression}
    assert {:ok, languages} = DMN.expression_languages(model)

    assert languages == %{
             :definitions => :b_feel,
             {root, :rules, 0, :output_entries, 0} => :feel,
             {root, :rules, 0, :output_entries, 1} => :b_feel
           }

    assert {:ok, %{"plain" => nil, "business" => false}} = DMN.evaluate(model, "Result")
  end

  test "rejects an unsupported language on a local rule output" do
    expr =
      String.replace(
        table("1", "2"),
        "<outputEntry>",
        "<outputEntry expressionLanguage=\"urn:unknown\">"
      )

    assert {:error, errors} = DMN.load_xml(xml(expr))
    assert Enum.any?(errors, &(&1.code == :unsupported_expression_language))
  end
end
