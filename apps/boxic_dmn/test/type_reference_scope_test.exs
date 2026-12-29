defmodule Boxic.DMN.TypeReferenceScopeTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN

  @model "https://www.omg.org/spec/DMN/20240513/MODEL/"
  defp doc(ns, body),
    do: ~s|<definitions xmlns="#{@model}" name="Model" namespace="#{ns}">#{body}</definitions>|

  defp link(ns, prefix),
    do: ~s|<import name="#{prefix}" namespace="#{ns}" importType="#{@model}"/>|

  defp item(name, type),
    do: ~s|<itemDefinition name="#{name}"><typeRef>#{type}</typeRef></itemDefinition>|

  defp result(type),
    do:
      ~s|<decision id="d" name="Result"><variable name="Result" typeRef="#{type}"/><literalExpression><text>4</text></literalExpression></decision>|

  test "§10.3.1.4–6 type lookup matches the FEEL token sequence in each scope" do
    remote =
      doc("urn:prices", item("Price Scale", "number") <> item("Net Amount", "Price   Scale"))

    opts = [imports: %{"urn:prices" => remote}]

    for type <- ["Price Book.Net Amount", "Price Book.Net   Amount", "Price   Book . Net  Amount"] do
      xml =
        doc(
          "urn:local",
          link("urn:prices", "Price Book") <> item("Price Scale", "boolean") <> result(type)
        )

      assert :ok = DMN.Document.validate(xml, opts)
      assert {:ok, model} = DMN.load_xml(xml, opts)
      assert {:ok, Decimal.new(4)} == DMN.evaluate(model, "Result")
    end
  end

  test "§6.3.3 an import's own default namespace does not displace a direct import" do
    root =
      doc("urn:root", link("urn:middle", "aux") <> link("urn:explicit", "") <> result("Amount"))

    imports = %{
      "urn:middle" => doc("urn:middle", link("urn:deep", "") <> item("Other", "Amount")),
      "urn:deep" => doc("urn:deep", item("Amount", "boolean")),
      "urn:explicit" => doc("urn:explicit", item("Amount", "number"))
    }

    assert :ok = DMN.Document.validate(root, imports: imports)
    assert {:ok, model} = DMN.load_xml(root, imports: imports)
    assert {:ok, Decimal.new(4)} == DMN.evaluate(model, "Result")
    alias_xml = String.replace(root, ~s|typeRef="Amount"|, ~s|typeRef="aux.Other"|)
    assert {:ok, alias_model} = DMN.load_xml(alias_xml, imports: imports)
    assert {:ok, nil} = DMN.evaluate(alias_model, "Result")
  end
end
