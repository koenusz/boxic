defmodule Boxic.DMN.XMLData do
  @moduledoc """
  Maps XML instance data into a FEEL context under DMN 1.6 Tables 71 and 72.

  Keys are local names. Values remain strings unless a caller provides schema
  types by path. Use "@name" for attribute paths. No external schema is fetched.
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
      {:ok, children([root], [], types)}
    end
  catch
    {:mapping_error, reason} -> {:error, reason}
  end

  defp children(elements, path, types) do
    elements
    |> Enum.group_by(&local(&1.name))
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
    text = for {:text, s} <- node.children, into: "", do: s

    cond do
      elements != [] and String.trim(text) != "" ->
        throw({:mapping_error, {:mixed_content, path}})

      attrs == [] and elements == [] ->
        if text == "", do: nil, else: value(text, path, types)

      elements == [] and text != "" ->
        Map.put(attributes(attrs, path, types, "@"), "$content", value(text, path, types))

      true ->
        Map.merge(attributes(attrs, path, types, ""), children(elements, path, types), fn _,
                                                                                          _,
                                                                                          _ ->
          throw({:mapping_error, {:duplicate_key, path}})
        end)
    end
  end

  defp attributes(attrs, path, types, prefix) do
    Enum.reduce(attrs, %{}, fn {name, v}, acc ->
      key = local(name)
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

  defp parse(text, :number) do
    case Decimal.parse(text) do
      {%Decimal{coef: n} = number, ""} when is_integer(n) -> {:ok, number}
      _ -> :error
    end
  end

  defp parse(text, :date), do: Date.from_iso8601(text)
  defp parse(text, :date_time), do: Boxic.FEEL.DateTime.parse(text)
  defp parse(text, :time), do: Boxic.FEEL.Time.parse(text)
  defp parse(text, :duration), do: Boxic.FEEL.Duration.parse_iso8601(text)
  defp parse(text, :boolean) when text in ["1", "true"], do: {:ok, true}
  defp parse(text, :boolean) when text in ["0", "false"], do: {:ok, false}
  defp parse(_, _), do: :error
end
