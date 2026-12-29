defmodule Boxic.DMN.XML.Schema.Validator do
  @moduledoc false
  alias Boxic.DMN.XML.{Nodes, Schema}
  alias Boxic.DMN.XML.Schema.Values
  import Boxic.DMN.XML.Schema.Values, only: [invalid: 1]

  @xsi "http://www.w3.org/2001/XMLSchema-instance"
  @xml "http://www.w3.org/XML/1998/namespace"

  def validate(_, profile) when profile not in [:dmn_1_5, :dmn_1_6],
    do: {:error, :unsupported_namespace}

  def validate(root, profile) do
    schema = Schema.rules(profile)
    {key, _, _} = node = prepare(root, %{"xml" => @xml})
    declaration = schema.elements[key] || invalid(:unknown_element)
    validate_node(node, declared(declaration), schema, MapSet.new())
    :ok
  catch
    {:schema_error, reason} -> {:error, reason}
  end

  defp prepare(node, parent) do
    ns = Values.scope(node.attrs, parent)
    {Values.expand(node.name, ns), node, ns}
  end

  defp declared(%{abstract: true}), do: invalid(:abstract_element)
  defp declared(%{type: type}), do: type

  defp validate_node({_, node, ns}, expected, schema, ids) do
    attrs = Values.attributes(node.attrs, ns)
    type = actual_type(attrs[{@xsi, "type"}], expected, ns, schema)

    case Map.get(schema.types, type, type) do
      %{abstract: true} ->
        invalid(:abstract_type)

      %{particles: particles} = rule ->
        ids = attributes(attrs, rule, ns, schema, ids)
        children = content(node, ns, particles)

        case consume(particles, children, schema, ids) do
          {[], ids} -> ids
          _ -> invalid(:unexpected_element)
        end

      :lax ->
        Enum.reduce(Nodes.children(node), ids, fn child, acc ->
          lax(prepare(child, ns), schema, acc)
        end)

      simple ->
        attributes(attrs, %{required: [], attrs: %{}, wildcard: nil}, ns, schema, ids)
        if Nodes.children(node) != [], do: invalid(:unexpected_element)
        Values.check(simple, Nodes.value(node), ns, ids)
    end
  end

  defp actual_type(nil, expected, _, _), do: expected

  defp actual_type(name, expected, ns, schema) do
    actual = Values.qname(name, ns)
    unless derived?(actual, expected, schema), do: invalid(:invalid_type)
    actual
  end

  defp derived?(type, type, _), do: true
  defp derived?(type, :lax, schema), do: Map.has_key?(schema.types, type)

  defp derived?(type, expected, schema) do
    case schema.types[type] do
      %{base: base} when not is_nil(base) -> derived?(base, expected, schema)
      _ -> false
    end
  end

  defp attributes(attrs, rule, ns, schema, ids) do
    for name <- rule.required do
      unless Map.has_key?(attrs, {nil, name}), do: invalid(:missing_attribute)
    end

    Enum.reduce(attrs, ids, fn
      {{nil, name}, value}, acc ->
        type = rule.attrs[name] || invalid(:unexpected_attribute)
        Values.check(Map.get(schema.types, type, type), value, ns, acc)

      {{@xsi, key}, _}, acc when key in ["schemaLocation", "noNamespaceSchemaLocation", "type"] ->
        acc

      {{@xsi, "nil"}, _}, _ ->
        invalid(:not_nillable)

      {{uri, _}, _}, acc when rule.wildcard != nil and uri != rule.wildcard ->
        acc

      _, _ ->
        invalid(:unexpected_attribute)
    end)
  end

  defp content(node, ns, particles) do
    for child <- node.children, reduce: [] do
      acc ->
        case child do
          {:text, text} ->
            if particles == [] or not Regex.match?(~r/\A[ \t\r\n]*\z/, text),
              do: invalid(:unexpected_text)

            acc

          element ->
            [prepare(element, ns) | acc]
        end
    end
    |> Enum.reverse()
  end

  # Match each child once against the ordered content model. A repeated
  # slot becomes optional after its first match. No recursive backtracking.
  defp consume([], children, _, ids), do: {children, ids}

  defp consume([{:choice, choices, optional} | rest], children, schema, ids) do
    branch = Enum.find(choices, &starts?(&1, children, schema))

    cond do
      branch -> consume(branch ++ rest, children, schema, ids)
      optional or Enum.any?(choices, &nullable?/1) -> consume(rest, children, schema, ids)
      true -> invalid(:missing_choice)
    end
  end

  defp consume([{:slot, term, optional, repeat} | rest], children, schema, ids) do
    case match_child(term, children, schema) do
      nil when optional ->
        consume(rest, children, schema, ids)

      nil ->
        invalid(:missing_element)

      type ->
        ids = validate_node(hd(children), type, schema, ids)
        next = if repeat, do: [{:slot, term, true, true} | rest], else: rest
        consume(next, tl(children), schema, ids)
    end
  end

  defp nullable?(slots), do: Enum.all?(slots, fn {:slot, _, optional, _} -> optional end)

  defp starts?([{:slot, term, _, _} | _], children, schema),
    do: match_child(term, children, schema) != nil

  defp match_child(_, [], _), do: nil
  defp match_child({:local, key, type}, [{key, _, _} | _], _), do: type

  defp match_child({:ref, head}, [{key, _, _} | _], schema) do
    if member?(key, head, schema.elements), do: declared(schema.elements[key])
  end

  defp match_child({:other, excluded}, [{{uri, _} = key, _, _} | _], schema)
       when uri != nil and uri != excluded do
    if decl = schema.elements[key], do: declared(decl), else: :lax
  end

  defp match_child(_, _, _), do: nil
  defp member?(head, head, _), do: true

  defp member?(key, head, elements) do
    case elements[key] do
      %{parent: parent} when not is_nil(parent) -> member?(parent, head, elements)
      _ -> false
    end
  end

  defp lax({key, _, _} = node, schema, ids) do
    type = if decl = schema.elements[key], do: declared(decl), else: :lax
    validate_node(node, type, schema, ids)
  end
end
