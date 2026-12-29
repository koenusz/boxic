defmodule Boxic.DMN.ServiceScopeTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN

  @model "https://www.omg.org/spec/DMN/20240513/MODEL/"
  @remote """
  <definitions xmlns="#{@model}" name="Remote" namespace="urn:remote">
    <itemDefinition name="Amount"><typeRef>number</typeRef></itemDefinition>
    <inputData id="x" name="Price"><variable name="Price" typeRef="Amount"/></inputData>
    <decision id="y" name="Tax"><variable name="Tax" typeRef="Amount"/>
      <literalExpression><text>999</text></literalExpression>
    </decision>
    <decision id="z" name="Total"><variable name="Total" typeRef="Amount"/>
      <informationRequirement><requiredInput href="#x"/></informationRequirement>
      <informationRequirement><requiredDecision href="#y"/></informationRequirement>
      <literalExpression><text>Price + Tax</text></literalExpression>
    </decision>
  </definitions>
  """
  @local """
  <definitions xmlns="#{@model}" name="Local" namespace="urn:local">
    <import namespace="urn:remote" name="store" importType="#{@model}"/>
    <itemDefinition name="Amount"><typeRef>boolean</typeRef></itemDefinition>
    <decision id="flag" name="Flag"><variable name="Flag" typeRef="Amount"/>
      <literalExpression><text>true</text></literalExpression>
    </decision>
    <decisionService id="s" name="Quote"><variable name="Quote"/>
      <outputDecision href="urn:remote#z"/>
      <outputDecision href="#flag"/>
      <inputDecision href="urn:remote#y"/>
      <inputData href="urn:remote#x"/>
    </decisionService>
  </definitions>
  """

  test "§10.4 binds data before decisions, resolving types in each declaring namespace" do
    opts = [imports: %{"urn:remote" => @remote}]
    assert :ok = DMN.Document.validate(@local, opts)
    assert {:ok, model} = DMN.load_xml(@local, opts)
    price = Decimal.new(12)
    tax = Decimal.new(3)

    for args <- [[price, tax], %{"store.Tax" => tax, "store.Price" => price}] do
      assert {:ok, %{"store.Total" => %Decimal{coef: 15}, "Flag" => true}} =
               DMN.evaluate_service(model, "Quote", args)
    end

    assert {:error, {:type_error, "number"}} = DMN.evaluate_service(model, "Quote", [true, tax])
  end
end
