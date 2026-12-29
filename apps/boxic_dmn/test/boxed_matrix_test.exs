defmodule Boxic.DMN.BoxedMatrixTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN

  defp literal(value), do: "<literalExpression><text>#{value}</text></literalExpression>"

  defp wrappers(x) do
    [
      {"Context", "<context><contextEntry>#{x}</contextEntry></context>", :same},
      {"List", "<list>#{x}</list>", :list},
      {"Relation", ~s|<relation><column name="col"/><row>#{x}</row></relation>|, :row},
      {"If",
       "<conditional><if>#{literal(true)}</if><then>#{x}</then><else>#{literal("1/0")}</else></conditional>",
       :same},
      {"For", ~s|<for iteratorVariable="n"><in>#{literal("[1]")}</in><return>#{x}</return></for>|,
       :list},
      {"Function", "<invocation><functionDefinition>#{x}</functionDefinition></invocation>",
       :same},
      {"Argument",
       ~s|<invocation><functionDefinition><formalParameter name="v"/>#{literal("v")}</functionDefinition><binding><parameter name="v"/>#{x}</binding></invocation>|,
       :same}
    ]
  end

  defp cases do
    t = literal(true)
    one = literal("[1]")

    [
      {"Literal", t, true},
      {"Table",
       "<decisionTable><output/><rule><outputEntry><text>true</text></outputEntry></rule></decisionTable>",
       true},
      {"Some", ~s|<some iteratorVariable="n"><in>#{one}</in><satisfies>#{t}</satisfies></some>|,
       true},
      {"Every",
       ~s|<every iteratorVariable="n"><in>#{one}</in><satisfies>#{t}</satisfies></every>|, true},
      {"Filter", "<filter><in><list>#{t}</list></in><match>#{t}</match></filter>", [true]}
    ] ++ Enum.map(wrappers(t), fn {name, xml, shape} -> {name, xml, shape(shape, true)} end)
  end

  defp shape(:same, value), do: value
  defp shape(:list, value), do: [value]
  defp shape(:row, value), do: [%{"col" => value}]

  test "nested 1.6 expressions preserve values through document round trips and render their logic" do
    for {inner, expr, expected} <- cases() do
      combinations = wrappers(expr)

      decisions =
        Enum.map_join(combinations, fn {name, xml, _} ->
          ~s|<decision id="d#{name}" name="D#{name}"><variable name="D#{name}"/>#{xml}</decision>|
        end)

      xml =
        ~s|<definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" namespace="urn:matrix" name="Matrix">#{decisions}</definitions>|

      assert {:ok, tree} = DMN.Document.read(xml)
      assert {:ok, page} = DMN.View.html(tree)
      refute page =~ "Unspecified"
      assert length(Regex.scan(~r/<article class=logic>/, page)) == length(combinations)
      assert {:ok, saved} = DMN.Document.render(tree)
      assert {:ok, model} = DMN.load_xml(saved)

      for {outer, _, shape} <- combinations do
        result =
          DMN.evaluate(model, "D" <> outer, %{},
            on_diagnostic: fn e -> flunk(inspect({inner, outer, e})) end
          )

        assert result == {:ok, shape(shape, expected)}, inspect({inner, outer, result})
      end
    end
  end
end
