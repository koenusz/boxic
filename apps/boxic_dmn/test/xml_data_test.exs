defmodule Boxic.DMN.XMLDataTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN
  alias Boxic.DMN.XMLData

  test "Table 71 keeps unambiguous local names and preserves repeated element order" do
    xml = """
    <p:order xmlns:p="urn:one" xmlns:q="urn:two">
      <q:empty/><p:price>1</p:price><p:price>2</p:price>
      <p:other><q:price>3</q:price></p:other>
    </p:order>
    """

    assert {:ok, %{"order" => order}} = XMLData.context(xml)
    assert order == %{"empty" => nil, "price" => ["1", "2"], "other" => %{"price" => "3"}}
  end

  test "§10.3.3 distinguishes prefixes, even aliases of one IRI, within each context" do
    for ns <- ["urn:one", "urn:two"] do
      xml = """
      <order xmlns:p="urn:one" xmlns:q="#{ns}">
        <p:price>7</p:price><q:price>nine</q:price><price>3</price><p:price>8</p:price>
        <other><p:price>one</p:price></other>
      </order>
      """

      types = %{["order", "p:price"] => :number, ["order", "price"] => :number}
      assert {:ok, %{"order" => order}} = XMLData.context(xml, types)

      assert order == %{
               "p:price" => [Decimal.new(7), Decimal.new(8)],
               "q:price" => "nine",
               "price" => Decimal.new(3),
               "other" => %{"price" => "one"}
             }
    end
  end

  test "attribute paths and mixed element and attribute keys retain the distinguishing prefix" do
    xml = """
    <order xmlns:p="urn:one" xmlns:q="urn:two" p:id="7">
      <q:id>item</q:id><note p:id="true" q:id="x">text</note>
    </order>
    """

    types = %{["order", "@p:id"] => :number, ["order", "note", "@p:id"] => :boolean}
    assert {:ok, %{"order" => order}} = XMLData.context(xml, types)

    assert order == %{
             "p:id" => Decimal.new(7),
             "q:id" => "item",
             "note" => %{"@p:id" => true, "@q:id" => "x", "$content" => "text"}
           }

    assert {:error, {:duplicate_key, ["e"]}} =
             XMLData.context(~s|<e xmlns:p="urn:p" p:id="x"><p:id>y</p:id></e>|)
  end

  test "§10.4 service consumes a typed XML context with colliding local names" do
    model_xml = """
    <definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" name="Cart" namespace="urn:cart">
      <inputData id="input" name="order"><variable name="order"/></inputData>
      <decision id="first" name="First"><variable name="First" typeRef="number"/>
        <informationRequirement><requiredInput href="#input"/></informationRequirement>
        <literalExpression><text>get value(order, "a:price")</text></literalExpression>
      </decision>
      <decision id="total" name="Total"><variable name="Total" typeRef="number"/>
        <informationRequirement><requiredInput href="#input"/></informationRequirement>
        <informationRequirement><requiredDecision href="#first"/></informationRequirement>
        <literalExpression><text>First + get value(order, "b:price")</text></literalExpression>
      </decision>
      <decisionService id="service" name="Quote"><variable name="Quote"/>
        <outputDecision href="#total"/><encapsulatedDecision href="#first"/><inputData href="#input"/>
      </decisionService>
    </definitions>
    """

    xml =
      ~s|<order xmlns:a="urn:a" xmlns:b="urn:b"><a:price>7</a:price><b:price>5</b:price></order>|

    types = %{["order", "a:price"] => :number, ["order", "b:price"] => :number}
    assert {:ok, data} = XMLData.context(xml, types)
    assert :ok = DMN.Document.validate(model_xml)
    assert {:ok, model} = DMN.load_xml(model_xml)
    assert {:ok, Decimal.new(12)} == DMN.evaluate_service(model, "Quote", data)
  end

  test "§10.3.3.3.3 qualified salary path retains the lexical prefix" do
    xml = """
    <Context xmlns:tns="http://www.example.org" xmlns="http://www.example.org">
      <tns:Employee><tns:salary>13000</tns:salary></tns:Employee>
      <Customer><loyalty_level>gold</loyalty_level><credit_limit>10000</credit_limit></Customer>
      <Customer><loyalty_level>gold</loyalty_level><credit_limit>20000</credit_limit></Customer>
      <Customer><loyalty_level>silver</loyalty_level><credit_limit>5000</credit_limit></Customer>
    </Context>
    """

    types = %{
      ["Context", "tns$Employee", "tns$salary"] => :number,
      ["Context", "Customer", "credit_limit"] => :number
    }

    assert {:ok, ctx} = XMLData.qualified_context(xml, types)

    assert {:ok, Decimal.new(13_000)} ==
             Boxic.FEEL.evaluate("Context.tns$Employee.tns$salary", ctx)

    assert {:ok, Decimal.new(35_000)} ==
             Boxic.FEEL.evaluate("sum(Context.Customer.credit_limit)", ctx)

    assert {:ok, local} = XMLData.context(xml)
    assert {:ok, "13000"} = Boxic.FEEL.evaluate("Context.Employee.salary", local)
  end

  test "qualified names keep aliases, attributes and projections distinct" do
    xml = """
    <p:Root xmlns:p="urn:x" xmlns:q="urn:x">
      <p:item p:id="1" q:id="2"/><p:item p:id="3" q:id="4"/><q:item>five</q:item>
    </p:Root>
    """

    assert {:ok, ctx} =
             XMLData.qualified_context(xml, %{["p$Root", "p$item", "@q$id"] => :number})

    assert {:ok, ["1", "3"]} = Boxic.FEEL.evaluate("p$Root.p$item.p$id", ctx)
    assert {:ok, Decimal.new(6)} == Boxic.FEEL.evaluate("sum(p$Root.p$item.q$id)", ctx)
    assert {:ok, "five"} = Boxic.FEEL.evaluate("p$Root.q$item", ctx)
  end

  test "Table 72 projects the same extended dates and offsets as Table 73" do
    for input <- ~w(10000-01-01 -12345-12-31 2025-01-01Z 2024-02-29+14:00) do
      assert {:ok, %Date{} = expected} = Boxic.FEEL.evaluate("date(d)", %{"d" => input})
      assert {:ok, %{"d" => ^expected}} = XMLData.context("<d>#{input}</d>", %{["d"] => :date})
    end

    assert {:error, {:invalid_value, ["d"]}} =
             XMLData.context("<d>2025-01-01+14:30</d>", %{["d"] => :date})
  end

  test "Table 72 separates list items only at XML Schema whitespace" do
    xml = "<d>  Hello\u00A0world&#x9;two&#xA;three&#xD; </d>"

    assert {:ok, %{"d" => ["Hello\u00A0world", "two", "three"]}} =
             XMLData.context(xml, %{["d"] => {:list, :string}})
  end
end
