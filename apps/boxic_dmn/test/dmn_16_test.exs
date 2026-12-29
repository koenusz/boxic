defmodule Boxic.DMN16Test do
  use ExUnit.Case, async: true

  @model_16 "https://www.omg.org/spec/DMN/20240513/MODEL/"
  @feel_16 "https://www.omg.org/spec/DMN/20240513/FEEL/"
  @feel_14 "https://www.omg.org/spec/DMN/20211108/FEEL/"
  @b_feel_16 "https://www.omg.org/spec/DMN/20240513/B-FEEL/"

  test "ordered hit policies use the default or null when no rules match" do
    for language <- [@feel_16, @b_feel_16],
        policy <- ["RULE ORDER", "OUTPUT ORDER"],
        {fallback, expected} <- [
          {"", nil},
          {"<defaultOutputEntry><text>2</text></defaultOutputEntry>", Decimal.new(2)}
        ] do
      table = """
      <decisionTable hitPolicy="#{policy}">
        <input><inputExpression><text>1</text></inputExpression></input>
        <output><outputValues><text>2,1</text></outputValues>#{fallback}</output>
        <rule><inputEntry><text>3</text></inputEntry><outputEntry><text>1</text></outputEntry></rule>
      </decisionTable>
      """

      model = load!(boxed_decision(table), ~s| expressionLanguage="#{language}"|)
      assert {:ok, ^expected} = Boxic.DMN.evaluate(model, "Result")
    end
  end

  test "table dash uses the input domain and selected outputs obey their unary tests" do
    for {input, domain, output, expected} <- [
          {"null", "", "2", nil},
          {"null", "null, 1", "2", 2},
          {"5", "[1..4]", "2", nil},
          {"3", "[1..4]", "2", 2},
          {"3", "[1..4]", "9", nil}
        ] do
      values = if domain == "", do: "", else: "<inputValues><text>#{domain}</text></inputValues>"

      table = """
      <decisionTable>
        <input><inputExpression><text>#{input}</text></inputExpression>#{values}</input>
        <output><outputValues><text>[1..3]</text></outputValues></output>
        <rule><inputEntry><text>-</text></inputEntry><outputEntry><text>#{output}</text></outputEntry></rule>
      </decisionTable>
      """

      model = load!(boxed_decision(table))

      assert {:ok, value} =
               Boxic.DMN.evaluate(model, "Result", %{}, on_diagnostic: &send(self(), &1))

      if expected, do: assert(Decimal.equal?(value, expected)), else: assert(is_nil(value))
      if output == "9", do: assert_received(%{code: :type_error})
    end
  end

  test "boxed invocation converts the actual return value once, independently of syntax" do
    for {body, expected} <- [
          {"[1]", 1},
          {"( [1] )", 1},
          {"[[1]]", nil},
          {"[1,2]", nil},
          {"true", nil}
        ] do
      model =
        load!("""
        <businessKnowledgeModel id="b" name="F">
          <variable name="F"/>
          <encapsulatedLogic><literalExpression><text>#{body}</text></literalExpression></encapsulatedLogic>
        </businessKnowledgeModel>
        <decision name="Result" id="r"><variable name="Result"/>
          <knowledgeRequirement><requiredKnowledge href="#b"/></knowledgeRequirement>
          <invocation typeRef="number"><literalExpression><text>F</text></literalExpression></invocation>
        </decision>
        """)

      assert {:ok, value} = Boxic.DMN.evaluate(model, "Result")
      if expected, do: assert(Decimal.equal?(value, expected)), else: assert(is_nil(value))
    end
  end

  test "legacy time equality stays inside the 1.5 model" do
    source = ~S|time("10:30:00.0001") = time("10:30:00.0002")|
    xml = document(literal_decision(source), "")
    assert {:ok, legacy} = Boxic.DMN.load_xml(String.replace(xml, "20240513", "20230324"))
    assert {:ok, current} = Boxic.DMN.load_xml(xml)
    assert {:ok, true} = Boxic.DMN.evaluate(legacy, "Result")
    assert {:ok, false} = Boxic.FEEL.evaluate(source)
    assert {:ok, false} = Boxic.DMN.evaluate(current, "Result")
  end

  test "a hit policy violation yields null locally or stops strict evaluation" do
    rule = "<rule><outputEntry><text>1</text></outputEntry></rule>"
    table = "<decisionTable><output/>#{rule}#{rule}</decisionTable>"

    model =
      load!(
        boxed_decision(
          "<list>#{table}<literalExpression><text>true</text></literalExpression></list>"
        )
      )

    for {mode, expected} <- [lenient: [nil, true], strict: nil] do
      assert {:ok, ^expected} =
               Boxic.DMN.evaluate(model, "Result", %{},
                 error_mode: mode,
                 on_diagnostic: &send(self(), &1)
               )

      assert_received %{operation: :boxed_expression, code: :unique_hit_policy_violation}
    end
  end

  test "an explicit input entry cannot bypass its declared input domain" do
    model =
      load!(
        boxed_decision("""
          <decisionTable>
            <input><inputExpression><text>5</text></inputExpression><inputValues><text>[1..4]</text></inputValues></input>
            <output><defaultOutputEntry><text>2</text></defaultOutputEntry></output>
            <rule><inputEntry><text>5</text></inputEntry><outputEntry><text>1</text></outputEntry></rule>
          </decisionTable>
        """)
      )

    assert {:ok, result} = Boxic.DMN.evaluate(model, "Result")
    assert Decimal.equal?(result, 2)
  end

  test "compound output names are required and distinct even when no rule matches" do
    for extra <- ["", ~s|label="B"|, ~s|name="A"|] do
      xml =
        document(
          boxed_decision("""
            <decisionTable><output name="A"/><output #{extra}/>
              <rule><outputEntry><text>1</text></outputEntry><outputEntry><text>2</text></outputEntry></rule>
            </decisionTable>
          """),
          ""
        )

      assert {:error, errors} = Boxic.DMN.load_xml(xml)
      assert Enum.any?(errors, &(&1.code in [:missing_attribute, :duplicate_local_name]))
    end
  end

  test "collect extrema use the ordering of FEEL min and max" do
    for {op, expected} <- [{"MIN", ~D[2020-01-01]}, {"MAX", ~D[2021-01-01]}] do
      model =
        load!(
          boxed_decision("""
            <decisionTable hitPolicy="COLLECT" aggregation="#{op}"><output/>
              <rule><outputEntry><text>date("2021-01-01")</text></outputEntry></rule>
              <rule><outputEntry><text>date("2020-01-01")</text></outputEntry></rule>
            </decisionTable>
          """)
        )

      assert {:ok, ^expected} = Boxic.DMN.evaluate(model, "Result")
    end
  end

  defp load!(body, definitions_attributes \\ "") do
    assert {:ok, model} = Boxic.DMN.load_xml(document(body, definitions_attributes))
    model
  end

  defp inspect_unsupported!(body) do
    xml = document(body, "")
    assert {:error, errors} = Boxic.DMN.load_xml(xml)
    assert Enum.any?(errors, &(&1.code == :unsupported_expression))
    assert {:ok, model} = Boxic.DMN.inspect_xml(xml)
    model
  end

  defp document(body, definitions_attributes) do
    """
    <definitions xmlns="#{@model_16}" id="defs" name="model" namespace="urn:model"#{definitions_attributes}>
      #{body}
    </definitions>
    """
  end

  defp literal_decision(text, language \\ nil) do
    attribute = if language, do: ~s( expressionLanguage="#{language}"), else: ""

    """
    <decision id="dec" name="Result">
      <variable name="Result"/>
      <literalExpression#{attribute}><text>#{text}</text></literalExpression>
    </decision>
    """
  end

  defp boxed_decision(boxed) do
    """
    <decision id="dec" name="Result">
      <variable name="Result"/>
      #{boxed}
    </decision>
    """
  end

  defp literal(tag, text),
    do: "<#{tag}><literalExpression><text>#{text}</text></literalExpression></#{tag}>"

  defp number(value), do: Decimal.new(to_string(value))

  describe "DMN 1.6 documents" do
    test "strict 1.6 loading checks the matching schema and prevents implicit writer downgrades" do
      xml = document(literal_decision("1"), "")
      assert :ok = Boxic.DMN.validate_xml_schema(xml)
      assert {:ok, model} = Boxic.DMN.load_xml(xml)
      assert {:ok, encoded} = Boxic.DMN.encode_xml(model)
      assert encoded =~ @model_16
      assert :ok = Boxic.DMN.validate_xml_schema(encoded)

      assert {:error, [%{code: :dmn_version_mismatch} | _]} =
               Boxic.DMN.encode_xml(model, target_version: "1.5")

      invalid = String.replace(xml, ~s( namespace="urn:model"), "")

      assert {:error, [%{code: :xml_schema_invalid, specification: "DMN 1.6"}]} =
               Boxic.DMN.load_xml(invalid)
    end

    test "preserves B-FEEL inheritance and local FEEL overrides during export" do
      for language <- [nil, @feel_16] do
        model =
          load!(literal_decision("sum([])", language), ~s( expressionLanguage="#{@b_feel_16}"))

        assert {:ok, expected} = Boxic.DMN.evaluate(model, "Result")
        assert {:ok, xml} = Boxic.DMN.encode_xml(model, format: :compact)
        assert {:ok, reloaded} = Boxic.DMN.load_xml(xml)
        assert reloaded.definitions.expression_language == @b_feel_16
        assert reloaded.decisions["dec"].expression.expression_language == language
        assert {:ok, ^expected} = Boxic.DMN.evaluate(reloaded, "Result")
        assert {:ok, ^xml} = Boxic.DMN.encode_xml(reloaded, format: :compact)
      end
    end

    test "load, validate and evaluate under the 1.6 model namespace" do
      model = load!(literal_decision("1 + 1"))

      assert model.definitions.namespace == "urn:model"
      assert :ok = Boxic.DMN.validate(model)
      assert {:ok, result} = Boxic.DMN.evaluate(model, "Result")
      assert Decimal.equal?(result, number(2))
    end

    test "accept the FEEL language URIs of DMN 1.4 and 1.6" do
      for language <- [@feel_16, @feel_14] do
        model = load!(literal_decision("1", language))
        assert :ok = Boxic.DMN.validate(model), language
      end
    end

    test "accept the B-FEEL dialect" do
      model = load!(literal_decision("1", @b_feel_16))

      assert :ok = Boxic.DMN.validate(model)
    end

    test "keep an undeclared expression language unspecified" do
      model = load!(literal_decision("1"))

      assert %{expression: %{expression_language: nil}} = model.decisions["dec"]
    end

    test "evaluate the 1.6 FEEL additions inside decisions" do
      model = load!(literal_decision(~S|date("1970-01-02").value|))
      assert {:ok, seconds} = Boxic.DMN.evaluate(model, "Result")
      assert Decimal.equal?(seconds, number(86_400))

      model = load!(literal_decision("{a: {b: 1, c: {b: 2}}}...b"))
      assert {:ok, [one, two]} = Boxic.DMN.evaluate(model, "Result")
      assert Decimal.equal?(one, number(1)) and Decimal.equal?(two, number(2))
    end
  end

  describe "item definitions" do
    test "retain typeConstraint next to allowedValues" do
      model =
        load!("""
        <itemDefinition id="age" name="Age">
          <typeRef>number</typeRef>
          <allowedValues><text>[0..150]</text></allowedValues>
          <typeConstraint><text>value = floor(value)</text></typeConstraint>
        </itemDefinition>
        <itemDefinition id="person" name="Person">
          <itemComponent id="years" name="years">
            <typeRef>number</typeRef>
            <typeConstraint><text>&gt; 0</text></typeConstraint>
          </itemComponent>
        </itemDefinition>
        #{literal_decision("1")}
        """)

      assert {:ok, xml} = Boxic.DMN.encode_xml(model)
      assert {:ok, reloaded} = Boxic.DMN.load_xml(xml)
      assert model.item_definitions == reloaded.item_definitions
      age = model.item_definitions["Age"]
      assert age.allowed_values == "[0..150]"
      assert age.type_constraint == "value = floor(value)"

      assert [%{name: "years", type_constraint: "> 0", allowed_values: nil}] =
               model.item_definitions["Person"].components

      assert :ok = Boxic.DMN.validate(model)
    end
  end

  describe "boxed filter and iterators" do
    test "convert a single value into a singleton list" do
      model =
        load!(
          boxed_decision("""
          <for iteratorVariable="x">
            #{literal("in", "5")}
            #{literal("return", "x * 2")}
          </for>
          """)
        )

      assert {:ok, [ten]} = Boxic.DMN.evaluate(model, "Result")
      assert Decimal.equal?(ten, number(10))
    end

    test "filter a single value as a one-element list" do
      keep =
        load!(
          boxed_decision("<filter>#{literal("in", "5")}#{literal("match", "item > 3")}</filter>")
        )

      drop =
        load!(
          boxed_decision("<filter>#{literal("in", "5")}#{literal("match", "item > 9")}</filter>")
        )

      assert {:ok, [five]} = Boxic.DMN.evaluate(keep, "Result")
      assert Decimal.equal?(five, number(5))
      assert {:ok, []} = Boxic.DMN.evaluate(drop, "Result")
    end

    test "evaluate quantifiers over a single value" do
      some =
        load!(
          boxed_decision(
            ~s|<some iteratorVariable="x">#{literal("in", "5")}#{literal("satisfies", "x > 3")}</some>|
          )
        )

      every =
        load!(
          boxed_decision(
            ~s|<every iteratorVariable="x">#{literal("in", "5")}#{literal("satisfies", "x > 9")}</every>|
          )
        )

      assert {:ok, true} = Boxic.DMN.evaluate(some, "Result")
      assert {:ok, false} = Boxic.DMN.evaluate(every, "Result")
    end

    test "still iterate lists element by element" do
      model =
        load!(
          boxed_decision(
            ~s|<for iteratorVariable="x">#{literal("in", "[1, 2, 3]")}#{literal("return", "x * 2")}</for>|
          )
        )

      assert {:ok, [two, four, six]} = Boxic.DMN.evaluate(model, "Result")

      assert Enum.zip([two, four, six], [2, 4, 6])
             |> Enum.all?(fn {a, b} -> Decimal.equal?(a, number(b)) end)
    end

    test "do not turn null into a collection" do
      model =
        load!(
          boxed_decision(
            ~s|<for iteratorVariable="x">#{literal("in", "null")}#{literal("return", "x")}</for>|
          )
        )

      assert {:ok, nil} =
               Boxic.DMN.evaluate(model, "Result", %{}, on_diagnostic: &send(self(), &1))

      assert_received %{operation: :boxed_expression, code: :type_error}
    end
  end

  test "public invocations reject malformed arguments before looking up a callable" do
    model = load!(literal_decision("1"))
    assert {:error, {:invalid_model, nil}} = Boxic.DMN.evaluate_bkm(nil, "B", [])
    assert {:error, {:invalid_bkm_name, nil}} = Boxic.DMN.evaluate_bkm(model, nil, [])

    for args <- [nil, [1 | 2], ~D[2026-01-01]] do
      assert {:error, {:invalid_arguments, ^args}} = Boxic.DMN.evaluate_bkm(model, "B", args)
      assert {:error, {:invalid_arguments, ^args}} = Boxic.DMN.evaluate_service(model, "S", args)
    end
  end

  describe "B-FEEL" do
    defp b_feel_model(body), do: load!(body, ~s( expressionLanguage="#{@b_feel_16}"))

    test "is selected by the expression language of the definitions" do
      assert {:ok, nil} = Boxic.DMN.evaluate(load!(literal_decision(~S|"a" = 1|)), "Result")

      assert {:ok, false} =
               Boxic.DMN.evaluate(b_feel_model(literal_decision(~S|"a" = 1|)), "Result")
    end

    test "applies to the whole model, including decisions that depend on each other" do
      model =
        b_feel_model("""
        <decision id="first" name="First">
          <variable name="First"/>
          <literalExpression><text>1 + null</text></literalExpression>
        </decision>
        <decision id="dec" name="Result">
          <variable name="Result"/>
          <informationRequirement><requiredDecision href="#first"/></informationRequirement>
          <literalExpression><text>First + "x"</text></literalExpression>
        </decision>
        """)

      assert {:ok, "1x"} = Boxic.DMN.evaluate(model, "Result")
    end

    test "can be overridden per literal expression, in both directions" do
      feel_in_b_feel = b_feel_model(literal_decision(~S|"a" = 1|, @feel_16))
      assert {:ok, nil} = Boxic.DMN.evaluate(feel_in_b_feel, "Result")

      b_feel_in_feel = load!(literal_decision(~S|"a" = 1|, @b_feel_16))
      assert {:ok, false} = Boxic.DMN.evaluate(b_feel_in_feel, "Result")
    end

    test "applies to business knowledge models and decision services" do
      model =
        b_feel_model("""
        <businessKnowledgeModel id="bkm" name="Increment">
          <variable name="Increment"/>
          <encapsulatedLogic>
            <formalParameter name="x"/>
            <literalExpression><text>x + 1</text></literalExpression>
          </encapsulatedLogic>
        </businessKnowledgeModel>
        <decision id="dec" name="Result">
          <variable name="Result"/>
          <literalExpression><text>"a" &lt; 1</text></literalExpression>
        </decision>
        <decisionService id="svc" name="Service">
          <variable name="Service"/>
          <outputDecision href="#dec"/>
        </decisionService>
        """)

      assert {:ok, one} = Boxic.DMN.evaluate_bkm(model, "Increment", %{"x" => nil})
      assert Decimal.equal?(one, number(1))

      assert {:error, {:invalid_arguments, [1 | 2]}} =
               Boxic.DMN.evaluate_service(model, "Service", [1 | 2])

      assert {:ok, false} = Boxic.DMN.evaluate_service(model, "Service", %{})
    end

    test "is inherited by functions defined in the model" do
      model =
        b_feel_model(
          boxed_decision("""
          <context>
            <contextEntry>
              <variable name="f"/>
              <functionDefinition>
                <formalParameter name="n"/>
                <literalExpression><text>n * 2</text></literalExpression>
              </functionDefinition>
            </contextEntry>
            <contextEntry><literalExpression><text>f("a")</text></literalExpression></contextEntry>
          </context>
          """)
        )

      assert {:ok, zero} = Boxic.DMN.evaluate(model, "Result")
      assert Decimal.equal?(zero, number(0))
    end

    defp collect_sum(outputs) do
      rules =
        Enum.map_join(outputs, fn text ->
          "<rule><inputEntry><text>-</text></inputEntry><outputEntry><text>#{text}</text></outputEntry></rule>"
        end)

      """
      <decision id="dec" name="Result">
        <variable name="Result"/>
        <decisionTable hitPolicy="COLLECT" aggregation="SUM">
          <input id="in"><inputExpression typeRef="number"><text>1</text></inputExpression></input>
          <output id="out" name="value"/>
          #{rules}
        </decisionTable>
      </decision>
      """
    end

    test "sums only the numeric outputs of a C+ decision table" do
      body = collect_sum(["1", ~S|"x"|, "2"])

      assert {:ok, nil} =
               Boxic.DMN.evaluate(load!(body), "Result", %{}, on_diagnostic: &send(self(), &1))

      assert_received %{operation: :decision_table, code: :collect_aggregation_requires_numbers}

      assert {:ok, three} = Boxic.DMN.evaluate(b_feel_model(body), "Result")
      assert Decimal.equal?(three, number(3))
    end
  end

  describe "implicit type conversions" do
    @list_types """
    <itemDefinition id="strings" name="stringList" isCollection="true"><typeRef>string</typeRef></itemDefinition>
    <itemDefinition id="numbers" name="numberList" isCollection="true"><typeRef>number</typeRef></itemDefinition>
    <itemDefinition id="alias" name="Alias"><typeRef>numberList</typeRef></itemDefinition>
    <itemDefinition id="person" name="Person">
      <itemComponent id="p1" name="name"><typeRef>string</typeRef></itemComponent>
    </itemDefinition>
    """

    defp typed_decision(type_ref, text) do
      load!("""
      #{@list_types}
      <decision id="dec" name="Result">
        <variable name="Result" typeRef="#{type_ref}"/>
        <literalExpression><text>#{text}</text></literalExpression>
      </decision>
      """)
    end

    test "convert a single value to a singleton list" do
      assert {:ok, ["abc"]} =
               Boxic.DMN.evaluate(typed_decision("stringList", ~S|"abc"|), "Result")
    end

    test "convert a singleton list to its element" do
      assert {:ok, "abc"} = Boxic.DMN.evaluate(typed_decision("string", ~S|["abc"]|), "Result")

      assert {:ok, ~D[2000-01-02]} =
               Boxic.DMN.evaluate(typed_decision("date", ~S|[date("2000-01-02")]|), "Result")

      assert {:ok, %{"name" => "Ada"}} =
               Boxic.DMN.evaluate(typed_decision("Person", ~S|[{name: "Ada"}]|), "Result")
    end

    test "keep a list that is not a singleton for a collection type" do
      assert {:ok, [one]} = Boxic.DMN.evaluate(typed_decision("Alias", "[1]"), "Result")
      assert Decimal.equal?(one, number(1))
    end

    test "convert a date to a date and time at UTC midnight" do
      model = typed_decision("date and time", ~S|date("2000-01-02")|)

      assert {:ok, %Boxic.FEEL.DateTime{} = value} = Boxic.DMN.evaluate(model, "Result")
      assert "2000-01-02T00:00:00Z" == Boxic.FEEL.DateTime.to_string(value)
    end

    test "produce null when a result cannot be converted to its type" do
      assert {:ok, nil} =
               Boxic.DMN.evaluate(typed_decision("string", ~S|["abc", "bcd"]|), "Result")

      assert {:ok, nil} = Boxic.DMN.evaluate(typed_decision("number", ~S|"abc"|), "Result")
    end

    test "still reject input data that does not match its declared type" do
      model =
        load!("""
        <inputData id="age" name="Age"><variable name="Age" typeRef="number"/></inputData>
        <decision id="dec" name="Result">
          <variable name="Result" typeRef="number"/>
          <informationRequirement><requiredInput href="#age"/></informationRequirement>
          <literalExpression><text>Age</text></literalExpression>
        </decision>
        """)

      assert {:error, {:type_error, "number"}} =
               Boxic.DMN.evaluate(model, "Result", %{"Age" => "old"})
    end

    test "convert context entries to the type of their variable" do
      model =
        load!("""
        #{@list_types}
        <decision id="dec" name="Result">
          <variable name="Result"/>
          <context>
            <contextEntry>
              <variable name="listed" typeRef="numberList"/>
              <literalExpression><text>1</text></literalExpression>
            </contextEntry>
            <contextEntry>
              <variable name="single" typeRef="number"/>
              <literalExpression><text>[2]</text></literalExpression>
            </contextEntry>
            <contextEntry>
              <variable name="moment" typeRef="date and time"/>
              <literalExpression><text>date("2000-12-01")</text></literalExpression>
            </contextEntry>
            <contextEntry><literalExpression><text>[listed, single, moment]</text></literalExpression></contextEntry>
          </context>
        </decision>
        """)

      assert {:ok, [[one], two, %Boxic.FEEL.DateTime{} = moment]} =
               Boxic.DMN.evaluate(model, "Result")

      assert Decimal.equal?(one, number(1)) and Decimal.equal?(two, number(2))
      assert "2000-12-01T00:00:00Z" == Boxic.FEEL.DateTime.to_string(moment)
    end

    test "convert invocation arguments to the parameter types of a business knowledge model" do
      model =
        load!("""
        #{@list_types}
        <businessKnowledgeModel id="bkm" name="Count">
          <variable name="Count"/>
          <encapsulatedLogic>
            <formalParameter name="xs" typeRef="numberList"/>
            <literalExpression><text>count(xs)</text></literalExpression>
          </encapsulatedLogic>
        </businessKnowledgeModel>
        """)

      assert {:ok, count} = Boxic.DMN.evaluate_bkm(model, "Count", %{"xs" => number(5)})
      assert Decimal.equal?(count, number(1))
    end
  end

  describe "evaluate_bkm/3" do
    setup do
      model =
        load!("""
        <businessKnowledgeModel id="bkm" name="Scale">
          <variable name="Scale" typeRef="number"/>
          <encapsulatedLogic>
            <formalParameter name="value" typeRef="number"/>
            <formalParameter name="factor" typeRef="number"/>
            <literalExpression><text>value * factor</text></literalExpression>
          </encapsulatedLogic>
        </businessKnowledgeModel>
        """)

      %{model: model}
    end

    test "accepts arguments by name or by position", %{model: model} do
      named = %{"value" => number(6), "factor" => number(7)}
      assert {:ok, product} = Boxic.DMN.evaluate_bkm(model, "Scale", named)
      assert Decimal.equal?(product, number(42))

      assert {:ok, product} = Boxic.DMN.evaluate_bkm(model, "Scale", [number(2), number(3)])
      assert Decimal.equal?(product, number(6))
    end

    test "reports unknown business knowledge models and wrong arguments", %{model: model} do
      assert {:error, {:bkm_not_found, "Missing"}} = Boxic.DMN.evaluate_bkm(model, "Missing", %{})
      assert {:error, _reason} = Boxic.DMN.evaluate_bkm(model, "Scale", %{"unknown" => number(1)})
      assert {:error, _reason} = Boxic.DMN.evaluate_bkm(model, "Scale", [number(1)])
      assert {:ok, nil} = Boxic.DMN.evaluate_bkm(model, "Scale", %{"value" => number(1)})
    end
  end

  describe "externally defined function kinds" do
    test "ONNX business knowledge models are reported as unsupported" do
      model =
        inspect_unsupported!("""
        <businessKnowledgeModel id="bkm" name="Predict">
          <variable name="Predict"/>
          <encapsulatedLogic kind="ONNX">
            <formalParameter name="input" typeRef="number"/>
            <context>
              <contextEntry>
                <variable name="file"/>
                <literalExpression><text>"model.onnx"</text></literalExpression>
              </contextEntry>
            </context>
          </encapsulatedLogic>
        </businessKnowledgeModel>
        """)

      assert {:unsupported, "functionDefinition:ONNX"} = model.bkms["bkm"].expression
      assert {:error, errors} = Boxic.DMN.validate(model)

      assert Enum.any?(
               errors,
               &match?({:unsupported_expression, _, "functionDefinition:ONNX"}, &1)
             )
    end

    test "Java and PMML function definitions are no longer evaluated as FEEL" do
      for kind <- ["Java", "PMML", "ONNX"] do
        model =
          inspect_unsupported!(
            boxed_decision("""
            <context>
              <contextEntry>
                <variable name="f"/>
                <functionDefinition kind="#{kind}">
                  <formalParameter name="n" typeRef="number"/>
                  <literalExpression><text>"mapping"</text></literalExpression>
                </functionDefinition>
              </contextEntry>
              <contextEntry><literalExpression><text>f(1)</text></literalExpression></contextEntry>
            </context>
            """)
          )

        assert {:error,
                [
                  %{
                    details: %{
                      validation_error:
                        {:unsupported_expression, _, "functionDefinition:" <> ^kind}
                    }
                  }
                ]} =
                 Boxic.DMN.evaluate(model, "Result")
      end
    end

    test "FEEL function definitions evaluate with or without an explicit kind" do
      for attributes <- ["", ~s( kind="FEEL")] do
        model =
          load!(
            boxed_decision("""
            <context>
              <contextEntry>
                <variable name="f"/>
                <functionDefinition#{attributes}>
                  <formalParameter name="n" typeRef="number"/>
                  <literalExpression><text>n + 1</text></literalExpression>
                </functionDefinition>
              </contextEntry>
              <contextEntry><literalExpression><text>f(1)</text></literalExpression></contextEntry>
            </context>
            """)
          )

        assert {:ok, two} = Boxic.DMN.evaluate(model, "Result")
        assert Decimal.equal?(two, number(2))
      end
    end
  end
end
