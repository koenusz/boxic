defmodule Boxic.DMN.ContextOrder do
  @moduledoc false
  alias Boxic.DMN.Model
  alias Boxic.FEEL

  # Project the boxed expressions onto FEEL's lexical scopes for dependency
  # analysis only. Evaluation still uses the original nodes and diagnostics.
  def order(entries, outer) do
    {named, result} = Enum.split_with(entries, & &1.variable)
    by_name = Map.new(named, &{&1.variable.name, &1})
    scope = Map.merge(outer, Map.new(named, &{&1.variable.name, nil}))
    expressions = Enum.map(named, &{&1.variable.name, project(&1.expression, scope)})

    with {:ok, sorted} <- FEEL.ContextOrder.order(expressions, outer) do
      {:ok, Enum.map(sorted, fn {name, _} -> Map.fetch!(by_name, name) end) ++ result}
    end
  end

  defp project(%Model.LiteralExpression{text: text}, scope), do: parse(text, scope)
  defp project(%Model.ListExpression{items: items}, scope), do: project(items, scope)
  defp project(%Model.Relation{rows: rows}, scope), do: project(rows, scope)

  defp project(%Model.ContextExpression{entries: entries}, scope) do
    inner =
      Enum.reduce(entries, scope, fn e, acc ->
        if e.variable, do: Map.put(acc, e.variable.name, nil), else: acc
      end)

    {:context,
     Enum.map(entries, &{&1.variable && &1.variable.name, project(&1.expression, inner)})}
  end

  defp project(%Model.FunctionDefinition{parameters: params, body: body}, scope) do
    names = Enum.map(params, &{&1.name, nil})
    {:function, names, project(body, Map.merge(scope, Map.new(names)))}
  end

  defp project(%Model.IteratorExpression{variable: name} = expr, scope) do
    source = project(expr.source, scope)
    inner = Map.put(scope, name, nil)

    if expr.kind == :for do
      {:for, [{name, source}], project(expr.body, Map.put(inner, "partial", nil))}
    else
      {:quantifier, expr.kind, name, source, project(expr.body, inner)}
    end
  end

  defp project(%Model.FilterExpression{} = expr, scope),
    do: {:filter, project(expr.source, scope), project(expr.match, Map.put(scope, "item", nil))}

  defp project(%Model.ConditionalExpression{} = expr, scope),
    do: project([expr.condition, expr.then_branch, expr.else_branch], scope)

  defp project(%Model.Invocation{} = expr, scope),
    do: project([expr.function | Enum.map(expr.bindings, & &1.expression)], scope)

  defp project(%Model.DecisionTable{} = table, scope) do
    [
      Enum.map(table.inputs, &[parse(&1.expression, scope), unary(&1.allowed_values, scope)]),
      Enum.map(
        table.outputs,
        &[parse(&1.default_output, scope), unary(&1.allowed_values, scope)]
      ),
      Enum.map(table.rules, fn rule ->
        [
          Enum.map(rule.input_entries, &unary(&1, scope)),
          Enum.map(rule.output_entries, &parse(&1, scope))
        ]
      end)
    ]
  end

  defp project(items, scope) when is_list(items), do: Enum.map(items, &project(&1, scope))
  defp project(_, _), do: nil

  defp unary(text, scope) when is_binary(text) do
    with {:ok, tokens} <- FEEL.Tokenizer.tokens(text, scope),
         {:ok, ast} <- FEEL.Parser.parse_entry(tokens) do
      ast
    else
      _ -> nil
    end
  end

  defp unary(_, _), do: nil

  defp parse(text, scope) when is_binary(text) do
    case FEEL.parse(text, scope) do
      {:ok, ast} -> ast
      _ -> nil
    end
  end

  defp parse(_, _), do: nil
end
