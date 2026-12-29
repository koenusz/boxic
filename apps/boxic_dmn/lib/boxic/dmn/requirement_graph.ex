defmodule Boxic.DMN.RequirementGraph do
  @moduledoc false

  # §6.3.7–9. A service depends on its output and internal decisions.
  # Declaring a model import or calling a recursive function introduces no
  # requirement edge on its own. Use unmerged definitions for local hrefs.
  def errors(model) do
    models = if map_size(model.scopes) == 0, do: [model], else: Map.values(model.scopes)
    graph = Map.new(Enum.flat_map(models, &edges/1))
    check(graph)
  end

  def check(graph) do
    _visited = Enum.reduce(Enum.sort(Map.keys(graph)), %{}, &visit(&1, graph, &2))
    []
  catch
    {:cycle, key} -> [{:cyclic_requirement, key}]
  end

  defp edges(model) do
    ns = model.definitions.namespace

    for {id, node} <-
          Map.to_list(model.decisions) ++
            Map.to_list(model.bkms) ++ Map.to_list(model.decision_services) do
      {{ns, id}, Enum.map(dependencies(node), &reference(ns, &1))}
    end
  end

  defp dependencies(%{requirements: reqs}),
    do: for(req <- reqs, req.kind in [:decision, :knowledge], do: req.href)

  defp dependencies(service), do: service.output_decisions ++ service.encapsulated_decisions

  defp reference(ns, href) when is_binary(href) do
    case String.split(href, "#", parts: 2) do
      [other, id] when other != "" -> {other, id}
      parts -> {ns, List.last(parts)}
    end
  end

  defp reference(_, _), do: nil

  defp visit(key, graph, marks) do
    case marks[key] do
      :done ->
        marks

      :active ->
        throw({:cycle, key})

      nil ->
        done =
          Enum.reduce(
            Map.get(graph, key, []),
            Map.put(marks, key, :active),
            &visit(&1, graph, &2)
          )

        Map.put(done, key, :done)
    end
  end
end
