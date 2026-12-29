# Run from the umbrella root with MIX_ENV=test mix run compatibility/level3/check_review.exs
# The expected values are fixed independently of the observed results.
Logger.configure(level: :error)

defmodule Boxic.LevelThreeReview do
  alias Boxic.DMN

  def model(body),
    do:
      ~s|<definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" namespace="urn:s" name="M">#{body}</definitions>|

  def decision(body),
    do: ~s|<decision id="c" name="Total"><variable name="Total"/>#{body}</decision>|

  def literal(expr), do: "<literalExpression><text>#{expr}</text></literalExpression>"

  def evaluate(body, inputs \\ %{}, options \\ []) do
    xml = model(body)
    :ok = DMN.Document.validate(xml)
    {:ok, m} = DMN.load_xml(xml)
    DMN.evaluate(m, "Total", inputs, options)
  end

  def check(id, expected, actual) do
    pass = expected == actual

    IO.puts(
      "#{if pass, do: "PASS", else: "FAIL"} #{id} expected #{inspect(expected)} got #{inspect(actual)}"
    )

    if !pass, do: Process.put(:failed, Process.get(:failed, 0) + 1)
    Process.put(:total, Process.get(:total, 0) + 1)
  end

  def run do
    n = &Decimal.new/1

    for {id, inputs} <- [{"a", %{}}, {"B", %{}}, {"a", %{"A" => n.(80)}}] do
      body = """
      <decision id="#{id}" name="A"><variable name="A" typeRef="number"/>#{literal("1")}</decision>
      <decision id="b" name="B"><variable name="B" typeRef="number"/>#{literal("2")}</decision>
      <decision id="c" name="Total"><variable name="Total" typeRef="number"/>
      <informationRequirement><requiredDecision href="##{id}"/></informationRequirement>
      <informationRequirement><requiredDecision href="#b"/></informationRequirement>
      #{literal("A+B")}</decision>
      """

      check("D1 id=#{id} inputs=#{inspect(inputs)}", {:ok, n.(3)}, evaluate(body, inputs))
    end

    for {a, b} <- [{"1", "2"}, {"1", "A + 1"}, {"B - 1", "2"}] do
      row = """
      <decisionTable><output name="A" typeRef="number"/><output name="B" typeRef="number"/>
      <rule><outputEntry><text>#{a}</text></outputEntry><outputEntry><text>#{b}</text></outputEntry></rule></decisionTable>
      """

      check("D2 #{a}, #{b}", {:ok, %{"A" => n.(1), "B" => n.(2)}}, evaluate(decision(row)))
    end

    relation = """
    <relation><column name="A" typeRef="number"/><column name="B" typeRef="number"/>
    <row>#{literal("1")}#{literal("A+1")}</row></relation>
    """

    check("D2 relation", {:ok, [%{"A" => n.(1), "B" => n.(2)}]}, evaluate(decision(relation)))

    for {src, pred, expected} <- [
          {"[{item:1},{item:2}]", "item=1", [%{"item" => n.(1)}]},
          {"[{x:1,y:2},{x:null,y:3}]", "x &lt; 2", [%{"x" => n.(1), "y" => n.(2)}]}
        ] do
      check("D3 textual #{pred}", {:ok, expected}, evaluate(decision(literal("#{src}[#{pred}]"))))

      check(
        "D3 boxed #{pred}",
        {:ok, expected},
        evaluate(
          decision("<filter><in>#{literal(src)}</in><match>#{literal(pred)}</match></filter>")
        )
      )
    end

    for mode <- [:strict, :lenient] do
      Process.put(:events, [])

      actual =
        evaluate(decision(literal("[1,2,3][item > 1]")), %{},
          error_mode: mode,
          on_diagnostic: fn event -> Process.put(:events, [event | Process.get(:events)]) end
        )

      check("F1 #{mode}", {{:ok, [n.(2), n.(3)]}, []}, {actual, Process.get(:events)})
    end

    for {id, expr, expected} <- [
          {"F2", ~S|string(@"P3M" / 3)|, "P1M"},
          {"F2", ~S|@"PT3S" / 3 = @"PT1S"|, true},
          {"F3", ~S|string(@"2026-01-02T03:04:05.75@Europe/Paris" + @"PT0S")|,
           "2026-01-02T03:04:05.75@Europe/Paris"},
          {"F3", ~S|string(@"2026-01-02T03:04:00@Europe/Paris" - @"PT0.5S")|,
           "2026-01-02T03:03:59.5@Europe/Paris"},
          {"F4", ~S|date and time(@"2024-01-01", @"00:00:00", "+14:30")|, nil},
          {"F4", ~S|@"999999999-12-31T23:59:59Z" + @"PT1S"|, nil},
          {"F4", ~S|@"999999999-12-31" + @"P1D"|, nil},
          {"F5", "false < true", nil},
          {"F5", ~S|"a" < "a\u0000"|, false},
          {"F6", ~S|list contains(list:[null])|, true},
          {"F6", ~S|list contains(list:[null],element:null)|, true},
          {"F6", ~S|insert before(list:[1],position:1)|, [nil, n.(1)]},
          {"F7", ~S|list replace(["abc","xyz"], starts with, "a")|, ["a", "xyz"]},
          {"F7", ~S|list replace(["abc","xyz"], function(x,y) starts with(x,y), "a")|,
           ["a", "xyz"]},
          {"F7", ~S|list replace(2,function(x,y) x < y,5)|, [n.(5)]},
          {"F8", "1e-6176 / 10", nil},
          {"F8", "1e-6176 * 0.1", nil},
          {"F9", "modulo(1e34,6) = 4", true},
          {"F9", "modulo(-1e34,6) = 2", true},
          {"F9", "even(1e35)", true},
          {"F9", "floor(9.98e40) = 9.98e40", true},
          {"X1", ~S|date("2025-01-01Z")|, ~D[2025-01-01]},
          {"X1", ~S|date("10000-01-01")|, Date.new!(10000, 1, 1)}
        ] do
      check("#{id} #{expr}", {:ok, expected}, Boxic.FEEL.evaluate(expr))
    end

    check(
      "X1 XML date",
      {:ok, %{"d" => Date.new!(10000, 1, 1)}},
      DMN.XMLData.context("<d>10000-01-01</d>", %{["d"] => :date})
    )

    for {label, body} <- [
          {"annotation",
           decision(
             "<decisionTable><output/><annotation/><rule><outputEntry><text>2</text></outputEntry><annotationEntry><text>Note</text></annotationEntry></rule></decisionTable>"
           )},
          {"association",
           decision(literal("1")) <>
             ~s|<association><sourceRef href="#c"/><targetRef href="#bogus"/></association>|},
          {"type",
           ~s|<itemDefinition name="X"><typeRef>other.Missing</typeRef></itemDefinition><decision id="e" name="Result"><variable name="Result" typeRef="X"/>#{literal("2")}</decision>|}
        ] do
      check("V1 #{label}", true, match?({:error, _}, DMN.Document.validate(model(body))))
    end

    for prefix <- ["d", "d·m"] do
      xml =
        ~s|<#{prefix}:definitions xmlns:#{prefix}="https://www.omg.org/spec/DMN/20240513/MODEL/" namespace="urn:test" name="Audit"><#{prefix}:decision name="Rating"><#{prefix}:variable name="Rating"/></#{prefix}:decision></#{prefix}:definitions>|

      :ok = DMN.Document.validate(xml)
      check("V2 prefix #{prefix}", :ok, elem(DMN.View.html(xml), 0))
    end

    entry =
      ~s|<outputEntry expressionLanguage="https://www.omg.org/spec/DMN/20240513/B-FEEL/"><text>"a" = 1</text></outputEntry>|

    check(
      "B1 dialect override",
      {:ok, false},
      evaluate(decision("<decisionTable><output/><rule>#{entry}</rule></decisionTable>"))
    )

    IO.puts(
      "#{Process.get(:failed, 0)} failures in #{Process.get(:total)} checks including controls"
    )

    if Process.get(:failed, 0) > 0, do: System.halt(1)
  end
end

Boxic.LevelThreeReview.run()
