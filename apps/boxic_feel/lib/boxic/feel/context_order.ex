defmodule Boxic.FEEL.ContextOrder do
  @moduledoc false

  # Resolve local references before evaluation (§10.3.2.11.1). Preserve source
  # order for independent entries. The outer scope can supply an entry's own
  # name, as in {x: x}, without creating a local self reference.
  def order(entries, outer) do
    local = Map.new(entries)

    dependencies =
      Map.new(entries, fn {name, expr} ->
        refs = references(expr)
        refs = if Map.has_key?(outer, name), do: MapSet.delete(refs, name), else: refs
        {name, Enum.filter(refs, &Map.has_key?(local, &1))}
      end)

    {_, result} =
      Enum.reduce(entries, {%{}, []}, fn {key, _}, acc -> visit(key, dependencies, acc) end)

    {:ok, Enum.map(Enum.reverse(result), &{&1, Map.fetch!(local, &1)})}
  catch
    :cycle -> :cycle
  end

  defp visit(key, graph, {marks, order} = state) do
    case marks[key] do
      :done ->
        state

      :active ->
        throw(:cycle)

      nil ->
        {marks, order} =
          Enum.reduce(graph[key], {Map.put(marks, key, :active), order}, &visit(&1, graph, &2))

        {Map.put(marks, key, :done), [key | order]}
    end
  end

  def references(expr), do: references(expr, MapSet.new())

  defp references({:identifier, name}, bound) do
    if MapSet.member?(bound, name), do: MapSet.new(), else: MapSet.new([name])
  end

  defp references({:literal, _}, _), do: MapSet.new()
  defp references({:function, params, body}, bound), do: references(body, bind(bound, params))
  defp references({:context, entries}, bound), do: references(entries, bind(bound, entries))

  defp references({:quantifier, _, name, source, body}, bound),
    do: iterator(name, source, body, bound)

  defp references({:for, name, source, body}, bound), do: iterator(name, source, body, bound)

  defp references({:for, bindings, body}, bound) do
    {refs, scope} =
      Enum.reduce(bindings, {MapSet.new(), bound}, fn {name, source}, {refs, scope} ->
        {MapSet.union(refs, references(source, scope)), MapSet.put(scope, name)}
      end)

    MapSet.union(refs, references(body, MapSet.put(scope, "partial")))
  end

  defp references({:filter, source, body}, bound), do: iterator("item", source, body, bound)
  defp references(node, bound) when is_tuple(node), do: references(Tuple.to_list(node), bound)

  defp references(nodes, bound) when is_list(nodes),
    do: Enum.reduce(nodes, MapSet.new(), &MapSet.union(&2, references(&1, bound)))

  defp references(_, _), do: MapSet.new()

  defp bind(bound, pairs),
    do: Enum.reduce(pairs, bound, fn {name, _}, acc -> MapSet.put(acc, name) end)

  defp iterator(name, source, body, bound),
    do: MapSet.union(references(source, bound), references(body, MapSet.put(bound, name)))
end
