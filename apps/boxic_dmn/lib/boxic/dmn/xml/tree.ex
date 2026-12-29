defmodule Boxic.DMN.XML.Tree do
  @moduledoc false
  alias Boxic.DMN.XML.{Element, SchemaValidator}

  # SAX keeps application-defined element and attribute names out of the atom table.
  def parse(xml) when is_binary(xml) do
    with :ok <- SchemaValidator.validate_safety(xml),
         true <- String.valid?(xml) and not String.contains?(xml, <<0>>),
         {:ok, {[], [], _, %Element{} = root}, rest} <-
           :xmerl_sax_parser.stream(xml, [
             :skip_external_dtd,
             event_fun: &event/3,
             event_state: {[], [], 0, nil}
           ]),
         true <- String.trim(rest) == "" do
      {:ok, root}
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_xml}
    end
  rescue
    _ -> {:error, :invalid_xml}
  catch
    _, _ -> {:error, :invalid_xml}
  end

  defp event({:startPrefixMapping, prefix, uri}, _, {stack, ns, n, root}) do
    key = if prefix == [], do: "xmlns", else: "xmlns:" <> to_string(prefix)
    {stack, [{key, to_string(uri)} | ns], n, root}
  end

  defp event({:startElement, _, _, {prefix, name}, attrs}, _, {stack, ns, n, nil}) do
    count = n + 1 + length(attrs) + length(ns)
    if length(stack) >= 256 or count > 100_000, do: throw(:xml_limit)
    attrs = Enum.map(attrs, fn {_, p, k, v} -> {qname(p, k), to_string(v)} end)
    element = %Element{name: qname(prefix, name), attrs: Enum.reverse(ns, attrs)}
    {[element | stack], [], count, nil}
  end

  defp event({:endElement, _, _, _}, _, {[top | rest], [], n, nil}) do
    element = %{top | children: ordered_children(top.children)}

    case rest do
      [] -> {[], [], n, element}
      [parent | tail] -> {[%{parent | children: [element | parent.children]} | tail], [], n, nil}
    end
  end

  defp event({kind, text}, _, {[top | rest], ns, n, nil})
       when kind in [:characters, :ignorableWhitespace] do
    if n >= 100_000, do: throw(:xml_limit)
    child = {:text, to_string(text)}
    {[%{top | children: [child | top.children]} | rest], ns, n + 1, nil}
  end

  defp event({:startDTD, _, _, _}, _, _), do: throw(:doctype_forbidden)
  defp event(_, _, state), do: state

  # SAX may split text at entity, CDATA, comment or buffer boundaries.
  # Join each run once so the public tree is independent of those boundaries.
  defp ordered_children(reversed) do
    reversed
    |> Enum.reverse()
    |> Enum.chunk_by(&match?({:text, _}, &1))
    |> Enum.flat_map(fn
      [{:text, _} | _] = run -> [{:text, Enum.map_join(run, &elem(&1, 1))}]
      elements -> elements
    end)
  end

  defp qname([], name), do: to_string(name)
  defp qname(prefix, name), do: to_string(prefix) <> ":" <> to_string(name)
end
