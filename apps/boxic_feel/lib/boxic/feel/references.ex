defmodule Boxic.FEEL.References do
  @moduledoc false
  alias Boxic.FEEL.Builtins

  def collect(ast, context) do
    scope = %{bound: MapSet.new(), outer: context, filter: false}
    groups = Enum.group_by(walk(ast, scope), &elem(&1, 0), &elem(&1, 1))

    Map.new([:inputs, :bound, :functions, :dynamic], fn key ->
      {key, groups |> Map.get(key, []) |> Enum.uniq() |> Enum.sort()}
    end)
  end

  defp walk({:literal, _}, _), do: []
  defp walk({:unary, :not, expr}, scope), do: [{:functions, ["not"]} | walk(expr, scope)]
  defp walk({:identifier, _} = id, scope), do: path(id, [], scope, false)
  defp walk({:path, _, _} = expr, scope), do: path(expr, [], scope, false)
  defp walk({:call, callee, args}, scope), do: path(callee, [], scope, true) ++ walk(args, scope)
  defp walk({:named_arg, _, value}, scope), do: walk(value, scope)
  defp walk({:function, params, body}, scope), do: walk(body, bind(scope, params))

  defp walk({:context, entries}, scope) do
    local = bind(scope, entries)

    Enum.flat_map(entries, fn {name, expr} ->
      # An initializer may read its own name from the enclosing scope.
      bound =
        if Map.has_key?(scope.outer, name) and not MapSet.member?(scope.bound, name),
          do: MapSet.delete(local.bound, name),
          else: local.bound

      walk(expr, %{local | bound: bound})
    end)
  end

  defp walk({:for, bindings, body}, scope) do
    {refs, local} =
      Enum.map_reduce(bindings, scope, fn {key, expr}, acc ->
        {walk(expr, acc), put(acc, key)}
      end)

    Enum.concat(refs) ++ walk(body, put(local, "partial"))
  end

  defp walk({:for, name, source, body}, scope),
    do: walk(source, scope) ++ walk(body, put(scope, name))

  defp walk({:quantifier, _, name, source, body}, scope),
    do: walk(source, scope) ++ walk(body, put(scope, name))

  defp walk({:filter, source, body}, scope) do
    walk(source, scope) ++ walk(body, put(%{scope | filter: true}, "item"))
  end

  defp walk(node, scope) when is_tuple(node), do: walk(Tuple.to_list(node), scope)
  defp walk(list, scope) when is_list(list), do: Enum.flat_map(list, &walk(&1, scope))
  defp walk(_, _), do: []

  defp path({:path, expr, key}, tail, scope, call), do: path(expr, [key | tail], scope, call)

  defp path({:identifier, key}, tail, scope, call) do
    kind =
      cond do
        MapSet.member?(scope.bound, key) -> :bound
        call -> :functions
        Map.has_key?(scope.outer, key) -> :inputs
        match?({:ok, {:builtin, _}}, Builtins.resolve(key)) -> :functions
        scope.filter -> :dynamic
        true -> :inputs
      end

    [{kind, [key | tail]}]
  end

  defp path(expr, _, scope, _), do: walk(expr, scope)
  defp bind(scope, pairs), do: Enum.reduce(pairs, scope, fn {name, _}, acc -> put(acc, name) end)
  defp put(scope, key), do: %{scope | bound: MapSet.put(scope.bound, key)}
end
