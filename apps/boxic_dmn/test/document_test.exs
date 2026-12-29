defmodule Boxic.DMN.DocumentTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN.{Document, XMLData}
  import Boxic.DMN.Document, only: [element: 1, element: 2, element: 3]
  doctest XMLData
  @ns "https://www.omg.org/spec/DMN/20240513/MODEL/"

  test "create and view authority, decision logic, owner and performance associations" do
    decision =
      element("decision", [{"name", "Approve"}, {"id", "d"}], [
        element("variable", [{"name", "Approve"}, {"typeRef", "boolean"}]),
        element("authorityRequirement", [], [element("requiredAuthority", [{"href", "#policy"}])]),
        element("decisionOwner", [{"href", "#team"}]),
        element("literalExpression", [], [element("text", [], [{:text, "2 < 3"}])])
      ])

    root =
      element(
        "definitions",
        [{"xmlns", @ns}, {"name", "Policy & review"}, {"namespace", "urn:policy"}],
        [
          decision,
          element("knowledgeSource", [{"id", "policy"}, {"name", "Policy"}], [
            element("owner", [{"href", "#team"}])
          ]),
          element("organizationUnit", [{"id", "team"}, {"name", "Review"}], [
            element("decisionOwned", [{"href", "#d"}])
          ]),
          element("performanceIndicator", [{"name", "Rate"}], [
            element("impactingDecision", [{"href", "#d"}])
          ])
        ]
      )

    assert {:ok, xml} = Document.render(root)
    assert {:ok, ^root} = Document.read(xml)

    assert {:error, _} =
             Document.render(%{root | attrs: List.keydelete(root.attrs, "namespace", 0)})

    assert {:error, _} = Document.render(%{root | children: [element("decision/>")]})
    assert {:error, _} = Document.read(~s|<decision xmlns="#{@ns}" name="D"/>|)
  end

  test "comments and CDATA boundaries do not split logical text" do
    xml =
      ~s|<definitions xmlns="#{@ns}" name="D" namespace="urn:d"><description>a<!--skip-->b<![CDATA[<]]>c</description></definitions>|

    assert {:ok, tree} = Document.read(xml)
    assert [%{children: [{:text, "ab<c"}]}] = tree.children
    assert {:ok, encoded} = Document.render(tree)
    assert {:ok, ^tree} = Document.read(encoded)
  end

  test "an empty string attribute is distinct from an empty element" do
    assert {:ok, %{"e" => %{"a" => "", "child" => nil}}} =
             XMLData.context(~s|<e a=""><child/></e>|)
  end

  test "XML values project as typed lists and contexts" do
    xml = """
    <Context xmlns:p="urn:people">
      <p:Employee id="7"><salary>100</salary></p:Employee>
      <Customer>one</Customer><Customer>two</Customer>
      <note lang="en">A &amp; B</note><empty/><codes>1 2</codes>
    </Context>
    """

    assert {:ok, %{"Context" => data} = ctx} =
             XMLData.context(xml, %{
               ["Context", "Employee", "salary"] => :number,
               ["Context", "codes"] => {:list, :number}
             })

    assert data["Employee"]["id"] == "7"
    assert data["Customer"] == ["one", "two"]
    assert data["note"] == %{"@lang" => "en", "$content" => "A & B"}
    assert Map.fetch!(data, "empty") == nil

    assert {:ok, Decimal.new(103)} ==
             Boxic.FEEL.evaluate("Context.Employee.salary + sum(Context.codes)", ctx)
  end

  test "typed XML temporal values and invalid inputs" do
    for {type, input, kind} <- [
          {:date, "2026-03-14", Date},
          {:date_time, "2026-03-14T11:00:00", Boxic.FEEL.DateTime},
          {:time, "11:00:00", Boxic.FEEL.Time},
          {:duration, "P2D", Boxic.FEEL.Duration}
        ] do
      assert {:ok, %{"v" => value}} = XMLData.context("<v>#{input}</v>", %{["v"] => type})
      assert is_struct(value, kind)
    end

    assert {:error, {:invalid_value, ["v"]}} = XMLData.context("<v>abc</v>", %{["v"] => :number})

    for xml <- [
          "<!DOCTYPE x><x/>",
          "<x/><y/>",
          "<x>",
          "<x a='a'><a/></x>",
          String.duplicate("<x>", 257) <> String.duplicate("</x>", 257)
        ] do
      assert {:error, _} = XMLData.context(xml)
    end
  end
end
