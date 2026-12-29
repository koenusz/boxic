defmodule Boxic.DMN.ImportedValuesTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN
  alias Boxic.DMN.Document

  @ns "https://www.omg.org/spec/DMN/20240513/MODEL/"
  @location "https://example.invalid/rules.xml"
  @key {"urn:rules", @location, "application/xml", "urn:xpath", "/rules/value"}

  defp selector(path) do
    """
    <importedValues xmlns="#{@ns}" name="Rules" namespace="urn:rules" locationURI="#{@location}" importType="application/xml" expressionLanguage="urn:xpath">
      <importedElement>#{path}</importedElement>
    </importedValues>
    """
  end

  defp document(body) do
    """
    <dmn:definitions xmlns:dmn="#{@ns}" name="Example" namespace="urn:m">
      <dmn:decision id="d" name="Result"><dmn:variable name="Result" typeRef="number"/>
      #{body}
      </dmn:decision>
    </dmn:definitions>
    """
  end

  test "selector language stays separate from executable literal language and original XML" do
    language = "https://www.omg.org/spec/DMN/20240513/B-FEEL/"

    xml =
      document(
        ~s|<dmn:literalExpression expressionLanguage="#{language}">#{selector("/rules/value")}</dmn:literalExpression>|
      )

    assert {:ok, tree} = Document.read(xml)

    assert {:ok, bound} =
             Document.bind_imported_values(tree, %{@key => "if 1 < 2 then sum([]) else 3"})

    assert {:ok, original} = Document.render(tree)
    assert original =~ "<importedValues"
    assert :ok = Document.validate(bound)
    assert {:ok, rendered} = Document.render(bound)
    assert rendered =~ "<dmn:text>if 1 &lt; 2 then sum([]) else 3</dmn:text>"
    refute rendered =~ "importedValues"
    assert {:ok, model} = DMN.load_xml(rendered)
    assert {:ok, result} = DMN.evaluate(model, "Result", %{})
    assert Decimal.equal?(result, 0)
  end

  test "table inputs, defaults and outputs use exact selector identities" do
    xml =
      document("""
      <dmn:decisionTable>
        <dmn:input><dmn:inputExpression>#{selector("/rules/value")}</dmn:inputExpression></dmn:input>
        <dmn:output><dmn:defaultOutputEntry>#{selector("/rules/default")}</dmn:defaultOutputEntry></dmn:output>
        <dmn:rule><dmn:inputEntry><dmn:text>1</dmn:text></dmn:inputEntry><dmn:outputEntry>#{selector("/rules/price")}</dmn:outputEntry></dmn:rule>
      </dmn:decisionTable>
      """)

    assert {:ok, tree} = Document.read(xml)
    key = put_elem(@key, 4, "/rules/default")

    assert {:error, {:missing_imported_values_binding, ^key}} =
             Document.bind_imported_values(tree, %{@key => "1"})

    bindings = %{@key => "1", key => "3", put_elem(@key, 4, "/rules/price") => "42"}
    assert {:ok, bound} = Document.bind_imported_values(tree, bindings)
    assert :ok = Document.validate(bound)
    assert {:ok, rendered} = Document.render(bound)
    refute rendered =~ "importedValues"
    assert {:ok, model} = DMN.load_xml(rendered)
    assert {:ok, result} = DMN.evaluate(model, "Result", %{})
    assert Decimal.equal?(result, 42)
  end

  test "invalid bindings and blank selectors return errors without partial substitution" do
    read = fn path ->
      Document.read(document("<dmn:literalExpression>#{selector(path)}</dmn:literalExpression>"))
    end

    assert {:ok, tree} = read.("/rules/value")
    assert {:error, :invalid_imported_values_bindings} = Document.bind_imported_values(tree, [])

    for bad <- [nil, 2, " ", <<255>>] do
      assert {:error, {:invalid_imported_values_binding, @key}} =
               Document.bind_imported_values(tree, %{@key => bad})
    end

    assert {:error, {:invalid_imported_values_binding, :bad}} =
             Document.bind_imported_values(tree, %{bad: "x"})

    assert {:ok, blank} = read.(" ")

    assert {:error, {:invalid_imported_values_selector, _}} =
             Document.bind_imported_values(blank, %{})
  end
end
