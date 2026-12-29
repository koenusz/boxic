defmodule Boxic.DMN.XML.Schema.Values do
  @moduledoc false

  @xsd "http://www.w3.org/2001/XMLSchema"
  @xml "http://www.w3.org/XML/1998/namespace"
  @xmlns "http://www.w3.org/2000/xmlns/"
  @start Boxic.FEEL.XPathCharacters.shorthand(?i)
  @char Boxic.FEEL.XPathCharacters.shorthand(?c)
  @name Regex.compile!("\\A[#{@start}][#{@char}]*\\z", "u")
  @double ~r/\A(?:NaN|-?INF|[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?)\z/

  def scope(attrs, parent) do
    Enum.reduce(attrs, parent, fn
      {"xmlns", uri}, acc -> bind(acc, "", uri)
      {"xmlns:" <> prefix, uri}, acc -> bind(acc, prefix, uri)
      _, acc -> acc
    end)
  end

  defp bind(acc, "", ""), do: Map.delete(acc, "")
  defp bind(acc, "xml", @xml), do: acc

  defp bind(_, prefix, uri) when prefix in ["xml", "xmlns"] or uri in [@xml, @xmlns, ""],
    do: invalid(:namespace)

  defp bind(acc, prefix, uri), do: Map.put(acc, prefix, uri)

  def attributes(attrs, ns) do
    Enum.reduce(attrs, %{}, fn
      {"xmlns", _}, acc ->
        acc

      {"xmlns:" <> _, _}, acc ->
        acc

      {name, value}, acc ->
        key = if String.contains?(name, ":"), do: expand(name, ns), else: {nil, name}
        if Map.has_key?(acc, key), do: invalid(:duplicate_attribute)
        Map.put(acc, key, value)
    end)
  end

  def expand(name, ns) do
    case :binary.split(name, ":") do
      [local] -> {ns[""], local}
      [prefix, local] -> {Map.get(ns, prefix) || invalid(:unbound_prefix), local}
    end
  end

  def qname(value, ns) do
    name = trim(value)
    Enum.each(:binary.split(name, ":"), &ncname/1)
    expand(name, ns)
  end

  defp ncname(value) do
    unless ncname?(value), do: invalid(:invalid_name)
  end

  defp ncname?(value), do: not String.contains?(value, ":") and Regex.match?(@name, value)

  defp trim(value), do: :string.trim(value, :both, ~c" \r\n\t")

  def check({@xsd, "ID"}, value, _, ids) do
    id = trim(value)
    ncname(id)
    if MapSet.member?(ids, id), do: invalid(:duplicate_id)
    MapSet.put(ids, id)
  end

  def check(type, value, ns, ids) do
    unless valid?(type, value, ns), do: invalid(:invalid_value)
    ids
  end

  defp valid?({@xsd, "string"}, _, _), do: true
  defp valid?({@xsd, "anyURI"}, value, _), do: valid_uri?(trim(value))
  defp valid?({@xsd, "boolean"}, value, _), do: trim(value) in ~w(true false 0 1)
  defp valid?({@xsd, "double"}, value, _), do: Regex.match?(@double, trim(value))
  defp valid?({@xsd, "IDREF"}, value, _), do: ncname?(trim(value))
  defp valid?({@xsd, "QName"}, value, ns), do: is_tuple(qname(value, ns))
  defp valid?({:enum, choices}, value, _), do: value in choices

  defp valid?({:integer, low, high}, value, _) do
    # The only integer restriction in the packaged schemas is DC's RGB.
    case trim(value) do
      <<sign, rest::binary>> when sign in [?+, ?-] -> bounded?(rest, sign, low, high)
      digits -> bounded?(digits, ?+, low, high)
    end
  end

  defp bounded?("", _, _, _), do: false

  defp bounded?(digits, sign, low, high) do
    significant = String.trim_leading(digits, "0")

    case significant do
      "" ->
        low <= 0 and high >= 0

      text when byte_size(text) <= 3 ->
        sign == ?+ and Regex.match?(~r/\A[0-9]+\z/, text) and String.to_integer(text) in low..high

      _ ->
        false
    end
  end

  defp valid_uri?(value) do
    not Regex.match?(~r/%(?![0-9a-fA-F]{2})|#.*#/s, value) and
      match?({:ok, _}, URI.new(URI.encode(value)))
  end

  def invalid(reason), do: throw({:schema_error, reason})
end
