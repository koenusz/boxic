defmodule Boxic.DMN.Validator do
  @moduledoc false
  alias Boxic.DMN.Compatibility
  alias Boxic.DMN.Diagnostic
  alias Boxic.DMN.Imports
  alias Boxic.DMN.Model
  alias Boxic.DMN.Model.ContextExpression
  alias Boxic.DMN.Model.ConditionalExpression
  alias Boxic.DMN.Model.DecisionTable
  alias Boxic.DMN.Model.Definitions
  alias Boxic.DMN.Model.FunctionDefinition
  alias Boxic.DMN.Model.FilterExpression
  alias Boxic.DMN.Model.Invocation
  alias Boxic.DMN.Model.IteratorExpression
  alias Boxic.DMN.Model.LiteralExpression
  alias Boxic.DMN.Model.ListExpression
  alias Boxic.DMN.Model.Relation

  @type validation_error ::
          {atom(), term()} | {atom(), term(), term()} | {atom(), term(), term(), term()}

  @spec validate(Model.t()) :: :ok | {:error, [validation_error()]}
  def validate(%Model{} = model) do
    errors =
      model.issues ++
        validate_definitions(model.definitions) ++
        validate_input_data(model.input_data) ++
        validate_decisions(model) ++
        validate_bkms(model.bkms) ++
        validate_item_definitions(model) ++
        validate_decision_services(model) ++
        validate_expression_languages(model) ++
        validate_unique_names(model) ++
        validate_references(model) ++ Boxic.DMN.RequirementGraph.errors(model)

    case Enum.uniq(errors) do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  @doc false
  @spec validate(Model.t(), keyword()) :: :ok | {:error, [Diagnostic.t()]}
  def validate(%Model{} = model, for: :serialization) do
    case Boxic.DMN.XML.SerializationValidator.validate(model, []) do
      :ok ->
        :ok

      {:error, errors} ->
        {:error,
         Enum.map(errors, fn error ->
           %Diagnostic{
             code: error.code,
             category: :serialization,
             path: error.path,
             message: error.message,
             specification: Compatibility.specification(model.source_profile),
             source_profile: model.source_profile,
             details: error.details
           }
         end)}
    end
  end

  def validate(%Model{} = model, for: capability)
      when capability in [:evaluation, :authoring] do
    errors =
      case validate(model) do
        :ok -> []
        {:error, errors} -> errors
      end

    errors =
      if capability == :evaluation,
        do: Enum.reject(errors, &ignorable_execution_issue?/1) ++ profile_errors(model),
        else: errors

    case errors |> Enum.uniq() |> Enum.sort_by(&inspect/1) do
      [] ->
        :ok

      errors ->
        category = if capability == :evaluation, do: :evaluation_preflight, else: :dmn_model

        {:error,
         errors
         |> Enum.with_index()
         |> Enum.map(fn {error, index} ->
           %Diagnostic{
             code: validation_code(error),
             category: diagnostic_category(error, category),
             path: [:model, index],
             message: diagnostic_message(error),
             specification: Compatibility.specification(model.source_profile),
             source_profile: model.source_profile,
             details: %{validation_error: error}
           }
         end)}
    end
  end

  def validate(%Model{} = model, opts) when is_list(opts) do
    {:error,
     [
       %Diagnostic{
         code: :invalid_validation_capability,
         category: :dmn_model,
         path: [:options, :for],
         message: "Validation requires for: :evaluation, :serialization, or :authoring.",
         specification: Compatibility.specification(model.source_profile),
         source_profile: model.source_profile,
         details: %{options: opts}
       }
     ]}
  end

  defp validation_code(error) when is_atom(error), do: error
  defp validation_code(error) when is_tuple(error), do: elem(error, 0)

  defp diagnostic_category({:dmn_version_mismatch, _, _}, _default),
    do: :executable_profile

  defp diagnostic_category(_error, default), do: default

  defp diagnostic_message({:dmn_version_mismatch, _, _}),
    do: "The model is outside the supported DMN 1.5 or 1.6 profiles."

  defp diagnostic_message(_error), do: "The normalized model is not valid for this capability."

  defp ignorable_execution_issue?({:missing_id, _kind, _generated_id}), do: true
  defp ignorable_execution_issue?({:missing_expression, _decision_id}), do: true
  defp ignorable_execution_issue?(_error), do: false

  defp validate_definitions(%Definitions{} = definitions) do
    required(definitions, [:name, :namespace], :definitions)
  end

  defp validate_input_data(input_data) do
    Enum.flat_map(input_data, fn {id, input} ->
      required(input, [:name], {:input_data, id}) ++
        case input.variable do
          nil -> [{:missing_variable, {:input_data, id}}]
          variable -> validate_variable(variable, {:input_data, id})
        end
    end)
  end

  defp validate_decisions(%Model{decisions: decisions, bkms: bkms})
       when map_size(decisions) == 0 and map_size(bkms) == 0, do: [:no_decisions]

  defp validate_decisions(%Model{decisions: decisions}) do
    Enum.flat_map(decisions, fn {id, decision} ->
      required(decision, [:name], {:decision, id}) ++
        validate_variable(decision.variable, {:decision, id}) ++
        validate_expression(decision.expression, id)
    end)
  end

  defp validate_bkms(bkms) do
    Enum.flat_map(bkms, fn {id, bkm} ->
      required(bkm, [:name], {:bkm, id}) ++
        check_invocable(bkm, id) ++
        distinct(bkm.parameters, id) ++ validate_expression(bkm.expression, id)
    end)
  end

  defp check_invocable(%{variable: nil}, _), do: []
  defp check_invocable(%{name: name, variable: %{name: name}}, _), do: []
  defp check_invocable(_, id), do: [{:invocable_name_mismatch, id}]

  defp distinct(items, owner) do
    for {name, count} <- Enum.frequencies_by(items, & &1.name),
        count > 1,
        do: {:duplicate_local_name, owner, name}
  end

  defp validate_item_definitions(model) do
    Enum.flat_map(model.item_definitions, fn {name, item} ->
      validate_alias(Imports.scope(model, name), item, %{}) ++
        required(item, [:name], {:item_definition, name}) ++
        validate_signature(item.function_item, name) ++
        validate_item_components(item.components, name)
    end)
  end

  # A cycle made entirely of aliases can never consume a value. A nested
  # component, in contrast, advances to a child of the supplied context.
  defp validate_alias(_, %{components: [_ | _]}, _), do: []
  defp validate_alias(_, %{type_ref: type}, _) when not is_binary(type), do: []

  defp validate_alias(model, item, seen) do
    key = {model.definitions.namespace, item.name}

    if Map.has_key?(seen, key) do
      [{:cyclic_type_alias, key}]
    else
      case Imports.item(model, item.type_ref) do
        nil -> []
        {scope, base} -> validate_alias(scope, base, Map.put(seen, key, true))
      end
    end
  end

  defp validate_signature(nil, _), do: []

  defp validate_signature(signature, owner) do
    distinct(signature.parameters, owner) ++
      Enum.flat_map(signature.parameters, &validate_variable(&1, {:function_item, owner}))
  end

  defp validate_item_components(components, owner) do
    distinct(components, owner) ++
      Enum.flat_map(components, fn component ->
        required(component, [:name], {:item_component, owner}) ++
          validate_signature(component.function_item, component.name) ++
          validate_item_components(component.components, "#{owner}.#{component.name}")
      end)
  end

  defp validate_decision_services(model) do
    Enum.flat_map(model.decision_services, fn {id, service} ->
      model = Imports.scope(model, id)
      errors = required(service, [:name], {:decision_service, id}) ++ check_invocable(service, id)

      output_errors =
        Enum.flat_map(service.output_decisions ++ service.encapsulated_decisions, fn reference ->
          if Map.has_key?(model.decisions, Imports.reference_key(model, reference)),
            do: [],
            else: [{:unresolved_service_output, id, reference}]
        end)

      input_errors =
        Enum.flat_map(service.input_decisions, fn reference ->
          if Map.has_key?(model.decisions, Imports.reference_key(model, reference)),
            do: [],
            else: [{:unresolved_service_input, id, reference}]
        end) ++
          Enum.flat_map(service.input_data, fn reference ->
            if Map.has_key?(model.input_data, Imports.reference_key(model, reference)),
              do: [],
              else: [{:unresolved_service_input, id, reference}]
          end)

      missing = if service.output_decisions == [], do: [{:missing_service_output, id}], else: []
      errors ++ missing ++ output_errors ++ input_errors
    end)
  end

  defp validate_variable(nil, _owner), do: []
  defp validate_variable(variable, owner), do: required(variable, [:name], {:variable, owner})

  defp validate_expression(nil, id), do: [{:missing_expression, id}]

  defp validate_expression(%LiteralExpression{text: nil}, id),
    do: [{:missing_expression_text, id}]

  defp validate_expression(%LiteralExpression{}, _id), do: []
  defp validate_expression(%DecisionTable{} = table, id), do: validate_decision_table(table, id)
  defp validate_expression(%ContextExpression{} = context, id), do: validate_context(context, id)

  defp validate_expression(%Invocation{} = invocation, id),
    do: validate_invocation(invocation, id)

  defp validate_expression(%FunctionDefinition{} = function, id),
    do:
      distinct(function.parameters, id) ++
        validate_expression(function.body, "#{id}:function_body")

  defp validate_expression(%Relation{} = relation, id), do: validate_relation(relation, id)

  defp validate_expression(%ListExpression{items: items}, id) do
    Enum.flat_map(items, &validate_expression(&1, id))
  end

  defp validate_expression(%ConditionalExpression{} = expression, id) do
    validate_expression(expression.condition, id) ++
      validate_expression(expression.then_branch, id) ++
      validate_expression(expression.else_branch, id)
  end

  defp validate_expression(%FilterExpression{} = expression, id) do
    validate_expression(expression.source, id) ++ validate_expression(expression.match, id)
  end

  defp validate_expression(%IteratorExpression{} = expression, id) do
    required(expression, [:variable], {:iterator, id}) ++
      validate_expression(expression.source, id) ++ validate_expression(expression.body, id)
  end

  defp validate_expression({:unsupported, kind}, id), do: [{:unsupported_expression, id, kind}]

  defp validate_relation(%Relation{columns: columns, rows: rows}, id) do
    column_errors =
      distinct(columns, id) ++
        Enum.flat_map(columns, &required(&1, [:name], {:relation_column, id}))

    row_errors =
      rows
      |> Enum.with_index()
      |> Enum.flat_map(fn {row, index} ->
        count_errors =
          if length(row) == length(columns),
            do: [],
            else: [{:invalid_relation_row_arity, id, index}]

        count_errors ++
          Enum.flat_map(row, &validate_expression(&1, "#{id}:relation:#{index}"))
      end)

    require_nonempty([], columns, {:relation, id, :columns}) ++
      require_nonempty([], rows, {:relation, id, :rows}) ++ column_errors ++ row_errors
  end

  defp validate_context(%ContextExpression{entries: []}, id),
    do: [{:missing_context_entries, id}]

  defp validate_context(%ContextExpression{entries: entries}, id) do
    variables = for entry <- entries, entry.variable != nil, do: entry.variable
    distinct(variables, id) ++ context_errors(entries, id)
  end

  defp context_errors(entries, id) do
    last_index = length(entries) - 1

    entries
    |> Enum.with_index()
    |> Enum.flat_map(fn {entry, index} ->
      name_errors =
        if is_nil(entry.variable) and index != last_index,
          do: [{:unnamed_context_entry, id, index}],
          else: []

      name_errors ++ validate_expression(entry.expression, "#{id}:context:#{index}")
    end)
  end

  defp validate_invocation(invocation, id) do
    function_errors = validate_expression(invocation.function, "#{id}:function")

    binding_errors =
      Enum.flat_map(invocation.bindings, fn binding ->
        required(binding, [:parameter], {:invocation_binding, id}) ++
          validate_expression(binding.expression, "#{id}:binding:#{binding.parameter}")
      end)

    function_errors ++ binding_errors
  end

  defp validate_decision_table(table, decision_id) do
    errors =
      []
      |> require_nonempty(table.outputs, {:decision_table, decision_id, :outputs})
      |> require_nonempty(table.rules, {:decision_table, decision_id, :rules})

    rule_errors =
      Enum.flat_map(table.rules, fn rule ->
        []
        |> maybe_count_error(
          length(rule.input_entries),
          length(table.inputs),
          rule.id,
          :input_entries
        )
        |> maybe_count_error(
          length(rule.output_entries),
          length(table.outputs),
          rule.id,
          :output_entries
        )
      end)

    policy_errors = validate_hit_policy(table, decision_id)
    output_errors = validate_output_names(table.outputs, decision_id)

    annotation_errors =
      for {label, i} <- Enum.with_index(table.annotations),
          label in [nil, ""],
          do: {:missing_annotation_name, decision_id, i}

    excess =
      for rule <- table.rules,
          length(rule.annotation_entries) > length(table.annotations),
          do: {:excess_annotation_entries, rule.id}

    errors ++
      rule_errors ++
      output_errors ++
      missing_texts(table, decision_id) ++ policy_errors ++ annotation_errors ++ excess
  end

  defp validate_output_names([_, _ | _] = outputs, id) do
    missing =
      for {output, index} <- Enum.with_index(outputs),
          String.trim(output.name || "") == "",
          do: {:missing_attribute, {:output, id, index}, :name}

    missing ++ distinct(outputs, {:outputs, id})
  end

  defp validate_output_names(_, _), do: []

  @doc false
  # An input expression, input entry, or output entry with an empty or missing <text> leaves
  # nothing to evaluate. The decision table evaluator checks the same, since a table inside
  # a business knowledge model is not validated up front.
  @spec missing_texts(DecisionTable.t(), term()) :: [validation_error()]
  def missing_texts(%DecisionTable{} = table, owner) do
    expression_errors =
      for input <- table.inputs,
          text <- [Model.TableCell.text(input.expression)],
          not is_binary(text) or String.trim(text) == "",
          do: {:missing_input_expression, owner, input.id}

    entry_errors =
      for rule <- table.rules,
          {kind, entries} <- [
            input_entries: rule.input_entries,
            output_entries: rule.output_entries
          ],
          {entry, index} <- Enum.with_index(entries),
          text <- [Model.TableCell.text(entry)],
          not is_binary(text) or String.trim(text) == "",
          do: {:missing_entry_text, rule.id, kind, index}

    expression_errors ++ entry_errors
  end

  defp require_nonempty(errors, [], owner), do: [{:missing_table_component, owner} | errors]
  defp require_nonempty(errors, _values, _owner), do: errors
  defp maybe_count_error(errors, count, count, _rule_id, _kind), do: errors

  defp maybe_count_error(errors, actual, expected, rule_id, kind),
    do: [{:entry_count_mismatch, rule_id, kind, expected, actual} | errors]

  defp validate_hit_policy(
         %DecisionTable{hit_policy: policy, aggregation: aggregation} = table,
         id
       ) do
    policies = ~w(UNIQUE FIRST ANY PRIORITY RULE_ORDER OUTPUT_ORDER COLLECT)
    aggregations = ~w(SUM MIN MAX COUNT)

    cond do
      policy not in policies ->
        [{:unsupported_hit_policy, id, policy}]

      policy == "COLLECT" and aggregation not in [nil | aggregations] ->
        [{:unsupported_collect_aggregation, id, aggregation}]

      policy == "COLLECT" and aggregation != nil and length(table.outputs) != 1 ->
        [{:collect_aggregation_requires_single_output, id, aggregation}]

      policy != "COLLECT" and aggregation != nil ->
        [{:aggregation_requires_collect, id, policy, aggregation}]

      true ->
        []
    end
  end

  def validate_for_evaluation(model, decision) do
    errors =
      Enum.reject(model.issues, &match?({:missing_id, _, _}, &1)) ++
        validate_definitions(model.definitions) ++
        required(decision, [:name], {:decision, decision.id}) ++
        validate_expression(decision.expression, decision.id) ++
        profile_errors(model) ++
        expression_language_errors(
          decision.expression,
          model,
          {:decision, decision.id, :expression}
        )

    case Enum.uniq(errors) do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  defp profile_errors(%Model{source_profile: p}) when p in [:dmn_1_5, :dmn_1_6], do: []

  defp profile_errors(%Model{source_profile: profile}),
    do: [{:dmn_version_mismatch, profile, :dmn_1_5}]

  defp expression_language_errors(expr, model, path),
    do: for({:error, error} <- language_results(expr, model, path), do: error)

  defp validate_expression_languages(model),
    do: for({:error, error} <- language_results(model), do: error)

  @doc false
  def expression_languages(%Model{} = model) do
    results = [resolve_language(model, nil, :definitions) | language_results(model)]

    case for({:error, error} <- results, do: error) do
      [] -> {:ok, Map.new(results, fn {:ok, entry} -> entry end)}
      errors -> {:error, errors}
    end
  end

  defp language_results(%Model{} = model) do
    decision_results =
      Enum.flat_map(model.decisions, fn {id, decision} ->
        language_results(
          decision.expression,
          declaration_scope(model, id),
          {:decision, id, :expression}
        )
      end)

    bkm_results =
      Enum.flat_map(model.bkms, fn {id, bkm} ->
        language_results(bkm.expression, declaration_scope(model, id), {:bkm, id, :expression})
      end)

    constraints =
      Enum.flat_map(model.item_definitions, fn {name, item} ->
        constraint_languages(item, declaration_scope(model, name), {:item_definition, name})
      end)

    decision_results ++ bkm_results ++ constraints
  end

  # Looking up a default does not require re-merging the entire import graph.
  defp declaration_scope(model, id) when is_binary(id) do
    case String.split(id, "#", parts: 2) do
      [ns, _] -> Map.get(model.scopes, ns, model)
      _ -> model
    end
  end

  defp declaration_scope(model, _), do: model

  defp constraint_languages(item, model, path) do
    own =
      for field <- [:allowed_values, :type_constraint],
          not is_nil(Map.get(item, field)),
          do: resolve_language(model, nil, {path, field})

    own ++
      Enum.flat_map(item.components, fn component ->
        constraint_languages(component, model, {path, :component, component.name})
      end)
  end

  defp language_results(nil, _model, _path), do: []

  defp language_results(%LiteralExpression{} = expression, model, path) do
    [resolve_language(model, expression.expression_language, path)]
  end

  defp language_results(%DecisionTable{} = table, model, path) do
    for {group, rows, fields} <- [
          {:inputs, table.inputs, [:expression, :allowed_values]},
          {:outputs, table.outputs, [:allowed_values, :default_output]},
          {:rules, table.rules, [:input_entries, :output_entries]}
        ],
        {row, index} <- Enum.with_index(rows),
        field <- fields,
        {cell, column} <- Enum.with_index(List.wrap(Map.fetch!(row, field))),
        not is_nil(cell) do
      location =
        if group == :rules,
          do: {path, group, index, field, column},
          else: {path, group, index, field}

      resolve_language(model, Model.TableCell.language(cell), location)
    end
  end

  defp language_results(%ContextExpression{entries: entries}, model, path) do
    entries
    |> Enum.with_index()
    |> Enum.flat_map(fn {entry, index} ->
      language_results(entry.expression, model, {path, :context_entry, index})
    end)
  end

  defp language_results(%Invocation{} = invocation, model, path) do
    language_results(invocation.function, model, {path, :function}) ++
      Enum.flat_map(invocation.bindings, fn binding ->
        language_results(binding.expression, model, {path, :binding, binding.parameter})
      end)
  end

  defp language_results(%FunctionDefinition{body: body}, model, path),
    do: language_results(body, model, {path, :function_body})

  defp language_results(%Relation{rows: rows}, model, path) do
    rows
    |> Enum.with_index()
    |> Enum.flat_map(fn {row, row_index} ->
      row
      |> Enum.with_index()
      |> Enum.flat_map(fn {expression, column_index} ->
        language_results(
          expression,
          model,
          {path, :relation_cell, row_index, column_index}
        )
      end)
    end)
  end

  defp language_results(%ListExpression{items: items}, model, path) do
    items
    |> Enum.with_index()
    |> Enum.flat_map(fn {expression, index} ->
      language_results(expression, model, {path, :list_item, index})
    end)
  end

  defp language_results(%ConditionalExpression{} = expression, model, path) do
    language_results(expression.condition, model, {path, :if}) ++
      language_results(expression.then_branch, model, {path, :then}) ++
      language_results(expression.else_branch, model, {path, :else})
  end

  defp language_results(%FilterExpression{} = expression, model, path) do
    language_results(expression.source, model, {path, :source}) ++
      language_results(expression.match, model, {path, :match})
  end

  defp language_results(%IteratorExpression{} = expression, model, path) do
    language_results(expression.source, model, {path, :source}) ++
      language_results(expression.body, model, {path, :body})
  end

  defp language_results(_expression, _model, _path), do: []

  defp resolve_language(model, local_declaration, path) do
    case Compatibility.expression_language(
           model.source_profile,
           model.definitions.expression_language,
           local_declaration
         ) do
      {:ok, language} ->
        {:ok, {path, Boxic.FEEL.dialect_for_language(language)}}

      {:error, {:unsupported_expression_language, language}} ->
        {:error, {:unsupported_expression_language, path, language}}
    end
  end

  defp validate_unique_names(%{scopes: scopes}) when map_size(scopes) > 0,
    do: Enum.flat_map(Map.values(scopes), &validate_unique_names/1)

  defp validate_unique_names(model) do
    nodes =
      Map.values(model.input_data) ++
        Map.values(model.decisions) ++
        Map.values(model.bkms) ++ Map.values(model.decision_services)

    names = MapSet.new(nodes ++ Map.values(model.item_definitions), & &1.name)

    collisions =
      model.imports
      |> Map.values()
      |> Enum.group_by(& &1.name)
      |> Enum.flat_map(fn {name, entries} ->
        if name not in ["", nil] and (length(entries) > 1 or MapSet.member?(names, name)),
          do: [{:duplicate_import_name, name}],
          else: []
      end)

    collisions ++ duplicate_names(nodes)
  end

  defp duplicate_names(nodes) do
    nodes
    |> Enum.reject(&is_nil(&1.name))
    |> Enum.group_by(& &1.name)
    |> Enum.flat_map(fn
      {_name, [_]} -> []
      {name, values} -> [{:duplicate_name, name, Enum.map(values, & &1.id)}]
    end)
  end

  defp validate_references(model) do
    Enum.flat_map(Map.to_list(model.decisions) ++ Map.to_list(model.bkms), fn {decision_id,
                                                                               decision} ->
      Enum.flat_map(decision.requirements, fn requirement ->
        target =
          case requirement.kind do
            :input_data -> model.input_data
            :decision -> model.decisions
            :knowledge -> Map.merge(model.bkms, model.decision_services)
            nil -> %{}
          end

        if is_binary(requirement.href) and
             Map.has_key?(target, Imports.reference_key(model, requirement.href)),
           do: [],
           else: [{:unresolved_reference, decision_id, requirement.kind, requirement.href}]
      end)
    end)
  end

  defp required(value, fields, owner) do
    Enum.flat_map(fields, fn field ->
      if Map.get(value, field) in [nil, ""], do: [{:missing_attribute, owner, field}], else: []
    end)
  end
end
