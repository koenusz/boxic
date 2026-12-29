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
    map_document(xml, types, :local)
  end

  @doc """
  Uses the qualified FEEL spelling in DMN 1.6 §10.3.3.3.3. Each explicit XML
  prefix is retained with a `$` separator, even when the local name is unique.
  Use these keys in type paths as well. A default namespace adds no prefix.

      iex> xml = ~s|<p:e xmlns:p="urn:demo">7</p:e>|
      iex> Boxic.DMN.XMLData.qualified_context(xml, %{["p$e"] => :number})
      {:ok, %{"p$e" => Decimal.new("7")}}
  """
  @spec qualified_context(binary(), types()) :: {:ok, map()} | {:error, term()}
  def qualified_context(xml, types \\ %{}) when is_binary(xml) and is_map(types) do
    map_document(xml, types, :qualified)
  end

  defp map_document(xml, types, mode) do
    with {:ok, root} <- Tree.parse(xml) do
      key = if mode == :qualified, do: qualified(root.name), else: local(root.name)
      {:ok, %{key => element_value(root, [key], {mode, types})}}
    end
  catch
    {:mapping_error, reason} -> {:error, reason}
  end

  defp qualified(name), do: String.replace(name, ":", "$")

  defp context_keys(names, :qualified), do: Map.new(names, &{&1, qualified(&1)})

  # Distinguish aliases even when they refer to the same namespace. Repeating
  # an identical lexical name alone does not require a qualified key.
  defp context_keys(names, :local) do
    names
    |> Enum.uniq()
    |> Enum.group_by(&local/1)
    |> Enum.flat_map(fn
      {key, [name]} -> [{name, key}]
      {_, names} -> Enum.map(names, &{&1, &1})
    end)
    |> Map.new()
  end

  defp children(elements, path, mapping, keys) do
    elements
    |> Enum.group_by(&Map.fetch!(keys, &1.name))
    |> Map.new(fn {key, items} ->
      values = Enum.map(items, &element_value(&1, path ++ [key], mapping))

      case values do
        [single] -> {key, single}
        many -> {key, many}
      end
    end)
  end

  defp element_value(node, path, {mode, _} = mapping) do
    attrs =
      Enum.reject(node.attrs, fn {name, _} ->
        name == "xmlns" or String.starts_with?(name, "xmlns:")
      end)

    elements = Enum.filter(node.children, &is_struct(&1, Element))
    names = Enum.map(attrs, &elem(&1, 0)) ++ Enum.map(elements, & &1.name)
    keys = context_keys(names, mode)
    text = for {:text, s} <- node.children, into: "", do: s

    cond do
      elements != [] and String.trim(text) != "" ->
        throw({:mapping_error, {:mixed_content, path}})

      attrs == [] and elements == [] ->
        if text == "", do: nil, else: value(text, path, mapping)

      elements == [] and text != "" ->
        Map.put(
          attributes(attrs, path, mapping, "@", keys),
          "$content",
          value(text, path, mapping)
        )

      true ->
        Map.merge(
          attributes(attrs, path, mapping, "", keys),
          children(elements, path, mapping, keys),
          fn _, _, _ ->
            throw({:mapping_error, {:duplicate_key, path}})
          end
        )
    end
  end

  defp attributes(attrs, path, mapping, prefix, keys) do
    Enum.reduce(attrs, %{}, fn {name, v}, acc ->
      key = Map.fetch!(keys, name)
      if Map.has_key?(acc, prefix <> key), do: throw({:mapping_error, {:duplicate_key, path}})
      Map.put(acc, prefix <> key, value(v, path ++ ["@" <> key], mapping))
    end)
  end

  defp local(name), do: List.last(String.split(name, ":"))

  defp value(text, path, {_, types}) do
    case Map.get(types, path, :string) do
      # XML Schema lists use only tab, LF, CR and SPACE as separators.
      # Unicode spaces such as NBSP can belong to a string item.
      {:list, type} ->
        Enum.map(String.split(text, ~r/[ \t\r\n]+/, trim: true), &convert(&1, type, path))

      type ->
        convert(text, type, path)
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

  defp parse(text, :date), do: Boxic.FEEL.DateTime.parse_date(text)
  defp parse(text, :date_time), do: Boxic.FEEL.DateTime.parse(text)
  defp parse(text, :time), do: Boxic.FEEL.Time.parse(text)
  defp parse(text, :duration), do: Boxic.FEEL.Duration.parse_iso8601(text)
  defp parse(text, :boolean) when text in ["1", "true"], do: {:ok, true}
  defp parse(text, :boolean) when text in ["0", "false"], do: {:ok, false}
  defp parse(_, _), do: :error
end
