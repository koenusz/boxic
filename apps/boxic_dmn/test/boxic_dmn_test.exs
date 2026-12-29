defmodule Boxic.DMNTest do
  use ExUnit.Case

  alias Boxic.DMN.Model.Decision
  alias Boxic.DMN.Model.InputData
  alias Boxic.DMN.Model.LiteralExpression

  defmodule ExternalHost do
    def max(left, right), do: Kernel.max(left, right)
  end

  defmodule ExternalRegistry do
    use Boxic.FEEL.ExternalFunctions

    external("max", {ExternalHost, :max},
      parameters: [:float, :float],
      returns: :number
    )
  end

  test "loads a namespace-qualified literal decision into normalized structs" do
    xml = """
    <dmn:definitions xmlns:dmn="https://www.omg.org/spec/DMN/20230324/MODEL/"
      id="defs" name="demo" namespace="urn:demo">
      <dmn:inputData id="customer" name="Customer">
        <dmn:variable id="customer_var" name="Customer" typeRef="string"/>
      </dmn:inputData>
      <dmn:decision id="greeting" name="Greeting">
        <dmn:variable id="greeting_var" name="Greeting" typeRef="string"/>
        <dmn:informationRequirement>
          <dmn:requiredInput href="#customer"/>
        </dmn:informationRequirement>
        <dmn:literalExpression id="literal_1">
          <dmn:text>"hello from dmn"</dmn:text>
        </dmn:literalExpression>
      </dmn:decision>
    </dmn:definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)
    assert model.definitions.id == "defs"
    assert model.definitions.namespace == "urn:demo"
    assert %InputData{name: "Customer"} = model.input_data["customer"]

    assert %Decision{
             name: "Greeting",
             expression: %LiteralExpression{text: "\"hello from dmn\""},
             requirements: [%{kind: :input_data, href: "customer"}]
           } = model.decisions["greeting"]

    assert :ok = Boxic.DMN.validate(model)
    context = %{"Customer" => "Ada"}
    assert {:ok, "hello from dmn"} = Boxic.DMN.evaluate(model, "Greeting", context)
    assert {:ok, "hello from dmn"} = Boxic.DMN.evaluate(model, "greeting", context)
  end

  test "evaluation accepts an explicit external-function registry" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
      id="defs" name="external" namespace="urn:external">
      <decision id="decision" name="Decision">
        <literalExpression><text>max(123, 456)</text></literalExpression>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)

    assert {:ok, result} =
             Boxic.DMN.evaluate(model, "Decision", %{}, external_functions: ExternalRegistry)

    assert Decimal.equal?(result, Decimal.new(456))
  end

  test "decision services receive the isolated external-function environment" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
      id="defs" name="service external" namespace="urn:service-external">
      <decision id="decision" name="Decision">
        <literalExpression><text>max(123, 456)</text></literalExpression>
      </decision>
      <decisionService id="service" name="Service">
        <outputDecision href="#decision"/>
      </decisionService>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)

    assert {:ok, result} =
             Boxic.DMN.evaluate_service(model, "Service", [],
               external_functions: ExternalRegistry
             )

    assert Decimal.equal?(result, Decimal.new(456))
  end

  test "external-function environment reaches BKMs and decision-table outputs" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
      id="defs" name="nested external" namespace="urn:nested-external">
      <businessKnowledgeModel id="choose" name="choose">
        <variable id="choose_variable" name="choose"/>
        <encapsulatedLogic id="choose_logic">
          <formalParameter id="left_parameter" name="left" typeRef="number"/>
          <formalParameter id="right_parameter" name="right" typeRef="number"/>
          <literalExpression id="choose_expression"><text>max(left, right)</text></literalExpression>
        </encapsulatedLogic>
      </businessKnowledgeModel>
      <decision id="bkm_decision" name="BKM Decision">
        <knowledgeRequirement><requiredKnowledge href="#choose"/></knowledgeRequirement>
        <literalExpression id="bkm_expression"><text>choose(1, 2)</text></literalExpression>
      </decision>
      <decision id="table_decision" name="Table Decision">
        <decisionTable id="table" hitPolicy="UNIQUE">
          <input id="table_input"><inputExpression><text>1</text></inputExpression></input>
          <output id="table_output" name="result" typeRef="number"/>
          <rule id="table_rule">
            <inputEntry><text>-</text></inputEntry>
            <outputEntry><text>max(3, 4)</text></outputEntry>
          </rule>
        </decisionTable>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)

    assert {:ok, bkm_result} =
             Boxic.DMN.evaluate(model, "BKM Decision", %{}, external_functions: ExternalRegistry)

    assert Decimal.equal?(bkm_result, Decimal.new(2))

    assert {:ok, table_result} =
             Boxic.DMN.evaluate(model, "Table Decision", %{},
               external_functions: ExternalRegistry
             )

    assert Decimal.equal?(table_result, Decimal.new(4))
  end

  test "validator reports missing metadata and unresolved references" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/" id="defs" name="demo">
      <decision id="decision_1">
        <informationRequirement><requiredDecision href="#absent"/></informationRequirement>
        <literalExpression><text>1</text></literalExpression>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.inspect_xml(xml)
    assert {:error, errors} = Boxic.DMN.validate(model)
    assert {:missing_attribute, :definitions, :namespace} in errors
    assert {:missing_attribute, {:decision, "decision_1"}, :name} in errors
    assert {:unresolved_reference, "decision_1", :decision, "absent"} in errors
  end

  test "validator rejects malformed decision tables and empty expressions" do
    malformed_table = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/" id="defs" name="demo" namespace="urn:demo">
      <decision id="table" name="Table"><decisionTable/></decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.inspect_xml(malformed_table)
    assert {:error, errors} = Boxic.DMN.validate(model)
    assert {:missing_table_component, {:decision_table, "table", :inputs}} in errors
    assert {:missing_table_component, {:decision_table, "table", :outputs}} in errors
    assert {:missing_table_component, {:decision_table, "table", :rules}} in errors

    empty = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/" id="defs" name="demo" namespace="urn:demo">
      <decision id="empty" name="Empty"><literalExpression><text/></literalExpression></decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.inspect_xml(empty)
    assert {:error, errors} = Boxic.DMN.validate(model)
    assert {:missing_expression_text, "empty"} in errors
  end

  test "loader rejects malformed XML, non-definitions roots, and duplicate IDs" do
    assert {:error, [%Boxic.DMN.Diagnostic{code: :invalid_xml}]} =
             apply(Boxic.DMN, :load, ["<definitions>"])

    assert {:error, :invalid_definitions_document} =
             apply(Boxic.DMN, :load, ["<decision/>"])

    duplicates = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/" id="defs" name="demo" namespace="urn:demo">
      <decision id="same" name="One"><literalExpression><text>1</text></literalExpression></decision>
      <decision id="same" name="Two"><literalExpression><text>2</text></literalExpression></decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.inspect_xml(duplicates)
    assert {:error, errors} = Boxic.DMN.validate(model)
    assert {:duplicate_id, "same"} in errors
  end

  test "evaluates literal decision dependencies and injects input data by DMN name" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
      id="defs" name="dependency model" namespace="urn:dependencies">
      <inputData id="input_amount" name="Amount">
        <variable name="Amount" typeRef="number"/>
      </inputData>
      <decision id="base" name="Base">
        <informationRequirement><requiredInput href="#input_amount"/></informationRequirement>
        <literalExpression><text>Amount * 2</text></literalExpression>
      </decision>
      <decision id="total" name="Total">
        <informationRequirement><requiredDecision href="#base"/></informationRequirement>
        <literalExpression><text>Base + 1</text></literalExpression>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)
    assert :ok = Boxic.DMN.validate(model)

    assert {:ok, %Decimal{} = result} =
             Boxic.DMN.evaluate(model, "Total", %{"Amount" => Decimal.new("20")})

    assert Decimal.equal?(result, Decimal.new("41"))
    assert {:error, {:missing_input, "Amount"}} = Boxic.DMN.evaluate(model, "Total")
  end

  test "detects cyclic decision dependencies during execution" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
      id="defs" name="cycle" namespace="urn:cycle">
      <decision id="a" name="A">
        <informationRequirement><requiredDecision href="#b"/></informationRequirement>
        <literalExpression><text>B</text></literalExpression>
      </decision>
      <decision id="b" name="B">
        <informationRequirement><requiredDecision href="#a"/></informationRequirement>
        <literalExpression><text>A</text></literalExpression>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)
    assert :ok = Boxic.DMN.validate(model)
    assert {:error, {:cyclic_decision_dependency, "a"}} = Boxic.DMN.evaluate(model, "A")
  end

  test "parses and evaluates a unique decision table with multiple outputs and defaults" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
      id="defs" name="table" namespace="urn:table">
      <inputData id="age" name="Age"><variable name="Age" typeRef="number"/></inputData>
      <decision id="category" name="Category">
        <informationRequirement><requiredInput href="#age"/></informationRequirement>
        <decisionTable hitPolicy="UNIQUE">
          <input><inputExpression typeRef="number"><text>Age</text></inputExpression></input>
          <output name="label" typeRef="string"><defaultOutputEntry><text>"unknown"</text></defaultOutputEntry></output>
          <output name="adult" typeRef="boolean"><defaultOutputEntry><text>false</text></defaultOutputEntry></output>
          <rule id="adult_rule">
            <inputEntry><text>&gt;= 18</text></inputEntry>
            <outputEntry><text>"adult"</text></outputEntry>
            <outputEntry><text>true</text></outputEntry>
          </rule>
          <rule id="child_rule">
            <inputEntry><text>&lt; 18</text></inputEntry>
            <outputEntry><text>"child"</text></outputEntry>
            <outputEntry><text>false</text></outputEntry>
          </rule>
        </decisionTable>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)
    assert :ok = Boxic.DMN.validate(model)

    assert {:ok, %{"label" => "adult", "adult" => true}} =
             Boxic.DMN.evaluate(model, "Category", %{"Age" => Decimal.new(20)})

    assert {:ok, %{"label" => "child", "adult" => false}} =
             Boxic.DMN.evaluate(model, "Category", %{"Age" => Decimal.new(10)})
  end

  test "decision-table validation catches malformed rules and unsupported policies" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/" id="defs" name="invalid table" namespace="urn:table">
      <decision id="invalid" name="Invalid">
        <decisionTable hitPolicy="CUSTOM">
          <input><inputExpression><text>value</text></inputExpression></input>
          <output name="result"/>
          <rule id="bad"><outputEntry><text>1</text></outputEntry></rule>
        </decisionTable>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.inspect_xml(xml)
    assert {:error, errors} = Boxic.DMN.validate(model)
    assert {:unsupported_hit_policy, "invalid", "CUSTOM"} in errors
    assert {:entry_count_mismatch, "bad", :input_entries, 1, 0} in errors
  end

  test "collect max aggregates all matching numeric outputs" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
      id="defs" name="collect max" namespace="urn:table">
      <inputData id="score" name="Score"><variable name="Score" typeRef="number"/></inputData>
      <decision id="maximum" name="Maximum">
        <informationRequirement><requiredInput href="#score"/></informationRequirement>
        <decisionTable hitPolicy="COLLECT" aggregation="MAX">
          <input><inputExpression><text>Score</text></inputExpression></input>
          <output name="result" typeRef="number"/>
          <rule id="one"><inputEntry><text>&gt; 0</text></inputEntry><outputEntry><text>10</text></outputEntry></rule>
          <rule id="two"><inputEntry><text>&gt; 5</text></inputEntry><outputEntry><text>20</text></outputEntry></rule>
        </decisionTable>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)
    assert :ok = Boxic.DMN.validate(model)

    assert {:ok, %Decimal{} = result} =
             Boxic.DMN.evaluate(model, "Maximum", %{"Score" => Decimal.new(8)})

    assert Decimal.equal?(result, Decimal.new(20))
  end

  test "evaluation coerces legacy lexical inputs and normalizes punctuation in FEEL names" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
      id="defs" name="legacy inputs" namespace="urn:legacy">
      <inputData id="amount" name="Requested-Amount">
        <variable name="Requested-Amount" typeRef="number"/>
      </inputData>
      <decision id="double" name="Double">
        <variable name="Double" typeRef="number"/>
        <literalExpression><text>Requested-Amount * 2</text></literalExpression>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)
    assert {:ok, result} = Boxic.DMN.evaluate(model, "Double", %{"Requested-Amount" => "21"})
    assert Decimal.equal?(result, Decimal.new(42))
  end

  test "normalizes multiword names in nested input contexts" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
      id="defs" name="nested names" namespace="urn:nested-names">
      <inputData id="flight" name="Flight"><variable name="Flight"/></inputData>
      <decision id="number" name="Flight Number">
        <informationRequirement><requiredInput href="#flight"/></informationRequirement>
        <literalExpression><text>Flight.Flight Number</text></literalExpression>
      </decision>
      <decision id="label" name="Label">
        <informationRequirement><requiredInput href="#flight"/></informationRequirement>
        <literalExpression><text>"Flight Number"</text></literalExpression>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)

    assert {:ok, "UA456"} =
             Boxic.DMN.evaluate(model, "Flight Number", %{
               "Flight" => %{"Flight Number" => "UA456"}
             })

    assert {:ok, "Flight Number"} =
             Boxic.DMN.evaluate(model, "Label", %{
               "Flight" => %{"Flight Number" => "UA456"}
             })
  end

  test "coerces recursively typed collection components" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
      id="defs" name="recursive item" namespace="urn:recursive-item">
      <itemDefinition name="Node">
        <itemComponent name="children" isCollection="true"><typeRef>Node</typeRef></itemComponent>
        <itemComponent name="value"><typeRef>number</typeRef></itemComponent>
      </itemDefinition>
      <inputData id="tree" name="Tree"><variable name="Tree" typeRef="Node"/></inputData>
      <decision id="child_value" name="Child Value">
        <informationRequirement><requiredInput href="#tree"/></informationRequirement>
        <literalExpression><text>Tree.children[1].value</text></literalExpression>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)

    context = %{
      "Tree" => %{
        "value" => "1",
        "children" => [%{"value" => "2", "children" => []}]
      }
    }

    assert {:ok, value} = Boxic.DMN.evaluate(model, "Child Value", context)
    assert Decimal.equal?(value, Decimal.new("2"))
  end

  test "business knowledge models can call themselves recursively" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
      id="defs" name="recursive bkm" namespace="urn:recursive-bkm">
      <businessKnowledgeModel id="count_down" name="count down">
        <variable name="count down" typeRef="number"/>
        <encapsulatedLogic>
          <formalParameter name="n" typeRef="number"/>
          <literalExpression><text>if n &gt; 0 then count down(n - 1) else n</text></literalExpression>
        </encapsulatedLogic>
      </businessKnowledgeModel>
      <decision id="result" name="Result">
        <knowledgeRequirement><requiredKnowledge href="#count_down"/></knowledgeRequirement>
        <literalExpression><text>count down(3)</text></literalExpression>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)
    assert {:ok, result} = Boxic.DMN.evaluate(model, "Result")
    assert Decimal.equal?(result, Decimal.new(0))
  end

  test "loads namespace imports and resolves qualified local and external references" do
    path = Path.expand("fixtures/imports/main.dmn", __DIR__)

    assert {:ok, model} = Boxic.DMN.load_file(path)
    assert :ok = Boxic.DMN.validate(model)

    assert {:ok, "Hello Ada"} =
             Boxic.DMN.evaluate(model, "Message", %{"Person Input" => %{"name" => "Ada"}})
  end

  test "explicit loaders distinguish missing files from malformed XML" do
    missing = Path.join(System.tmp_dir!(), "boxic-missing-#{System.unique_integer()}.dmn")

    assert {:error, {:file_error, ^missing, :enoent}} = Boxic.DMN.load_file(missing)
    assert {:error, {:file_error, ^missing, :enoent}} = apply(Boxic.DMN, :load, [missing])

    assert {:error, [%Boxic.DMN.Diagnostic{code: :invalid_xml}]} =
             Boxic.DMN.load_xml("<definitions>")

    assert {:error, [%Boxic.DMN.Diagnostic{code: :invalid_xml}]} =
             apply(Boxic.DMN, :load, ["<definitions>"])
  end

  test "file loading ignores undeclared sibling documents" do
    directory = Path.join(System.tmp_dir!(), "boxic-imports-#{System.unique_integer()}")
    File.mkdir_p!(directory)
    main = Path.join(directory, "main.dmn")
    malformed = Path.join(directory, "malformed.dmn")

    on_exit(fn -> File.rm_rf!(directory) end)

    File.write!(
      main,
      """
      <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
        id="main" name="main" namespace="urn:main">
        <decision id="result" name="Result">
          <literalExpression><text>1</text></literalExpression>
        </decision>
      </definitions>
      """
    )

    File.write!(malformed, "<definitions>")

    assert {:ok, model} = Boxic.DMN.load_file(main)
    assert :ok = Boxic.DMN.validate(model)
  end

  test "evaluates boxed conditional expressions" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
      id="defs" name="boxed" namespace="urn:boxed">
      <decision id="choice" name="Choice">
        <conditional>
          <if><literalExpression><text>true</text></literalExpression></if>
          <then><literalExpression><text>"selected"</text></literalExpression></then>
          <else><literalExpression><text>"skipped"</text></literalExpression></else>
        </conditional>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)
    assert :ok = Boxic.DMN.validate(model)
    assert {:ok, "selected"} = Boxic.DMN.evaluate(model, "Choice")
  end

  test "a decision table rule does not match a null input for a range entry" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/" id="defs" name="ranges" namespace="urn:ranges">
      <inputData id="value" name="Value"><variable name="Value" typeRef="number"/></inputData>
      <decision id="dec" name="Result">
        <variable name="Result"/>
        <informationRequirement><requiredInput href="#value"/></informationRequirement>
        <decisionTable hitPolicy="FIRST">
          <input id="in"><inputExpression typeRef="number"><text>Value</text></inputExpression></input>
          <output id="out"/>
          <rule><inputEntry><text>[1..10]</text></inputEntry><outputEntry><text>"low"</text></outputEntry></rule>
          <rule><inputEntry><text>not([1..10])</text></inputEntry><outputEntry><text>"high"</text></outputEntry></rule>
          <rule><inputEntry><text>-</text></inputEntry><outputEntry><text>"other"</text></outputEntry></rule>
        </decisionTable>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)
    assert {:ok, "other"} = Boxic.DMN.evaluate(model, "Result", %{"Value" => nil})
    assert {:ok, "low"} = Boxic.DMN.evaluate(model, "Result", %{"Value" => Decimal.new(5)})
    assert {:ok, "high"} = Boxic.DMN.evaluate(model, "Result", %{"Value" => Decimal.new(50)})
  end

  test "a decision table rule does not match an input that cannot be compared with a range" do
    xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/" id="defs" name="ranges" namespace="urn:ranges">
      <inputData id="value" name="Value"><variable name="Value" typeRef="string"/></inputData>
      <decision id="dec" name="Result">
        <variable name="Result"/>
        <informationRequirement><requiredInput href="#value"/></informationRequirement>
        <decisionTable hitPolicy="FIRST">
          <input id="in"><inputExpression typeRef="string"><text>Value</text></inputExpression></input>
          <output id="out"/>
          <rule><inputEntry><text>[1..10]</text></inputEntry><outputEntry><text>"low"</text></outputEntry></rule>
          <rule><inputEntry><text>not([1..10])</text></inputEntry><outputEntry><text>"high"</text></outputEntry></rule>
          <rule><inputEntry><text>-</text></inputEntry><outputEntry><text>"other"</text></outputEntry></rule>
        </decisionTable>
      </decision>
    </definitions>
    """

    assert {:ok, model} = Boxic.DMN.load_xml(xml)
    assert {:ok, "other"} = Boxic.DMN.evaluate(model, "Result", %{"Value" => "abc"})
  end
end
