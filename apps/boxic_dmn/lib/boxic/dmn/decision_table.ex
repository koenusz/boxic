defmodule Boxic.DMN.DecisionTable do
  @moduledoc false
  alias Boxic.DMN.ContextOrder
  alias Boxic.DMN.Model.TableCell
  alias Boxic.DMN.Validator
  alias Boxic.DMN.Model.DecisionTable
  alias Boxic.FEEL.{BFEEL, Builtins, OrderedContext, Semantics}

  def evaluate(table, context) do
    with {:ok, result} <- evaluate(table, context, fn value, _ -> {:ok, value} end),
         do: {:ok, OrderedContext.public(result)}
  end

  def evaluate(%DecisionTable{} = table, context, convert) do
    with :ok <- check_texts(table),
         {:ok, input_values} <- evaluate_table_inputs(table.inputs, context),
         {:ok, matches} <- matching_rules(table.rules, input_values, context) do
      apply_hits(matches, table, context, convert)
    end
  end

  defp apply_hits([], table, context, convert),
    do: evaluate_default_outputs(table.outputs, {context, convert, :check})

  defp apply_hits(matches, table, context, convert) do
    selected = if table.hit_policy == "FIRST", do: Enum.take(matches, 1), else: matches

    # Ranking already verifies membership and gives a more specific error.
    domain = if table.hit_policy in ~w(PRIORITY OUTPUT_ORDER), do: :rank, else: :check

    with {:ok, results} <-
           evaluate_matched_outputs(selected, table.outputs, {context, convert, domain}),
         do: reduce_hit_policy(table, matches, results, context)
  end

  defp check_texts(table) do
    case Validator.missing_texts(table, nil) do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  defp evaluate_matched_outputs(rules, outputs, context) do
    Enum.reduce_while(rules, {:ok, []}, fn rule, {:ok, values} ->
      case evaluate_rule_outputs(rule, outputs, context) do
        {:ok, value} -> {:cont, {:ok, values ++ [value]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp reduce_hit_policy(%DecisionTable{hit_policy: "UNIQUE"}, rules, results, _context) do
    case results do
      [result] -> {:ok, result}
      _ -> {:error, {:unique_hit_policy_violation, Enum.map(rules, & &1.id)}}
    end
  end

  defp reduce_hit_policy(%DecisionTable{hit_policy: "FIRST"}, _rules, [result | _], _context),
    do: {:ok, result}

  defp reduce_hit_policy(%DecisionTable{hit_policy: "ANY"}, rules, [result | rest], _context) do
    if Enum.all?(rest, &(Semantics.equal(&1, result) == true)),
      do: {:ok, result},
      else: {:error, {:any_hit_policy_violation, Enum.map(rules, & &1.id)}}
  end

  defp reduce_hit_policy(%DecisionTable{hit_policy: "RULE_ORDER"}, _rules, results, _context),
    do: {:ok, results}

  defp reduce_hit_policy(
         %DecisionTable{hit_policy: "COLLECT", aggregation: nil},
         _rules,
         results,
         _context
       ),
       do: {:ok, results}

  defp reduce_hit_policy(
         %DecisionTable{hit_policy: "COLLECT", aggregation: aggregation},
         _rules,
         results,
         context
       ),
       do: aggregate_collect(aggregation, results, Boxic.FEEL.dialect(context))

  defp reduce_hit_policy(%DecisionTable{hit_policy: policy} = table, _rules, results, context)
       when policy in ~w(PRIORITY OUTPUT_ORDER) do
    with {:ok, ordered} <- order_by_priority(table, results, context) do
      if policy == "PRIORITY", do: {:ok, List.first(ordered)}, else: {:ok, ordered}
    end
  end

  defp aggregate_collect("COUNT", results, _dialect), do: {:ok, Decimal.new(length(results))}

  # §10.3.2.10 defines C+ in terms of the FEEL built-in. In particular,
  # overflowing a decimal128 sum cannot put an infinity into the model.
  defp aggregate_collect("SUM", results, :b_feel),
    do: BFEEL.builtin("sum", [results], &Builtins.invoke("sum", &1))

  defp aggregate_collect(_aggregation, [], _dialect), do: {:ok, nil}

  defp aggregate_collect("SUM", results, _dialect) do
    case Builtins.invoke("sum", [results]) do
      {:ok, nil} ->
        Boxic.FEEL.Diagnostics.report(:evaluation_error, :decision_table)
        {:ok, nil}

      {:ok, value} ->
        {:ok, value}

      {:error, _} ->
        {:error, :collect_aggregation_requires_numbers}
    end
  end

  defp aggregate_collect(aggregation, results, _dialect) when aggregation in ~w(MIN MAX) do
    case Builtins.invoke(String.downcase(aggregation), [results]) do
      {:ok, nil} ->
        Boxic.FEEL.Diagnostics.report(:type_error, :decision_table)
        {:ok, nil}

      result ->
        result
    end
  end

  # §8.2.11 orders by every ranked component, left to right. Columns
  # without output values still appear in the result but do not break ties.
  defp order_by_priority(%DecisionTable{outputs: outputs}, results, context) do
    ranked = Enum.filter(outputs, &is_binary(TableCell.text(&1.allowed_values)))

    if ranked == [] do
      {:error, :missing_output_priorities}
    else
      initial = Enum.map(results, &{[], &1})

      ranked
      |> Enum.reverse()
      |> Enum.reduce_while({:ok, initial}, fn output, {:ok, rows} ->
        key = if length(outputs) > 1, do: output.name || output.label

        case rank_column(rows, key, output.allowed_values, context) do
          {:ok, ranked} -> {:cont, {:ok, ranked}}
          error -> {:halt, error}
        end
      end)
      |> case do
        {:ok, rows} -> {:ok, rows |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))}
        error -> error
      end
    end
  end

  defp rank_column(rows, key, values, context) do
    with {:ok, priorities} <- evaluate_priority_values(values, context) do
      ranked =
        Enum.map(rows, fn {ranks, result} ->
          value = if is_nil(key), do: result, else: result && Map.fetch!(result, key)
          rank = Enum.find_index(priorities, &(Semantics.equal(&1, value) == true))
          {[rank | ranks], result}
        end)

      if Enum.any?(ranked, &match?({[nil | _], _}, &1)),
        do: {:error, :output_not_in_priority_values},
        else: {:ok, ranked}
    end
  end

  defp evaluate_priority_values(values, context) do
    case Boxic.FEEL.evaluate("[#{TableCell.text(values)}]", cell_context(context, values)) do
      {:ok, priorities} when is_list(priorities) -> {:ok, priorities}
      {:ok, _value} -> {:error, :invalid_output_priorities}
      error -> error
    end
  end

  defp evaluate_table_inputs(inputs, context) do
    Enum.reduce_while(inputs, {:ok, []}, fn input, {:ok, values} ->
      with {:ok, value} <- evaluate_cell(input.expression, context),
           {:ok, allowed} <- input_allowed(input.allowed_values, value, context) do
        {:cont, {:ok, values ++ [{value, allowed}]}}
      else
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  # Check each declared domain only once, before testing individual rules.
  defp input_allowed(nil, _, _), do: {:ok, :unrestricted}
  defp input_allowed(domain, value, context), do: evaluate_unary_tests(domain, value, context)

  defp matching_rules(rules, input_values, context) do
    Enum.reduce_while(rules, {:ok, []}, fn rule, {:ok, matches} ->
      case rule_matches?(rule, input_values, context) do
        {:ok, true} -> {:cont, {:ok, matches ++ [rule]}}
        {:ok, false} -> {:cont, {:ok, matches}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp rule_matches?(rule, input_values, context) do
    Enum.zip(rule.input_entries, input_values)
    |> Enum.reduce_while({:ok, true}, fn {test, {value, domain}}, {:ok, true} ->
      case matches_entry(
             String.trim(TableCell.text(test)),
             value,
             domain,
             cell_context(context, test)
           ) do
        {:ok, true} -> {:cont, {:ok, true}}
        {:ok, false} -> {:halt, {:ok, false}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  # §10.3.2.10 gives the dash in a table its own semantics.
  defp matches_entry(_, _, false, _), do: {:ok, false}
  defp matches_entry("-", _, true, _), do: {:ok, true}

  defp matches_entry("-", value, :unrestricted, _),
    do: {:ok, Semantics.legacy_profile?() or not is_nil(value)}

  defp matches_entry(test, value, _, context), do: evaluate_unary_tests(test, value, context)

  defp cell_context(context, %TableCell{expression_language: language}),
    do: Boxic.FEEL.put_dialect(context, Boxic.FEEL.dialect_for_language(language))

  defp cell_context(context, _), do: context

  defp evaluate_cell(cell, context),
    do: Boxic.FEEL.evaluate(TableCell.text(cell), cell_context(context, cell))

  defp evaluate_unary_tests(%TableCell{text: nil}, _, _), do: {:ok, false}

  defp evaluate_unary_tests(%TableCell{text: text} = cell, value, context),
    do: evaluate_unary_tests(text, value, cell_context(context, cell))

  defp evaluate_unary_tests(text, value, context) do
    case Boxic.FEEL.evaluate_unary_test(text, value, context) do
      {:ok, result} -> {:ok, result == true}
      error -> error
    end
  end

  defp evaluate_rule_outputs(rule, outputs, context),
    do: evaluate_output_entries(rule.output_entries, outputs, context)

  defp evaluate_default_outputs(outputs, context) do
    defaults = Enum.map(outputs, & &1.default_output)

    if Enum.all?(defaults, &is_binary(TableCell.text(&1))),
      do: evaluate_output_entries(defaults, outputs, context),
      else: {:ok, nil}
  end

  defp evaluate_output_entries([cell], [output], context),
    do: evaluate_output(cell, output, context)

  defp evaluate_output_entries(entries, outputs, {scope, convert, domain}) do
    case ContextOrder.order_outputs(outputs, entries, scope) do
      {:ok, ordered} ->
        Enum.reduce_while(ordered, {:ok, %{}}, fn {output, cell}, {:ok, result} ->
          context = {Map.merge(scope, result), convert, domain}

          case evaluate_output(cell, output, context) do
            {:ok, value} -> {:cont, {:ok, Map.put(result, output.name, value)}}
            {:error, _} = error -> {:halt, error}
          end
        end)
        |> case do
          {:ok, result} -> {:ok, OrderedContext.ordered(result, Enum.map(outputs, & &1.name))}
          error -> error
        end

      :cycle ->
        Boxic.FEEL.Diagnostics.report(:cyclic_context, :context)
        {:ok, nil}
    end
  end

  defp evaluate_output(cell, output, {scope, convert, domain}) do
    with {:ok, value} <- evaluate_cell(cell, scope),
         {:ok, value} <- convert.(value, output.type_ref),
         do: check_output(domain, output.allowed_values, value, scope)
  end

  defp check_output(:rank, _, value, _), do: {:ok, value}
  defp check_output(_, nil, value, _), do: {:ok, value}

  defp check_output(:check, tests, value, scope) do
    case evaluate_unary_tests(tests, value, scope) do
      {:ok, true} ->
        {:ok, value}

      {:ok, false} ->
        Boxic.FEEL.Diagnostics.report(:type_error, :output_values)
        {:ok, nil}

      error ->
        error
    end
  end
end
