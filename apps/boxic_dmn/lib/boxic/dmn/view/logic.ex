defmodule Boxic.DMN.View.Logic do
  @moduledoc false
  import Boxic.DMN.XML.Nodes
  import Boxic.DMN.View.Markup

  @expressions ~w(literalExpression decisionTable context invocation relation list functionDefinition encapsulatedLogic conditional filter for some every)
  @operators %{"SUM" => "+", "COUNT" => "#", "MIN" => "<", "MAX" => ">"}

  def render(node, anchor) do
    case expression(node) do
      nil ->
        []

      expr ->
        [
          "<article class=logic><div class=title id=",
          anchor,
          ">",
          escape(name(node)),
          "</div>",
          box(expr, name(node)),
          "</article>"
        ]
    end
  end

  defp expressions(node), do: Enum.filter(children(node), &(kind(&1) in @expressions))
  defp expression(node), do: List.first(expressions(node))
  defp nested(node, title), do: box(expression(node), title)
  defp box(node, title), do: box(kind(node), node, title)
  defp box(nil, _, _), do: "<span class=empty>Unspecified</span>"
  defp box("literalExpression", node, _), do: ["<code>", escape(text(node)), "</code>"]
  defp box("decisionTable", node, title), do: decision_table(node, title)

  defp box("context", node, _) do
    grid(
      for entry <- all(node, "contextEntry") do
        case one(entry, "variable") do
          nil -> wide(nested(entry, ""), 2)
          var -> pair(name(var), nested(entry, name(var)))
        end
      end
    )
  end

  defp box("invocation", node, _) do
    callee = nested(node, "")

    case all(node, "binding") do
      [] ->
        ["<div class=inline>", callee, "()</div>"]

      bindings ->
        grid([
          wide(callee, 2),
          Enum.map(bindings, fn b ->
            param = name(one(b, "parameter"))
            pair(param, nested(b, param))
          end)
        ])
    end
  end

  defp box(tag, node, title) when tag in ["encapsulatedLogic", "functionDefinition"] do
    parameters = Enum.map_join(all(node, "formalParameter"), ", ", &name/1)

    grid(
      [
        pair(String.first(attr(node, "kind") || "FEEL"), ["(", escape(parameters), ")"]),
        wide(nested(node, title), 2)
      ],
      "function"
    )
  end

  defp box("relation", node, _) do
    labels = all(node, "column")

    grid([
      row(Enum.map(labels, &header(name(&1)))),
      Enum.map(all(node, "row"), fn r ->
        row(Enum.map(expressions(r), &cell(box(&1, ""))))
      end)
    ])
  end

  defp box("list", node, _), do: grid(Enum.map(expressions(node), &wide(box(&1, ""), 1)), "items")

  defp box("conditional", node, _) do
    grid(for key <- ~w(if then else), do: pair(key, nested(one(node, key), "")))
  end

  defp box("filter", node, _) do
    grid(
      [
        wide(nested(one(node, "in"), ""), 3),
        row([header("["), cell(nested(one(node, "match"), "")), header("]")])
      ],
      "filter"
    )
  end

  defp box(tag, node, _) when tag in ~w(for some every) do
    last = if tag == "for", do: "return", else: "satisfies"

    grid([
      pair(tag, escape(attr(node, "iteratorVariable"))),
      pair("in", nested(one(node, "in"), "")),
      pair(last, nested(one(node, last), ""))
    ])
  end

  defp grid(content), do: ["<table><tbody>", content, "</tbody></table>"]
  defp grid(content, class), do: ["<table class=", class, "><tbody>", content, "</tbody></table>"]
  defp row(cells), do: ["<tr>", cells, "</tr>"]

  defp wide(content, span),
    do: row(["<td colspan=", Integer.to_string(span), ">", content, "</td>"])

  defp pair(label, content), do: row([header(label), cell(content)])
  defp header(label), do: ["<th>", escape(label), "</th>"]
  defp cell(content), do: ["<td>", content, "</td>"]

  defp decision_table(node, title) do
    hit = String.first(attr(node, "hitPolicy") || "UNIQUE")
    indicator = hit <> Map.get(@operators, attr(node, "aggregation"), "")
    inputs = all(node, "input")
    outputs = all(node, "output")
    notes = all(node, "annotation")

    columns =
      Enum.map(
        inputs,
        &{"in", text(one(&1, "inputExpression")), text(one(&1, "inputValues")), ""}
      ) ++
        Enum.map(outputs, fn out ->
          label = attr(out, "name") || attr(node, "outputLabel") || title
          {"out", label, text(one(out, "outputValues")), text(one(out, "defaultOutputEntry"))}
        end) ++ Enum.map(notes, &{"note", name(&1), "", ""})

    # Figure 8-5. Domains share a second row with their own cell borders.
    # The hit indicator and annotation headings span the full header.
    domains? = Enum.any?(columns, fn {_, _, values, default} -> values != "" or default != "" end)
    span = if domains?, do: " rowspan=2", else: ""

    headings =
      for {class, label, _, _} <- columns do
        [
          "<th class=",
          class,
          if(class == "note", do: span, else: ""),
          ">",
          escape(label),
          "</th>"
        ]
      end

    domains =
      if domains? do
        row(
          for {class, _, values, default} <- columns, class != "note" do
            ["<td class=", class, ">", domain(values, default), "</td>"]
          end
        )
      else
        []
      end

    rows =
      for {rule, i} <- Enum.with_index(all(node, "rule"), 1) do
        row([
          header(Integer.to_string(i)),
          entries(rule, "inputEntry", "in", length(inputs)),
          entries(rule, "outputEntry", "out", length(outputs)),
          entries(rule, "annotationEntry", "note", length(notes))
        ])
      end

    [
      "<table class=rules><thead>",
      row(["<th", span, ">", escape(indicator), "</th>", headings]),
      domains,
      "</thead><tbody>",
      rows,
      "</tbody></table>"
    ]
  end

  defp entries(rule, tag, class, count) do
    values = all(rule, tag)

    for entry <- values ++ List.duplicate(nil, max(0, count - length(values))) do
      ["<td class=", class, "><code>", escape(text(entry)), "</code></td>"]
    end
  end

  defp domain("", ""), do: []
  defp domain(values, ""), do: ["<small>", escape(values), "</small>"]

  defp domain(values, default) do
    ["<small>", highlight(values, String.trim(default)), "</small>"]
  end

  defp highlight("", default), do: ["<u>", escape(default), "</u>"]

  defp highlight(values, default) do
    # Match a whole entry. A quoted comma or nested function argument
    # must never be treated as an output separator.
    positions = separators(values, 0, false, 0, [0]) ++ [byte_size(values) + 1]

    pieces =
      for [start, stop] <- Enum.chunk_every(positions, 2, 1, :discard),
          do: String.trim(binary_part(values, start, stop - start - 1))

    marker = ["<u>", escape(default), "</u>"]

    if default in pieces do
      pieces
      |> Enum.map(fn v -> if v == default, do: marker, else: escape(v) end)
      |> Enum.intersperse(", ")
    else
      [escape(values), " · Default ", marker]
    end
  end

  defp separators(<<>>, _, _, _, acc), do: Enum.reverse(acc)

  defp separators(<<92, _, tail::binary>>, n, true, depth, acc),
    do: separators(tail, n + 2, true, depth, acc)

  defp separators(<<34, tail::binary>>, n, quoted, depth, acc),
    do: separators(tail, n + 1, not quoted, depth, acc)

  defp separators(<<44, tail::binary>>, n, false, 0, acc),
    do: separators(tail, n + 1, false, 0, [n + 1 | acc])

  defp separators(<<c, tail::binary>>, n, false, depth, acc) when c in [40, 91, 123],
    do: separators(tail, n + 1, false, depth + 1, acc)

  defp separators(<<c, tail::binary>>, n, false, depth, acc) when c in [41, 93, 125],
    do: separators(tail, n + 1, false, max(0, depth - 1), acc)

  defp separators(<<_, tail::binary>>, n, quoted, depth, acc),
    do: separators(tail, n + 1, quoted, depth, acc)
end
