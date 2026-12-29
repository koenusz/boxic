defmodule Boxic.DMN.FunctionItemTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN

  defp model(expression, type \\ "") do
    """
    <definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" id="defs" name="Example" namespace="urn:example">
      <itemDefinition id="t" name="Transform">
        <functionItem id="sig" outputTypeRef="number"><parameters id="p" name="input" typeRef="string"/></functionItem>
      </itemDefinition>
      <itemDefinition id="nested" name="Record" isCollection="1">
        <itemComponent name="f"><functionItem outputTypeRef="number"><parameters name="value" typeRef="string"/></functionItem></itemComponent>
      </itemDefinition>
      <itemDefinition name="Function Count"><typeRef>number</typeRef></itemDefinition>
      <decision id="d" name="Result"><variable name="Result" #{type}/>
        <literalExpression><text>#{expression}</text></literalExpression>
      </decision>
    </definitions>
    """
  end

  test "function signatures and nested parameters round-trip without synthetic type references" do
    assert {:ok, m} = DMN.load_xml(model(~s|(function(x:string) 42) instance of Transform|))
    assert {:ok, true} = DMN.evaluate(m, "Result")
    assert {:ok, xml} = DMN.encode_xml(m)
    assert xml =~ "functionItem"
    refute xml =~ "function:"
    assert {:ok, loaded} = DMN.load_xml(xml)
    assert m.item_definitions == loaded.item_definitions
    assert {:ok, true} = DMN.evaluate(loaded, "Result")
  end

  test "item types depend on their structure, not the spelling of their names" do
    for {expression, expected} <- [
          {"1 instance of Function Count", true},
          {"(function(x:number) 42) instance of Transform", false},
          {"(function(x:string) true) instance of Transform", false},
          {"[{f:function(x:string) 42}] instance of Record", true},
          {"[{f:function(x:number) 42}] instance of Record", false},
          {"[{other:1}] instance of Record", false}
        ] do
      assert {:ok, m} = DMN.load_xml(model(expression))
      assert {:ok, ^expected} = DMN.evaluate(m, "Result"), expression
    end
  end

  test "a number is not a function returning a number" do
    assert {:ok, m} = DMN.load_xml(model("42", ~s|typeRef="Transform"|))
    assert {:ok, nil} = DMN.evaluate(m, "Result", %{}, on_diagnostic: &send(self(), &1))
    assert_received %{operation: :result_binding}
  end
end
