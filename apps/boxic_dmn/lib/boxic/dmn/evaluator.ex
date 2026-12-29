defmodule Boxic.DMN.Evaluator do
  @moduledoc false
  alias Boxic.DMN.Model
  alias Boxic.DMN.Model.BusinessKnowledgeModel
  alias Boxic.DMN.Model.ContextExpression
  alias Boxic.DMN.Model.ConditionalExpression
  alias Boxic.DMN.Model.DecisionService
  alias Boxic.DMN.Model.DecisionTable
  alias Boxic.DMN.Model.FunctionDefinition
  alias Boxic.DMN.Model.FilterExpression
  alias Boxic.DMN.Model.InformationRequirement
  alias Boxic.DMN.Model.Invocation
  alias Boxic.DMN.Model.IteratorExpression
  alias Boxic.DMN.Model.LiteralExpression
  alias Boxic.DMN.Model.ListExpression
  alias Boxic.DMN.Model.Relation
  alias Boxic.DMN.Model.Variable
  alias Boxic.DMN.{Imports, Validator}
  alias Boxic.DMN.DecisionTable, as: DecisionTableEvaluator
  alias Boxic.FEEL.{Diagnostics, ExternalFunctions, Names, OrderedContext, Types}

  @singleton_unwrap_types [
    "string",
    "number",
    "boolean",
    "date",
    "time",
    "date and time",
    "dateTime",
    "duration",
    "dayTimeDuration",
    "yearMonthDuration",
    "days and time duration",
    "years and months duration"
  ]

  @type evaluation_error ::
          Boxic.FEEL.Error.t()
          | {atom(), term()}
          | {atom(), term(), term()}
          | {atom(), term(), term(), term()}

  @spec evaluate(Model.t(), String.t(), map()) :: {:ok, term()} | {:error, evaluation_error()}
  def evaluate(model, decision_name, context \\ %{})

  def evaluate(model, decision_name, context), do: evaluate(model, decision_name, context, [])

  defp run_decision(%Model{} = model, decision_name, context)
       when is_binary(decision_name) and is_map(context) do
    with :ok <- Validator.validate(model, for: :evaluation),
         {:ok, context} <- coerce_input_context(model, model_context(model, context)),
         {:ok, id, decision} <- find_decision(model, decision_name),
         {model, context} = reference_scope(model, id, context),
         {:ok, value, _memo} <- evaluate_decision(model, decision, context, %{}, %{}) do
      {:ok, value}
    end
  end

  @spec evaluate(Model.t(), String.t(), map(), keyword()) ::
          {:ok, term()} | {:error, evaluation_error()}
  def evaluate(%Model{} = model, decision_name, context, opts)
      when is_binary(decision_name) and is_map(context) do
    with {:ok, context} <- attach_external_functions(context, opts) do
      Diagnostics.run(opts, fn -> run_decision(model, decision_name, context) end)
    end
  end

  def evaluate(model, decision_name, context, _opts),
    do: {:error, invalid_evaluation_argument(model, decision_name, context)}

  defp invalid_evaluation_argument(model, decision_name, context) do
    cond do
      not match?(%Model{}, model) -> {:invalid_model, model}
      not is_binary(decision_name) -> {:invalid_decision_name, decision_name}
      not is_map(context) -> {:invalid_context, context}
    end
  end

  @spec evaluate_bkm(Model.t(), String.t(), map() | list()) ::
          {:ok, term()} | {:error, evaluation_error()}
  def evaluate_bkm(model, name, args), do: evaluate_bkm(model, name, args, [])

  def evaluate_bkm(%Model{} = model, bkm_name, arguments, opts) when is_binary(bkm_name) do
    with {:ok, args} <- invocation_arguments(arguments),
         :ok <- Validator.validate(model, for: :evaluation),
         {:ok, id, bkm} <- find_bkm(model, bkm_name),
         scope = Imports.scope(model, id),
         {:ok, context} <- attach_external_functions(model_context(scope, %{}), opts) do
      Diagnostics.run(opts, fn ->
        invoke_bkm_from_feel(scope, bkm, context, args)
      end)
    end
  end

  def evaluate_bkm(%Model{}, name, _arguments, _opts), do: {:error, {:invalid_bkm_name, name}}
  def evaluate_bkm(model, _name, _arguments, _opts), do: {:error, {:invalid_model, model}}

  @spec evaluate_service(Model.t(), String.t(), map() | list()) ::
          {:ok, term()} | {:error, evaluation_error()}
  def evaluate_service(model, name, arguments), do: evaluate_service(model, name, arguments, [])

  @spec evaluate_service(Model.t(), String.t(), map() | list(), keyword()) ::
          {:ok, term()} | {:error, evaluation_error()}
  def evaluate_service(%Model{} = model, name, arguments, opts) when is_binary(name) do
    with {:ok, args} <- invocation_arguments(arguments),
         :ok <- Validator.validate(model, for: :evaluation),
         {:ok, id, service} <- find_service(model, name),
         scope = Imports.scope(model, id),
         {:ok, context} <- attach_external_functions(model_context(scope, %{}), opts) do
      Diagnostics.run(opts, fn -> invoke_decision_service(scope, service, context, args) end)
    end
  end

  def evaluate_service(%Model{}, name, _, _), do: {:error, {:invalid_service_name, name}}
  def evaluate_service(model, _, _, _), do: {:error, {:invalid_model, model}}

  defp attach_external_functions(context, opts) do
    if Diagnostics.valid_options?(opts, []),
      do: external_context(context, opts),
      else: {:error, {:invalid_options, opts}}
  end

  defp external_context(context, opts) do
    case Keyword.get(opts, :external_functions) do
      nil ->
        {:ok, context}

      registry ->
        precedence = Keyword.get(opts, :external_function_precedence, :builtins)

        if precedence in [:builtins, :registered] do
          {:ok, ExternalFunctions.attach(context, registry, precedence)}
        else
          {:error,
           Boxic.FEEL.Error.new(
             :invalid_option,
             "external_function_precedence must be :builtins or :registered"
           )}
        end
    end
  rescue
    _ in [FunctionClauseError, UndefinedFunctionError] ->
      {:error, {:invalid_external_functions, Keyword.get(opts, :external_functions)}}
  end

  defp invocation_arguments(arguments) when is_non_struct_map(arguments) do
    {:ok, Enum.map(arguments, fn {name, value} -> {:named_arg, name, value} end)}
  end

  defp invocation_arguments(arguments) do
    if is_list(arguments) and not List.improper?(arguments),
      do: {:ok, arguments},
      else: {:error, {:invalid_arguments, arguments}}
  end

  defp evaluate_decision(model, decision, context, memo, visiting) do
    key = {model.definitions.namespace, decision.id}

    cond do
      Map.has_key?(memo, key) ->
        {:ok, Map.fetch!(memo, key), memo}

      Map.has_key?(visiting, key) ->
        {:error, {:cyclic_decision_dependency, decision.id}}

      true ->
        visiting = Map.put(visiting, key, true)

        with :ok <- Validator.validate_for_evaluation(model, decision),
             {:ok, dependency_context, memo} <-
               resolve_requirements(model, decision, context, memo, visiting),
             {:ok, value} <- evaluate_expression(decision.expression, dependency_context, model),
             {:ok, value} <-
               coerce_result(value, decision.variable && decision.variable.type_ref, model) do
          {:ok, value, Map.put(memo, key, value)}
        else
          nil -> {:error, {:missing_expression, decision.id}}
          {:unsupported, kind} -> {:error, {:unsupported_expression, kind}}
          error -> error
        end
    end
  end

  defp evaluate_expression(expression, context, model) do
    Boxic.FEEL.Semantics.with_profile(model.source_profile, fn ->
      eval_box(expression, context, model) |> recover_boxed_error()
    end)
  end

  # §7.3.8 applies to semantic failures inside boxed expressions too.
  # Preserve loader, missing host input and unsupported-language errors.
  defp recover_boxed_error({:error, {code, _}})
       when code in [
              :type_error,
              :missing_context_component,
              :unique_hit_policy_violation,
              :any_hit_policy_violation,
              :duplicate_binding
            ] do
    Diagnostics.report(code, :boxed_expression)
    {:ok, nil}
  end

  defp recover_boxed_error({:error, code})
       when code in [
              :collect_aggregation_requires_numbers,
              :output_not_in_priority_values,
              :invalid_output_priorities
            ] do
    Diagnostics.report(code, :decision_table)
    {:ok, nil}
  end

  defp recover_boxed_error(result), do: result

  defp eval_box(
         %LiteralExpression{text: text, type_ref: type_ref, expression_language: language},
         context,
         model
       )
       when is_binary(text) do
    context =
      with_expression_language(context, language)
      |> with_types(model)

    with {:ok, value} <- Boxic.FEEL.evaluate(text, context) do
      coerce_result(value, type_ref, model)
    end
  end

  defp eval_box(%DecisionTable{} = table, context, model),
    do:
      DecisionTableEvaluator.evaluate(
        table,
        with_types(context, model),
        &coerce_result(&1, &2, model)
      )

  defp eval_box(%ContextExpression{} = expression, context, model),
    do: evaluate_context(expression, context, model)

  defp eval_box(%Invocation{} = invocation, context, model),
    do: evaluate_invocation(invocation, context, model)

  defp eval_box(%FunctionDefinition{} = function, context, model) do
    invoke = fn args ->
      names = Enum.map(function.parameters, & &1.name)

      with {:ok, values} <- normalize_service_args(args, names),
           {:ok, values} <- coerce_parameter_values(values, function.parameters, model) do
        evaluate_expression(
          function.body,
          Map.merge(context, Map.new(Enum.zip(names, values))),
          model
        )
      end
    end

    {:ok, boxed_function(function.parameters, function.body, model, context, invoke)}
  end

  defp eval_box(%Relation{} = relation, context, model) do
    rows = Enum.map(relation.rows, &Boxic.DMN.ContextOrder.row(relation.columns, &1))
    eval_box(%ListExpression{items: rows}, context, model)
  end

  defp eval_box(%ListExpression{items: items}, context, model) do
    Enum.reduce_while(items, {:ok, []}, fn item, {:ok, values} ->
      case evaluate_expression(item, context, model) do
        {:ok, value} -> {:cont, {:ok, values ++ [value]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp eval_box(%ConditionalExpression{} = expression, context, model) do
    with {:ok, condition} <- evaluate_expression(expression.condition, context, model) do
      case condition do
        true ->
          evaluate_expression(expression.then_branch, context, model)

        false ->
          evaluate_expression(expression.else_branch, context, model)

        nil ->
          evaluate_expression(expression.else_branch, context, model)

        _ ->
          Diagnostics.report(:type_error, :condition)
          {:ok, nil}
      end
    end
  end

  defp eval_box(%FilterExpression{} = expression, context, model) do
    with {:ok, source} <- evaluate_collection(expression.source, context, model) do
      Enum.reduce_while(source, {:ok, []}, fn item, {:ok, result} ->
        case evaluate_expression(
               expression.match,
               Boxic.FEEL.Evaluator.bind_item_context(context, item),
               model
             ) do
          {:ok, true} -> {:cont, {:ok, result ++ [item]}}
          {:ok, value} when value in [false, nil] -> {:cont, {:ok, result}}
          {:ok, _value} -> {:halt, {:error, {:type_error, :boolean}}}
          {:error, _reason} = error -> {:halt, error}
        end
      end)
    end
  end

  defp eval_box(%IteratorExpression{kind: :for} = expression, context, model) do
    with {:ok, source} <- evaluate_collection(expression.source, context, model) do
      Enum.reduce_while(source, {:ok, []}, fn item, {:ok, result} ->
        case evaluate_expression(
               expression.body,
               context |> Map.put("partial", result) |> Map.put(expression.variable, item),
               model
             ) do
          {:ok, value} -> {:cont, {:ok, result ++ [value]}}
          {:error, _reason} = error -> {:halt, error}
        end
      end)
    end
  end

  defp eval_box(%IteratorExpression{} = expression, context, model) do
    with {:ok, source} <- evaluate_collection(expression.source, context, model) do
      evaluate_boxed_quantifier(expression.kind, source, expression, context, model)
    end
  end

  defp eval_box(nil, _context, _model), do: {:error, :missing_expression}

  defp eval_box({:unsupported, kind}, _context, _model),
    do: {:error, {:unsupported_expression, kind}}

  # The `in` expression of a boxed filter or iterator must resolve to a collection. Since
  # DMN 1.6 (10.3.2.9.4) a single non-null value is implicitly converted to a singleton list.
  defp evaluate_collection(expression, context, model) do
    with {:ok, source} <- evaluate_expression(expression, context, model) do
      case source do
        list when is_list(list) -> {:ok, list}
        nil -> {:error, {:type_error, :list}}
        value -> {:ok, [value]}
      end
    end
  end

  defp evaluate_boxed_quantifier(kind, source, expression, context, model) do
    initial = if kind == :every, do: true, else: false

    Enum.reduce_while(source, {:ok, initial}, fn item, {:ok, acc} ->
      case evaluate_expression(
             expression.body,
             Map.put(context, expression.variable, item),
             model
           ) do
        {:ok, value} when is_boolean(value) ->
          if (kind == :some and value) or (kind == :every and not value),
            do: {:halt, {:ok, value}},
            else: {:cont, {:ok, acc}}

        {:ok, nil} ->
          {:cont, {:ok, nil}}

        {:ok, _invalid} ->
          Diagnostics.report(:type_error, :quantifier)
          {:halt, {:ok, nil}}

        {:error, _reason} = error ->
          {:halt, error}
      end
    end)
  end

  defp evaluate_context(%ContextExpression{entries: entries}, outer_context, model) do
    case Boxic.DMN.ContextOrder.order(entries, outer_context) do
      {:ok, ordered} ->
        evaluate_entries(ordered, outer_context, model, entries)

      :cycle ->
        Diagnostics.report(:cyclic_context, :context)
        {:ok, nil}
    end
  end

  defp evaluate_entries(entries, outer_context, model, original) do
    entries
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, %{}, outer_context}, fn {entry, index}, {:ok, result, scope} ->
      case evaluate_expression(entry.expression, scope, model) do
        {:ok, value} ->
          case entry.variable do
            %Variable{name: name} = variable when is_binary(name) ->
              case coerce_result(value, variable.type_ref, model) do
                {:ok, value} ->
                  {:cont, {:ok, Map.put(result, name, value), Map.put(scope, name, value)}}

                {:error, _reason} = error ->
                  {:halt, error}
              end

            nil when index == length(entries) - 1 ->
              {:halt, {:result, value}}

            _ ->
              {:halt, {:error, {:invalid_context_entry, index}}}
          end

        {:error, _reason} = error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, result, _scope} ->
        {:ok, OrderedContext.ordered(result, Enum.map(original, & &1.variable.name))}

      {:result, value} ->
        {:ok, value}

      error ->
        error
    end
  end

  defp resolve_requirements(model, decision, context, memo, visiting) do
    requirements =
      Enum.sort_by(decision.requirements, fn req ->
        case Imports.precedence(model, req.href) do
          {0, _, _} -> -1
          {_, position, _} -> position
        end
      end)

    Enum.reduce_while(requirements, {:ok, context, memo}, fn requirement, {:ok, acc, memo} ->
      case resolve_requirement(model, requirement, acc, memo, visiting) do
        {:ok, next_context, next_memo} -> {:cont, {:ok, next_context, next_memo}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp resolve_requirement(
         model,
         %InformationRequirement{kind: :decision, href: id},
         context,
         memo,
         visiting
       ) do
    with {:ok, dependency} <- fetch_reference(model, model.decisions, :decision, id) do
      {scope, local} = reference_scope(model, id, context)
      memo = imported_input(model, scope, dependency, context, memo)

      with {:ok, value, memo} <- evaluate_decision(scope, dependency, local, memo, visiting) do
        {:ok, bind_reference_value(context, dependency, value, id, model), memo}
      end
    end
  end

  defp resolve_requirement(
         model,
         %InformationRequirement{kind: :knowledge, href: id},
         context,
         memo,
         _visiting
       ) do
    case fetch_reference(model, Map.merge(model.bkms, model.decision_services), :knowledge, id) do
      {:ok, %BusinessKnowledgeModel{} = bkm} ->
        {scope, local} = reference_scope(model, id, context)

        callable = bkm_function(scope, bkm, local)
        {:ok, bind_reference_value(context, bkm, callable, id, model), memo}

      {:ok, %DecisionService{} = service} ->
        {scope, local} = reference_scope(model, id, context)
        callable = service_function(scope, service, local)
        {:ok, bind_reference_value(context, service, callable, id, model), memo}

      {:error, _reason} = error ->
        error
    end
  end

  defp resolve_requirement(
         model,
         %InformationRequirement{kind: :input_data, href: id},
         context,
         memo,
         _visiting
       ) do
    with {:ok, input} <- fetch_reference(model, model.input_data, :input_data, id),
         {scope, local} = reference_scope(model, id, context),
         {:ok, value} <- input_value(local, input),
         {:ok, value} <-
           coerce_type(value, input.variable && input.variable.type_ref, {scope, :host}) do
      {:ok, bind_reference_value(context, input, value, id, model), memo}
    end
  end

  defp resolve_requirement(_model, requirement, _context, _memo, _visiting),
    do: {:error, {:invalid_information_requirement, requirement}}

  # The 1.5 host interface accepts explicitly namespace-qualified imported
  # decision inputs. Never infer them from local names, aliases or XML IDs.
  defp imported_input(%{source_profile: :dmn_1_5} = model, scope, decision, context, memo) do
    namespace = scope.definitions.namespace
    name = decision.name

    case context do
      %{^namespace => %{^name => value}} when namespace != model.definitions.namespace ->
        Map.put_new(memo, {namespace, decision.id}, value)

      _ ->
        memo
    end
  end

  defp imported_input(_, _, _, _, memo), do: memo

  defp fetch_reference(model, index, kind, id) do
    key = if is_binary(id), do: Imports.reference_key(model, id)

    case Map.fetch(index, key) do
      {:ok, value} when is_binary(id) -> {:ok, value}
      _ -> {:error, {:unresolved_reference, kind, id}}
    end
  end

  defp input_value(context, input) do
    [input.name, input.variable && input.variable.name, input.id]
    |> Enum.reject(&is_nil/1)
    |> Enum.find_value(fn name ->
      case Map.fetch(context, name) do
        {:ok, value} -> {:found, value}
        :error -> nil
      end
    end)
    |> case do
      {:found, value} -> {:ok, value}
      nil -> {:error, {:missing_input, input.name || input.id}}
    end
  end

  # The language of the definitions selects the FEEL dialect for the whole model; a literal
  # expression can override it with its own `expressionLanguage`.
  defp with_types(context, model) do
    namespace = model.definitions.namespace

    lookup = fn ns, name ->
      source = if ns == namespace, do: model, else: Imports.scope(model, ns <> "#")

      case Imports.item(source, name) do
        nil -> nil
        {owner, item} -> {owner.definitions.namespace, item}
      end
    end

    Map.put(context, Boxic.FEEL.Types, {namespace, lookup})
  end

  defp model_context(%Model{definitions: %{expression_language: language}}, context),
    do:
      Boxic.FEEL.put_dialect(
        Map.put(context, Diagnostics, :model),
        Boxic.FEEL.dialect_for_language(language)
      )

  defp with_expression_language(context, nil), do: context

  defp with_expression_language(context, language),
    do: Boxic.FEEL.put_dialect(context, Boxic.FEEL.dialect_for_language(language))

  defp coerce_input_context(model, context) do
    local = Map.get(model.scopes, model.definitions.namespace, model)

    Enum.reduce_while(local.input_data, {:ok, context}, fn {_id, input}, {:ok, result} ->
      keys =
        [input.name, input.variable && input.variable.name, input.id] |> Enum.reject(&is_nil/1)

      case Enum.find(keys, &Map.has_key?(context, &1)) do
        nil ->
          {:cont, {:ok, result}}

        key ->
          case coerce_type(
                 Map.fetch!(context, key),
                 input.variable && input.variable.type_ref,
                 {model, :host}
               ) do
            {:ok, value} -> {:cont, {:ok, bind_value(result, input, value)}}
            {:error, _reason} = error -> {:halt, error}
          end
      end
    end)
  end

  defp bind_value(context, node, value) do
    [node.name, node.variable && node.variable.name]
    |> Enum.reject(&is_nil/1)
    |> Enum.reduce(context, &Map.put(&2, &1, value))
  end

  defp reference_scope(model, href, context) do
    scope = Imports.scope(model, href)
    namespace = scope.definitions.namespace

    if namespace == model.definitions.namespace do
      {model, context}
    else
      prefix = model.imports[namespace] && model.imports[namespace].name
      nested = Map.get(context, namespace, Map.get(context, prefix, %{}))
      local = if is_non_struct_map(nested), do: nested, else: %{}
      local = Map.merge(local, Map.take(context, [ExternalFunctions]))

      local =
        Enum.reduce(context, local, fn
          {key, value}, acc when is_binary(key) ->
            cond do
              prefix not in [nil, ""] and String.starts_with?(key, prefix <> ".") ->
                Map.put(acc, String.replace_prefix(key, prefix <> ".", ""), value)

              Map.has_key?(model.scopes, key) ->
                Map.put(acc, key, value)

              true ->
                acc
            end

          _, acc ->
            acc
        end)

      {scope, model_context(scope, local)}
    end
  end

  defp bind_reference_value(context, node, value, href, model) do
    case String.split(href, "#", parts: 2) do
      [namespace, _] when namespace != model.definitions.namespace ->
        case Map.get(model.imports, namespace) do
          %{name: prefix} when prefix not in [nil, ""] ->
            nested = Map.get(context, prefix)
            bindings = if is_map(nested), do: nested, else: %{}
            Map.put(context, prefix, Map.put(bindings, node.name, value))

          _ ->
            Map.put_new(context, node.name, value)
        end

      _ ->
        bind_value(context, node, value)
    end
  end

  defp evaluate_invocation(
         %Invocation{function: %LiteralExpression{text: name}} = invocation,
         context,
         model
       )
       when is_binary(name) do
    case find_bkm(model, String.trim(name)) do
      {:ok, id, bkm} ->
        evaluate_bkm_invocation(invocation, bkm, context, model, Imports.scope(model, id))

      {:error, _} ->
        evaluate_callable(invocation, context, model)
    end
  end

  defp evaluate_invocation(invocation, context, model),
    do: evaluate_callable(invocation, context, model)

  defp evaluate_callable(invocation, context, model) do
    with {:ok, callee} <- evaluate_expression(invocation.function, context, model),
         {:ok, values} <- evaluate_bindings(invocation.bindings, context, model),
         args = Enum.map(values, fn {name, value} -> {:named_arg, name, {:literal, value}} end),
         {:ok, result} <- Boxic.FEEL.evaluate_ast({:call, {:literal, callee}, args}, context) do
      coerce_result(result, invocation.type_ref, model)
    end
  end

  defp evaluate_bkm_invocation(invocation, bkm, context, caller, callee) do
    with {:ok, bindings} <- evaluate_bindings(invocation.bindings, context, caller),
         {:ok, values} <- bkm_arguments(bkm, bindings),
         {:ok, result} <- invoke_bkm_from_feel(callee, bkm, context, values) do
      coerce_result(result, invocation.type_ref, caller)
    end
  end

  # Unlike opaque host callbacks, boxed functions participate in the same
  # signature checks (including arity and variance) as textual FEEL closures.
  defp boxed_function(parameters, body, model, context, invoke) do
    closure = with_types(context, model)

    %Boxic.FEEL.Function{
      params: Enum.map(parameters, &{&1.name, &1.type_ref}),
      body: Boxic.DMN.ContextOrder.function_body(parameters, body, closure),
      closure: closure,
      implementation: invoke
    }
  end

  defp bkm_function(model, bkm, context) do
    invoke = fn args -> invoke_bkm_from_feel(model, bkm, context, args) end
    fun = boxed_function(bkm.parameters, bkm.expression, model, context, invoke)
    %{fun | body: result_type(model, bkm.variable, fun.body)}
  end

  defp result_type(model, %Variable{type_ref: type}, fallback) when is_binary(type) do
    case signature(model, type) do
      {_, %{output_type_ref: nil}} -> fallback
      {scope, signature} -> Types.declared(signature.output_type_ref, with_types(%{}, scope))
      nil -> Types.declared(type, with_types(%{}, model))
    end
  end

  defp result_type(_, _, fallback), do: fallback

  defp service_function(model, service, context) do
    inputs = service.input_data ++ service.input_decisions
    params = service_fields(model, inputs)

    scope = Map.merge(context, Map.new(params))
    private = service_outputs(model, service.encapsulated_decisions, scope)
    outputs = service_outputs(model, service.output_decisions, Map.merge(scope, Map.new(private)))

    result =
      case outputs do
        [{_, type}] -> type
        _ -> {:context, outputs}
      end

    body = {:context, private ++ [{nil, result}]}

    %Boxic.FEEL.Function{
      params: params,
      body: result_type(model, service.variable, body),
      closure: with_types(context, model),
      implementation: fn args -> invoke_decision_service(model, service, context, args) end
    }
  end

  # An untyped output decision still has a body. Project it in the parameter
  # scope, as a service can itself be passed to a typed higher-order function.
  defp service_outputs(model, references, context) do
    for ref <- references,
        node = model.decisions[Imports.reference_key(model, ref)] do
      scope = Imports.scope(model, ref)
      type = node.variable && node.variable.type_ref

      result =
        if type,
          do: Types.declared(type, with_types(%{}, scope)),
          else: Boxic.DMN.ContextOrder.function_body([], node.expression, context)

      {Imports.name(model, ref, node.name), result}
    end
  end

  defp service_fields(model, references) do
    for ref <- references,
        key = Imports.reference_key(model, ref),
        node = model.input_data[key] || model.decisions[key] do
      type = node.variable && node.variable.type_ref
      scope = Imports.scope(model, ref)
      {Imports.name(model, ref, node.name), Types.declared(type, with_types(%{}, scope))}
    end
  end

  defp invoke_bkm_from_feel(model, bkm, outer_context, args) do
    names = Enum.map(bkm.parameters, & &1.name)

    self_callable = bkm_function(model, bkm, outer_context)

    with {:ok, values} <- normalize_service_args(args, names),
         {:ok, values} <- coerce_parameter_values(values, bkm.parameters, model),
         {:ok, bkm_context, _memo} <-
           resolve_requirements(model, bkm, outer_context, %{}, MapSet.new()),
         {:ok, result} <-
           evaluate_expression(
             bkm.expression,
             bkm_context
             |> bind_value(bkm, self_callable)
             |> Map.merge(Map.new(Enum.zip(names, values))),
             model
           ) do
      coerce_invocable_result(result, bkm.variable, model)
    end
  end

  defp evaluate_bindings(bindings, context, model) do
    Enum.reduce_while(bindings, {:ok, %{}}, fn
      binding, {:ok, result} when is_map_key(result, binding.parameter) ->
        {:halt, {:error, {:duplicate_binding, binding.parameter}}}

      binding, {:ok, result} ->
        case evaluate_expression(binding.expression, context, model) do
          {:ok, value} -> {:cont, {:ok, Map.put(result, binding.parameter, value)}}
          {:error, _reason} = error -> {:halt, error}
        end
    end)
  end

  defp bkm_arguments(bkm, bindings) do
    names = Enum.map(bkm.parameters, & &1.name)
    args = Enum.map(bindings, fn {name, value} -> {:named_arg, name, value} end)

    case normalize_service_args(args, names) do
      {:ok, values} -> {:ok, values}
      {:error, _} -> {:error, {:bkm_argument_mismatch, bkm.name, names, Map.keys(bindings)}}
    end
  end

  defp find_bkm(model, name), do: find_node(model, model.bkms, name, :bkm_not_found)

  defp invoke_decision_service(model, service, outer_context, args) do
    with {:ok, service_context, memo} <- service_arguments(model, service, args, outer_context),
         {:ok, outputs, _memo} <-
           evaluate_service_outputs(model, service.output_decisions, service_context, memo) do
      result =
        case outputs do
          [{_name, value}] -> value
          values -> OrderedContext.ordered(Map.new(values), Enum.map(values, &elem(&1, 0)))
        end

      coerce_invocable_result(result, service.variable, model)
    end
  end

  defp find_service(model, name),
    do: find_node(model, model.decision_services, name, :decision_service_not_found)

  defp service_arguments(model, service, args, outer_context) do
    references = service.input_data ++ service.input_decisions

    with {:ok, inputs} <- service_inputs(model, references),
         names = Enum.zip_with(references, inputs, &Imports.name(model, &1, &2.name)),
         {:ok, values} <- normalize_service_args(args, names),
         {:ok, values} <- coerce_input_values(values, inputs, references, model) do
      bindings = Enum.zip(references, Enum.zip(inputs, values))

      context =
        Enum.reduce(bindings, outer_context, fn {id, {node, value}}, acc ->
          scope = Imports.scope(model, id)

          if scope.definitions.namespace == model.definitions.namespace do
            bind_value(acc, node, value)
          else
            Map.update(
              acc,
              scope.definitions.namespace,
              %{node.name => value},
              &Map.put(&1, node.name, value)
            )
          end
        end)

      # Only explicitly declared service input decisions may substitute for
      # evaluating a decision. A FEEL name or XML id in caller data cannot.
      memo =
        for {id, {node, value}} <- bindings, id in service.input_decisions, into: %{} do
          {{Imports.scope(model, id).definitions.namespace, node.id}, value}
        end

      {:ok, context, memo}
    end
  end

  # The invocation yields the signature's result, whereas the variable
  # itself holds a function. Resolve aliases in their defining namespace.
  defp coerce_invocable_result(value, nil, _), do: {:ok, value}

  defp coerce_invocable_result(value, variable, model) do
    type = variable.type_ref

    case type && signature(model, type) do
      {scope, signature} -> coerce_result(value, signature.output_type_ref, scope)
      nil -> coerce_result(value, type, model)
    end
  end

  defp signature(model, type) do
    case Imports.item(model, type) do
      {_, %{is_collection: true}} -> nil
      {scope, %{function_item: %Model.FunctionItem{} = signature}} -> {scope, signature}
      {scope, %{type_ref: base}} when is_binary(base) -> signature(scope, base)
      _ -> nil
    end
  end

  defp coerce_input_values(values, inputs, references, model) do
    targets =
      Enum.zip_with(inputs, references, fn input, ref ->
        {input.variable && input.variable.type_ref, Imports.scope(model, ref)}
      end)

    coerce_values(values, targets)
  end

  defp coerce_parameter_values(values, parameters, model) do
    coerce_values(values, Enum.map(parameters, &{&1.type_ref, model}))
  end

  defp coerce_values(values, targets) do
    Enum.zip(values, targets)
    |> Enum.reduce_while({:ok, []}, fn {value, {type, model}}, {:ok, result} ->
      case coerce_type(value, type, {model, :binding}) do
        {:ok, coerced} -> {:cont, {:ok, result ++ [coerced]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  # DMN 1.6 (10.3.2.9.4): when an expression is mandatorily converted to a target type but
  # cannot be, the result is null, including a missing required component.
  defp coerce_result(value, type, model) do
    case coerce_type(value, type, {model, :binding}) do
      {:error, {code, _}} when code in [:type_error, :missing_context_component] ->
        Diagnostics.report(:type_error, :result_binding)
        {:ok, nil}

      result ->
        result
    end
  end

  defp coerce_type(value, nil, _model), do: {:ok, value}
  defp coerce_type(nil, _type, _model), do: {:ok, nil}

  # "from singleton list": a one-element list converts to its element for a non-list target.
  defp coerce_type([value], type, model)
       when type in @singleton_unwrap_types and not is_list(value),
       do: coerce_type(value, type, model)

  # Lexical decoding belongs to the host input boundary. A FEEL string
  # requires an explicit constructor even through an imported item alias.
  defp coerce_type(value, type, {_, :binding})
       when is_binary(value) and type in @singleton_unwrap_types and type != "string",
       do: {:error, {:type_error, type}}

  defp coerce_type(value, "string", _model) when is_binary(value), do: {:ok, value}
  # NaN and the infinities are not FEEL numbers: Decimal.parse/1 accepts them, but nothing
  # can be done with them.
  defp coerce_type(%Decimal{coef: coef} = value, "number", _model) when is_integer(coef),
    do: {:ok, value}

  defp coerce_type(value, "number", _model) when is_binary(value) do
    case Boxic.FEEL.Numeric.parse(value) do
      {:ok, number} -> {:ok, number}
      _ -> {:error, {:type_error, "number"}}
    end
  end

  defp coerce_type(value, "boolean", _model) when is_boolean(value), do: {:ok, value}
  defp coerce_type("true", "boolean", _model), do: {:ok, true}
  defp coerce_type("false", "boolean", _model), do: {:ok, false}
  defp coerce_type(%Date{} = value, "date", _model), do: {:ok, value}
  defp coerce_type(value, "date", _model) when is_binary(value), do: Date.from_iso8601(value)
  defp coerce_type(%Boxic.FEEL.Time{} = value, "time", _model), do: {:ok, value}
  defp coerce_type(%Time{} = value, "time", _model), do: {:ok, value}

  defp coerce_type(value, "time", _model) when is_binary(value) do
    case Boxic.FEEL.Time.parse(value) do
      {:ok, time} -> {:ok, time}
      :error -> {:error, {:type_error, "time"}}
    end
  end

  # "from date to date and time": the date at UTC midnight.
  defp coerce_type(%Date{} = value, type, _model) when type in ["date and time", "dateTime"] do
    {:ok, midnight} = Boxic.FEEL.Time.new(0, 0, 0, {:offset, 0})
    {:ok, Boxic.FEEL.DateTime.new(value, midnight)}
  end

  defp coerce_type(%Boxic.FEEL.DateTime{} = value, "date and time", _model), do: {:ok, value}
  defp coerce_type(%Boxic.FEEL.DateTime{} = value, "dateTime", _model), do: {:ok, value}
  defp coerce_type(%DateTime{} = value, "date and time", _model), do: {:ok, value}
  defp coerce_type(%DateTime{} = value, "dateTime", _model), do: {:ok, value}
  defp coerce_type(%NaiveDateTime{} = value, "date and time", _model), do: {:ok, value}
  defp coerce_type(%NaiveDateTime{} = value, "dateTime", _model), do: {:ok, value}

  defp coerce_type(value, type, _model)
       when is_binary(value) and type in ["date and time", "dateTime"] do
    case Boxic.FEEL.DateTime.parse(value) do
      {:ok, datetime} -> {:ok, datetime}
      :error -> {:error, {:type_error, type}}
    end
  end

  defp coerce_type(%Boxic.FEEL.Duration{} = value, "duration", _model), do: {:ok, value}

  defp coerce_type(value, type, _model)
       when is_binary(value) and
              type in [
                "duration",
                "dayTimeDuration",
                "yearMonthDuration",
                "days and time duration",
                "years and months duration"
              ] do
    case Boxic.FEEL.Duration.parse_iso8601(value) do
      {:ok, duration} -> coerce_duration_kind(duration, type)
      {:error, _reason} -> {:error, {:type_error, type}}
    end
  end

  defp coerce_type(%Boxic.FEEL.Duration{kind: :day_time} = value, "dayTimeDuration", _model),
    do: {:ok, value}

  defp coerce_type(
         %Boxic.FEEL.Duration{kind: :year_month} = value,
         "yearMonthDuration",
         _model
       ),
       do: {:ok, value}

  defp coerce_type(
         %Boxic.FEEL.Duration{kind: :day_time} = value,
         "days and time duration",
         _model
       ),
       do: {:ok, value}

  defp coerce_type(
         %Boxic.FEEL.Duration{kind: :year_month} = value,
         "years and months duration",
         _model
       ),
       do: {:ok, value}

  defp coerce_type(value, "Any", _model), do: {:ok, value}

  defp coerce_type(value, type, {model, origin}) do
    case Names.primitive_name(type) do
      ^type ->
        case Imports.item(model, type) do
          nil -> {:error, {:type_error, type}}
          {scope, definition} -> coerce_item_definition(value, definition, {scope, origin})
        end

      canonical ->
        coerce_type(value, canonical, {model, origin})
    end
  end

  defp coerce_duration_kind(duration, "duration"), do: {:ok, duration}

  defp coerce_duration_kind(%Boxic.FEEL.Duration{kind: :day_time} = duration, type)
       when type in ["dayTimeDuration", "days and time duration"],
       do: {:ok, duration}

  defp coerce_duration_kind(%Boxic.FEEL.Duration{kind: :year_month} = duration, type)
       when type in ["yearMonthDuration", "years and months duration"],
       do: {:ok, duration}

  defp coerce_duration_kind(_duration, type), do: {:error, {:type_error, type}}

  defp coerce_item_definition(value, definition, {model, _} = conversion, siblings \\ %{}) do
    context = model_context(model, siblings) |> with_types(model)

    with {:ok, converted} <- convert_item(value, definition, conversion),
         :ok <- check_allowed(converted, definition, context),
         :ok <- check_domain(converted, definition.type_constraint, definition.name, context) do
      {:ok, converted}
    end
  end

  defp convert_item(value, %{is_collection: true} = definition, model) do
    values = if is_list(value), do: value, else: [value]

    Enum.reduce_while(values, {:ok, []}, fn item, {:ok, acc} ->
      case coerce_item_value(item, definition, model) do
        {:ok, coerced} -> {:cont, {:ok, [coerced | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, items} -> {:ok, Enum.reverse(items)}
      error -> error
    end
  end

  defp convert_item([single] = value, definition, {model, _} = conversion) do
    case {unwrap_singleton?(definition, model), is_list(single)} do
      {true, true} -> {:error, {:type_error, definition.name}}
      {true, false} -> coerce_item_value(single, definition, conversion)
      {false, _} -> coerce_item_value(value, definition, conversion)
    end
  end

  defp convert_item(value, definition, model), do: coerce_item_value(value, definition, model)

  defp check_allowed(_, %{allowed_values: nil}, _), do: :ok

  defp check_allowed(value, definition, context) do
    items = if definition.is_collection, do: value, else: [value]

    Enum.reduce_while(items, :ok, fn item, :ok ->
      case check_domain(item, definition.allowed_values, definition.name, context) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp check_domain(_, nil, _, _), do: :ok

  defp check_domain(value, text, name, context) do
    case Boxic.FEEL.evaluate_unary_test(text, value, context) do
      {:ok, true} -> :ok
      {:ok, _} -> {:error, {:type_error, name}}
      error -> error
    end
  end

  # A singleton list converts to its element unless the definition denotes a collection,
  # an unconstrained value, or a function.
  defp unwrap_singleton?(%{components: components}, _model) when components != [], do: true
  defp unwrap_singleton?(%{type_ref: type}, _model) when type in [nil, "Any"], do: false

  defp unwrap_singleton?(%{type_ref: type}, model) do
    case Imports.item(model, type) do
      nil -> true
      {_, %{is_collection: true}} -> false
      {scope, definition} -> unwrap_singleton?(definition, scope)
    end
  end

  defp coerce_item_value(value, %{components: components}, model)
       when components != [] do
    if is_map(value) and not is_struct(value) do
      Enum.reduce_while(components, {:ok, value}, fn component, {:ok, result} ->
        case Map.fetch(value, component.name) do
          {:ok, item} ->
            case coerce_item_definition(item, component, model, value) do
              {:ok, coerced} -> {:cont, {:ok, Map.put(result, component.name, coerced)}}
              {:error, _reason} = error -> {:halt, error}
            end

          :error ->
            case model do
              {_, :host} -> {:halt, {:ok, nil}}
              _ -> {:halt, {:error, {:missing_context_component, component.name}}}
            end
        end
      end)
    else
      {:error, {:type_error, :context}}
    end
  end

  defp coerce_item_value(value, %{function_item: %Model.FunctionItem{} = signature}, {model, _}) do
    if Boxic.FEEL.Types.function_item?(value, signature, with_types(%{}, model)),
      do: {:ok, value},
      else: {:error, {:type_error, :function}}
  end

  defp coerce_item_value(value, definition, model),
    do: coerce_type(value, definition.type_ref || "Any", model)

  defp service_inputs(model, references) do
    Enum.reduce_while(references, {:ok, []}, fn id, {:ok, inputs} ->
      id = Imports.reference_key(model, id)
      node = Map.get(model.input_data, id) || Map.get(model.decisions, id)

      if node,
        do: {:cont, {:ok, inputs ++ [node]}},
        else: {:halt, {:error, {:unresolved_service_input, id}}}
    end)
  end

  defp normalize_service_args(args, names) do
    if args != [] and Enum.all?(args, &match?({:named_arg, _, _}, &1)) do
      keys = Enum.map(names, &Names.key/1)
      values = Map.new(args, fn {:named_arg, name, value} -> {Names.key(name), value} end)

      if map_size(values) == length(args) and Map.keys(values) -- keys == [],
        do: {:ok, Enum.map(keys, &Map.get(values, &1))},
        else: {:error, {:decision_service_argument_mismatch, names, Enum.map(args, &elem(&1, 1))}}
    else
      if length(args) == length(names),
        do: {:ok, args},
        else: {:error, {:decision_service_arity, length(names), length(args)}}
    end
  end

  defp evaluate_service_outputs(model, ids, context, memo) do
    Enum.reduce_while(ids, {:ok, [], memo}, fn id, {:ok, outputs, memo} ->
      case Map.fetch(model.decisions, Imports.reference_key(model, id)) do
        {:ok, decision} ->
          {scope, local} = reference_scope(model, id, context)

          case evaluate_decision(scope, decision, local, memo, %{}) do
            {:ok, value, memo} ->
              {:cont, {:ok, outputs ++ [{Imports.name(model, id, decision.name), value}], memo}}

            {:error, _reason} = error ->
              {:halt, error}
          end

        :error ->
          {:halt, {:error, {:unresolved_service_output, id}}}
      end
    end)
  end

  defp find_decision(model, name),
    do: find_node(model, model.decisions, name, :decision_not_found)

  defp find_node(model, index, name, error) do
    matches =
      Enum.filter(index, fn {id, node} ->
        id == name or
          (is_binary(node.name) and Names.equal?(Imports.name(model, id, node.name), name))
      end)

    # Public evaluation selects by name. XML ID is a fallback. Requirement
    # references continue to resolve by ID directly in the model indexes.
    rank = fn {id, node} ->
      {not Names.equal?(Imports.name(model, id, node.name), name), Imports.precedence(model, id)}
    end

    case Enum.min_by(matches, rank, fn -> nil end) do
      nil -> {:error, {error, name}}
      {id, node} -> {:ok, id, node}
    end
  end
end
