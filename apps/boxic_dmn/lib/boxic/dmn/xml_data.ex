defmodule Boxic.DMN.XMLData do
  @moduledoc """
  Maps XML instance data into a FEEL context under DMN 1.6 Tables 71 and 72.

  Table 71 uses local names for unambiguous keys. Where different lexical
  XML names would share a key in the same context, keep their prefixes as
  described in §10.3.3. The mapping never expands prefixes to namespace IRIs.
  Only occurrences of the same lexical element name form a repeated value.

  Type paths use the resulting keys, with "@" before attribute names, e.g.
  `["order", "a:price"]` or `["order", "@b:id"]` in a collision. Values
  otherwise remain strings. No external schema is fetched.
  """
  alias Boxic.DMN.XML.{Element, Tree}

  @type atomic :: :string | :number | :date | :date_time | :time | :duration | :boolean
  @type types :: %{optional([String.t()]) => atomic() | {:list, atomic()}}

  @doc """
  Returns a context keyed by the root element.

      iex> Boxic.DMN.XMLData.context("<order><units>2</units></order>", %{["order","units"] => :number})
      {:ok, %{"order" => %{"units" => Decimal.new("2")}}}
  """
  @spec context(binary(), types()) :: {:ok, map()} | {:error, term()}
  def context(xml, types \\ %{}) when is_binary(xml) and is_map(types) do
    with {:ok, root} <- Tree.parse(xml) do
      key = local(root.name)
      {:ok, %{key => element_value(root, [key], types)}}
    end
  catch
    {:mapping_error, reason} -> {:error, reason}
  end

  # Distinguish aliases even when they refer to the same namespace. Repeating
  # an identical lexical name alone does not require a qualified key.
  defp context_keys(attrs, elements) do
    names = Enum.map(attrs, &elem(&1, 0)) ++ Enum.map(elements, & &1.name)

    names
    |> Enum.uniq()
    |> Enum.group_by(&local/1)
    |> Enum.flat_map(fn
      {key, [name]} -> [{name, key}]
      {_, names} -> Enum.map(names, &{&1, &1})
    end)
    |> Map.new()
  end

  defp children(elements, path, types, keys) do
    elements
    |> Enum.group_by(&Map.fetch!(keys, &1.name))
    |> Map.new(fn {key, items} ->
      values = Enum.map(items, &element_value(&1, path ++ [key], types))

      case values do
        [single] -> {key, single}
        many -> {key, many}
      end
    end)
  end

  defp element_value(node, path, types) do
    attrs =
      Enum.reject(node.attrs, fn {name, _} ->
        name == "xmlns" or String.starts_with?(name, "xmlns:")
      end)

    elements = Enum.filter(node.children, &is_struct(&1, Element))
    keys = context_keys(attrs, elements)
    text = for {:text, s} <- node.children, into: "", do: s

    cond do
      elements != [] and String.trim(text) != "" ->
        throw({:mapping_error, {:mixed_content, path}})

      attrs == [] and elements == [] ->
        if text == "", do: nil, else: value(text, path, types)

      elements == [] and text != "" ->
        Map.put(attributes(attrs, path, types, "@", keys), "$content", value(text, path, types))

      true ->
        Map.merge(
          attributes(attrs, path, types, "", keys),
          children(elements, path, types, keys),
          fn _, _, _ ->
            throw({:mapping_error, {:duplicate_key, path}})
          end
        )
    end
  end

  defp attributes(attrs, path, types, prefix, keys) do
    Enum.reduce(attrs, %{}, fn {name, v}, acc ->
      key = Map.fetch!(keys, name)
      if Map.has_key?(acc, prefix <> key), do: throw({:mapping_error, {:duplicate_key, path}})
      Map.put(acc, prefix <> key, value(v, path ++ ["@" <> key], types))
    end)
  end

  defp local(name), do: List.last(String.split(name, ":"))

  defp value(text, path, types) do
    case Map.get(types, path, :string) do
      {:list, type} -> Enum.map(String.split(text), &convert(&1, type, path))
      type -> convert(text, type, path)
    end
  end

  defp convert(text, :string, _), do: text

  defp convert(text, type, path) do
    case parse(String.trim(text), type) do
      {:ok, value} -> value
      _ -> throw({:mapping_error, {:invalid_value, path}})
    end
  end

  defp parse(text, :number), do: Boxic.FEEL.Numeric.parse(text)

  defp parse(text, :date), do: Date.from_iso8601(text)
  defp parse(text, :date_time), do: Boxic.FEEL.DateTime.parse(text)
  defp parse(text, :time), do: Boxic.FEEL.Time.parse(text)
  defp parse(text, :duration), do: Boxic.FEEL.Duration.parse_iso8601(text)
  defp parse(text, :boolean) when text in ["1", "true"], do: {:ok, true}
  defp parse(text, :boolean) when text in ["0", "false"], do: {:ok, false}
  defp parse(_, _), do: :error
end
