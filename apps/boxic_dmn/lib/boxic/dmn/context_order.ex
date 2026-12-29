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

  # A relation row and a compound output row each define a local context.
  # Preserve its boundary when projecting a box nested inside another context.
  def row(columns, expressions) do
    entries =
      Enum.zip_with(columns, expressions, fn column, expression ->
        variable = %Model.Variable{name: column.name, type_ref: column.type_ref}
        %Model.ContextEntry{variable: variable, expression: expression}
      end)

    %Model.ContextExpression{entries: entries}
  end

  def order_outputs(columns, cells, scope) do
    {:context, expressions} = project_outputs(columns, cells, scope)
    by_name = Map.new(Enum.zip(columns, cells), fn {column, _} = pair -> {column.name, pair} end)

    with {:ok, ordered} <- FEEL.ContextOrder.order(expressions, scope) do
      {:ok, Enum.map(ordered, fn {name, _} -> Map.fetch!(by_name, name) end)}
    end
  end

  # Make boxed functions available to FEEL structural type tests without
  # evaluating their logic. Keep parameter names in the lexical parse scope.
  def function_body(parameters, body, scope) do
    names = Map.new(parameters, &{&1.name, nil})
    project(body, Map.merge(scope, names))
  end

  defp project(%Model.LiteralExpression{text: text}, scope), do: parse(text, scope)
  defp project(%Model.ListExpression{items: items}, scope), do: {:list, project(items, scope)}

  defp project(%Model.Relation{columns: columns, rows: rows}, scope),
    do: {:list, Enum.map(rows, &project(row(columns, &1), scope))}

  defp project(%Model.ContextExpression{entries: entries}, scope) do
    inner =
      Enum.reduce(entries, scope, fn e, acc ->
        if e.variable, do: Map.put(acc, e.variable.name, nil), else: acc
      end)

    {:context,
     Enum.map(entries, &{&1.variable && &1.variable.name, project(&1.expression, inner)})}
  end

  defp project(%Model.FunctionDefinition{parameters: params, body: body}, scope) do
    {:function, Enum.map(params, &{&1.name, &1.type_ref}), function_body(params, body, scope)}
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
    do:
      {:if, project(expr.condition, scope), project(expr.then_branch, scope),
       project(expr.else_branch, scope)}

  defp project(%Model.Invocation{} = expr, scope),
    do:
      {:call, project(expr.function, scope),
       Enum.map(expr.bindings, &{:named_arg, &1.parameter, project(&1.expression, scope)})}

  defp project(%Model.DecisionTable{} = table, scope) do
    dependencies = [
      Enum.map(
        table.inputs,
        &[parse(Model.TableCell.text(&1.expression), scope), unary(&1.allowed_values, scope)]
      ),
      Enum.map(table.outputs, &unary(&1.allowed_values, scope)),
      Enum.map(table.rules, fn rule -> Enum.map(rule.input_entries, &unary(&1, scope)) end)
    ]

    # Include every rule for dependency analysis. Only the output values
    # contribute to the inferred type of a function returning this table.
    rows = Enum.map(table.rules, &project_outputs(table.outputs, &1.output_entries, scope))
    default = project_outputs(table.outputs, Enum.map(table.outputs, & &1.default_output), scope)

    case {table.hit_policy, table.aggregation} do
      {"COLLECT", aggregate} when aggregate in ["COUNT", "SUM"] ->
        {:alternatives, [{:declared, "number"}], [dependencies, rows, default]}

      {policy, nil} when policy in ["RULE_ORDER", "OUTPUT_ORDER", "COLLECT"] ->
        {:alternatives, [{:list, rows}, default], dependencies}

      _ ->
        {:alternatives, [default | rows], dependencies}
    end
  end

  defp project(items, scope) when is_list(items), do: Enum.map(items, &project(&1, scope))
  defp project(_, _), do: nil

  defp project_outputs([_], [cell], scope), do: parse(Model.TableCell.text(cell), scope)

  defp project_outputs(columns, cells, scope) do
    if Enum.any?(cells, &is_nil/1) do
      nil
    else
      compound_output(columns, cells, scope)
    end
  end

  defp compound_output(columns, cells, scope) do
    inner = Map.merge(scope, Map.new(columns, &{&1.name, nil}))

    {:context,
     Enum.zip_with(columns, cells, fn column, cell ->
       {column.name, parse(Model.TableCell.text(cell), inner)}
     end)}
  end

  defp unary(%Model.TableCell{text: text}, scope), do: unary(text, scope)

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
