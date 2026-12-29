defmodule Boxic.DMN.Imports do
  @moduledoc false
  alias Boxic.DMN.Model
  alias Boxic.FEEL.Names

  def merge(%Model{} = model, candidates) do
    imported_models = imported_closure(model, candidates)
    merged = merge_imported_models(model, imported_models)

    if imported_models == [] do
      merged
    else
      loss = {:resolved_import_graph, "imported models are merged for evaluation only"}

      fidelity =
        case merged.serialization_fidelity do
          :complete -> {:lossy, [loss]}
          {:lossy, losses} -> {:lossy, losses ++ [loss]}
        end

      scopes = Map.new([model | imported_models], &{&1.definitions.namespace, &1})
      %{merged | serialization_fidelity: fidelity, scopes: scopes}
    end
  end

  # Type references use FEEL names, not the merged map's namespace#name
  # keys. Look up names in the declaring document and its direct imports
  # only. A transitive import can otherwise hide a direct declaration.
  def item(model, type) when is_binary(type) do
    local = Map.get(model.scopes, model.definitions.namespace, model)

    case Map.fetch(local.item_definitions, type) do
      {:ok, item} ->
        {model, item}

      :error ->
        key = Names.key(type)

        case find_type(local, nil, key) do
          nil -> imported_type(model, local.imports, key)
          item -> {model, item}
        end
    end
  end

  def item(_, _), do: nil

  defp imported_type(model, imports, key) do
    imports
    |> Enum.sort_by(fn {_, import} -> import.position end)
    |> Enum.find_value(fn {ns, import} ->
      with %Model{} = source <- model.scopes[ns],
           item when not is_nil(item) <- find_type(source, import.name, key) do
        {scope(model, ns <> "#"), item}
      end
    end)
  end

  defp find_type(source, prefix, key) do
    qualifier = if prefix in [nil, ""], do: "", else: prefix <> "."

    Enum.find_value(source.item_definitions, fn {_id, item} ->
      if is_binary(item.name) and Names.key(qualifier <> item.name) == key, do: item
    end)
  end

  # §6.3.3 gives local definitions precedence, then imports in document order.
  def precedence(model, id) when is_binary(id) do
    case String.split(id, "#", parts: 2) do
      [ns, _] when ns != model.definitions.namespace ->
        case model.imports[ns] do
          %{position: n} -> {1, n, id}
          _ -> {2, nil, id}
        end

      _ ->
        {0, nil, id}
    end
  end

  def precedence(_, id), do: {2, nil, id}

  def reference_key(_model, href) when not is_binary(href), do: href

  def reference_key(model, href) do
    case String.split(href, "#", parts: 2) do
      [namespace, local] when namespace == model.definitions.namespace or namespace == "" -> local
      _ -> href
    end
  end

  def scope(model, href) when not is_binary(href), do: model

  def scope(model, href) do
    case String.split(href, "#", parts: 2) do
      [namespace, _] when namespace != model.definitions.namespace ->
        case Map.fetch(model.scopes, namespace) do
          {:ok, source} ->
            others = model.scopes |> Map.delete(namespace) |> Map.values()
            %{merge_imported_models(source, others) | scopes: model.scopes}

          :error ->
            model
        end

      _ ->
        model
    end
  end

  def name(model, href, name) do
    case String.split(href, "#", parts: 2) do
      [namespace, _] when namespace != model.definitions.namespace ->
        case model.imports[namespace] do
          %{name: prefix} when prefix not in [nil, ""] -> prefix <> "." <> name
          _ -> name
        end

      _ ->
        name
    end
  end

  defp merge_imported_models(model, imported_models) do
    Enum.reduce(imported_models, model, fn imported, %Model{} = result ->
      namespace = imported.definitions.namespace

      %Model{
        result
        | imports: Map.merge(imported.imports, result.imports),
          decisions:
            merge_qualified(result.decisions, imported.decisions, namespace, &qualify_node/2),
          input_data:
            merge_qualified(result.input_data, imported.input_data, namespace, fn node, _ ->
              node
            end),
          bkms: merge_qualified(result.bkms, imported.bkms, namespace, &qualify_node/2),
          item_definitions:
            merge_qualified(
              result.item_definitions,
              imported.item_definitions,
              namespace,
              fn node, _ -> node end
            ),
          decision_services:
            merge_qualified(
              result.decision_services,
              imported.decision_services,
              namespace,
              fn node, _ -> node end
            ),
          issues: result.issues ++ imported.issues
      }
    end)
  end

  defp imported_closure(model, candidates) do
    available = Map.new(candidates, &{&1.definitions.namespace, &1})

    collect_imports(
      Map.keys(model.imports),
      available,
      %{model.definitions.namespace => true},
      []
    )
  end

  defp collect_imports([], _available, _seen, result), do: Enum.reverse(result)

  defp collect_imports([namespace | rest], available, seen, result) do
    if Map.has_key?(seen, namespace) do
      collect_imports(rest, available, seen, result)
    else
      seen = Map.put(seen, namespace, true)

      case Map.get(available, namespace) do
        nil ->
          collect_imports(rest, available, seen, result)

        imported ->
          collect_imports(
            Map.keys(imported.imports) ++ rest,
            available,
            seen,
            [imported | result]
          )
      end
    end
  end

  defp merge_qualified(target, source, namespace, transform) do
    Enum.reduce(source, target, fn {id, node}, result ->
      Map.put(result, namespace <> "#" <> id, transform.(node, namespace))
    end)
  end

  defp qualify_node(%{requirements: requirements} = node, namespace) do
    qualified =
      Enum.map(requirements, fn requirement ->
        if is_binary(requirement.href) and not String.contains?(requirement.href, "#") do
          %{requirement | href: namespace <> "#" <> requirement.href}
        else
          requirement
        end
      end)

    %{node | requirements: qualified}
  end
end
