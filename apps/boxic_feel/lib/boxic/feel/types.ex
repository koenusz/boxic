defmodule Boxic.FEEL.Types do
  @moduledoc false
  alias Boxic.FEEL.{
    BFEEL,
    BuiltinTypes,
    Builtins,
    Diagnostics,
    Duration,
    Extension,
    ExternalFunctions,
    Function,
    OrderedContext,
    Range,
    Semantics
  }

  @primitives ~w(Any Null string number boolean date time date_time year_month day_time)
  @aliases %{
    "date and time" => "date_time",
    "dateTime" => "date_time",
    "days and time duration" => "day_time",
    "days_and_time_duration" => "day_time",
    "dayTimeDuration" => "day_time",
    "years and months duration" => "year_month",
    "years_and_months_duration" => "year_month",
    "yearMonthDuration" => "year_month"
  }

  # DMN 1.6 Table 62 distinguishes an unmappable type from a negative test.
  def instance?(value, type, context) do
    case resolve(type, context) do
      :invalid ->
        Diagnostics.report(:type_error, :instance_of)
        nil

      target when is_nil(value) ->
        target == "Null"

      target ->
        accepts?(value, target, context)
    end
  end

  def function_item?(value, signature, context) do
    target = signature_type(signature, context)
    accepts?(value, target, context)
  end

  def convert(value, nil, _), do: {:ok, value}

  def convert(value, type, context) do
    target = resolve(type, context)

    target =
      case target do
        {:named, item} -> expand(item, context, [])
        _ -> target
      end

    case {target, value} do
      {:invalid, _} -> :error
      {_, nil} -> {:ok, nil}
      {"Any", _} -> {:ok, value}
      {{:list, _}, v} when not is_list(v) -> check([v], target, context)
      {{:list, _}, v} -> check(v, target, context)
      {_, [v]} -> scalar(v, target, context)
      _ -> scalar(value, target, context)
    end
  end

  defp scalar(%Date{} = day, "date_time", _) do
    {:ok, midnight} = Boxic.FEEL.Time.new(0, 0, 0, {:offset, 0})
    {:ok, Boxic.FEEL.DateTime.new(day, midnight)}
  end

  defp scalar(value, target, context), do: check(value, target, context)

  defp check(value, target, context) do
    if accepts?(value, target, context), do: {:ok, value}, else: :error
  end

  # A decision service may obtain its input and result types from different
  # documents. Resolve each declaration with its own namespace lookup.
  def declared(type, context), do: {:declared, resolve(type || "Any", context)}

  defp resolve({:declared, type}, _), do: type

  defp resolve(type, context) when is_binary(type) do
    tokens = String.split(type, ~r/(->|[<>:,])/, include_captures: true, trim: true)

    case parse(Enum.map(tokens, &String.trim/1), context) do
      {target, []} -> target
      _ -> :invalid
    end
  catch
    :invalid_type -> :invalid
  end

  defp resolve(_, _), do: :invalid

  # Consume exactly one type at a time, retaining delimiters for its parent.
  defp parse([kind, "<" | rest], context) when kind in ["list", "range"] do
    case parse(rest, context) do
      {inner, [">" | tail]} -> {{if(kind == "list", do: :list, else: :range), inner}, tail}
      _ -> throw(:invalid_type)
    end
  end

  defp parse(["context", "<" | rest], context), do: fields(rest, context, %{})
  defp parse(["function", "<" | rest], context), do: parameters(rest, context, [])

  defp parse([name | rest], context) do
    name = Boxic.FEEL.Names.primitive_name(name)
    name = Map.get(@aliases, name, name)

    cond do
      name in @primitives -> {name, rest}
      item = find_type(context, name) -> {{:named, item}, rest}
      Extension.lookup(name) -> {name, rest}
      true -> throw(:invalid_type)
    end
  end

  defp parse([], _), do: throw(:invalid_type)

  defp fields([">" | rest], _, fields), do: {{:context, fields}, rest}

  defp fields([key, ":" | rest], context, fields) when not is_map_key(fields, key) do
    case parse(rest, context) do
      {type, [",", next | tail]} when next != ">" ->
        fields([next | tail], context, Map.put(fields, key, type))

      {type, [">" | tail]} ->
        {{:context, Map.put(fields, key, type)}, tail}

      _ ->
        throw(:invalid_type)
    end
  end

  defp fields(_, _, _), do: throw(:invalid_type)

  defp parameters([">", "->" | rest], context, types) do
    {output, tail} = parse(rest, context)
    {{:function, Enum.reverse(types), output}, tail}
  end

  defp parameters(tokens, context, types) do
    case parse(tokens, context) do
      {type, [",", next | rest]} when next != ">" ->
        parameters([next | rest], context, [type | types])

      {type, [">", "->" | _] = tail} ->
        parameters(tail, context, [type | types])

      _ ->
        throw(:invalid_type)
    end
  end

  # Keep the declaring namespace on each lazy reference. FEEL does not
  # depend on DMN and never executes functions to discover a type.
  defp find_type(context, name) do
    case Map.get(context, __MODULE__) do
      {namespace, lookup} when is_function(lookup, 2) -> lookup.(namespace, name)
      _ -> nil
    end
  end

  defp signature_type(signature, context) do
    {:function, Enum.map(signature.parameters, &resolve(&1.type_ref || "Any", context)),
     resolve(signature.output_type_ref || "Any", context)}
  end

  defp definition({ns, %{is_collection: true} = item}, _),
    do: {:list, {:named, {ns, %{item | is_collection: false}}}}

  defp definition({ns, %{components: [_ | _] = fields}}, _),
    do: {:context, Map.new(fields, &{&1.name, {:named, {ns, &1}}})}

  defp definition({ns, item}, context) do
    {_, lookup} = Map.fetch!(context, __MODULE__)
    local = Map.put(context, __MODULE__, {ns, lookup})

    case item do
      %{function_item: %{} = signature} -> signature_type(signature, local)
      %{type_ref: type} when is_binary(type) -> resolve(type, local)
      _ -> "Any"
    end
  end

  defp accepts?(_, :invalid, _), do: false
  defp accepts?(nil, _, _), do: true
  defp accepts?(_, "Any", _), do: true

  defp accepts?(value, {:named, item}, context) do
    # Recursive structures consume a value component before revisiting the type.
    accepts?(value, expand(item, context, []), context)
  end

  defp accepts?(value, {:list, type}, context) when is_list(value),
    do: Enum.all?(value, &accepts?(&1, type, context))

  defp accepts?(%Range{} = r, {:range, type}, context),
    do:
      (r.start == :unbounded or accepts?(r.start, type, context)) and
        (r.end == :unbounded or accepts?(r.end, type, context))

  defp accepts?(value, {:context, fields}, context) when is_non_struct_map(value),
    do:
      Enum.all?(fields, fn {k, t} -> Map.has_key?(value, k) and accepts?(value[k], t, context) end)

  defp accepts?(%Function{} = fun, {:function, args, output}, context) do
    params = Enum.map(fun.params, fn {_, type} -> resolve(type || "Any", fun.closure) end)
    bindings = Map.new(Enum.zip(fun.params, args), fn {{key, _}, type} -> {key, type} end)
    bindings = Map.put(bindings, :closure, fun.closure)
    arguments?(args, params, context) and conforms?(infer(fun.body, bindings), output, context)
  end

  defp accepts?({:external_function, _}, {:function, _, _}, _), do: true

  defp accepts?({:builtin, _} = fun, {:function, _, _} = target, context),
    do: conforms?(fun, target, context)

  defp accepts?(value, type, _) when is_binary(type), do: primitive(value) == type
  defp accepts?(_, _, _), do: false

  defp expand(item, context, seen) do
    if item in seen do
      :invalid
    else
      case definition(item, context) do
        {:named, next} -> expand(next, context, [item | seen])
        other -> other
      end
    end
  end

  defp primitive(%Duration{kind: kind}), do: Atom.to_string(kind)
  defp primitive(nil), do: "Null"

  defp primitive(value) do
    case Boxic.FEEL.Semantics.kind(value) do
      nil ->
        case Extension.owner(value) do
          {_, d} -> d.name
          nil -> :unknown
        end

      kind ->
        Atom.to_string(kind)
    end
  end

  # Static analysis uses the same overload selection and lexical inference
  # as structural function tests. Keep diagnostics local to this traversal.
  def analyze(source, declarations, context) do
    types =
      Map.new(declarations, fn {name, declaration} ->
        {name, if(is_binary(declaration), do: resolve(declaration, context), else: :invalid)}
      end)

    if Enum.any?(types, fn {name, t} -> not is_binary(name) or name == "" or t == :invalid end) do
      {:error,
       Boxic.FEEL.Error.new(:invalid_type, "expected string names and FEEL type declarations")}
    else
      names = Map.new(types, fn {name, t} -> {name, shape(t)} end)

      with {:ok, ast} <- Boxic.FEEL.parse(source, names) do
        analyze_tree(ast, types, Map.merge(names, context))
      end
    end
  end

  defp shape({:context, fields}), do: Map.new(fields, fn {k, t} -> {k, shape(t)} end)
  defp shape({:list, t}), do: [shape(t)]
  defp shape(_), do: nil

  defp analyze_tree(ast, types, context) do
    token = make_ref()
    bindings = Map.merge(types, %{closure: context, analysis: token})

    try do
      type = public_type(infer(ast, bindings))
      diagnostics = Process.get(token, []) |> Enum.reverse() |> Enum.uniq()

      {:ok,
       %{
         type: type,
         diagnostics: diagnostics,
         references: Boxic.FEEL.References.collect(ast, context)
       }}
    after
      Process.delete(token)
    end
  end

  defp public_type(t) when is_binary(t), do: t
  defp public_type({kind, t}) when kind in [:range, :list], do: {kind, public_type(t)}

  defp public_type({:context, fields}),
    do: {:context, Map.new(fields, fn {k, t} -> {k, public_type(t)} end)}

  defp public_type({:function, params, result}),
    do: {:function, Enum.map(params, &public_type/1), public_type(result)}

  defp public_type({:closure, params, body, scope}) do
    args = Enum.map(params, fn {_, t} -> resolve(t || "Any", scope.closure) end)
    local = Map.merge(scope, Map.new(Enum.zip(Enum.map(params, &elem(&1, 0)), args)))
    {:function, Enum.map(args, &public_type/1), public_type(infer(body, local))}
  end

  defp public_type(_), do: :unknown

  defp issue(%{analysis: token}, code, subject) do
    diagnostic = %{code: code, subject: subject}
    Process.put(token, [diagnostic | Process.get(token, [])])
    :unknown
  end

  defp issue(_, _, _), do: :unknown

  # Expose only scalar names. Internal closure types can contain host data.
  def infer_scalar(ast, context) do
    case infer(ast, %{closure: context}) do
      name when is_binary(name) -> name
      _ -> :unknown
    end
  end

  # Infer signatures without executing the body, including either branch of
  # an if and registered host functions. Keep the lexical scope on nested calls.
  defp infer({:call, callee, args}, bindings) do
    target = callable(callee, bindings)
    result = call_type(target, args, bindings)

    if result == :unknown and Map.has_key?(bindings, :analysis) do
      report_call(target, callee, args, bindings)
    end

    result
  end

  defp infer({:alternatives, branches, _dependencies}, bindings),
    do: BuiltinTypes.common(Enum.map(branches, &infer(&1, bindings)))

  defp infer({:declared, type}, _), do: type
  defp infer({:function, params, body}, bindings), do: {:closure, params, body, bindings}

  defp infer({:unary, :negate, expr}, bindings) do
    type = infer(expr, bindings)

    if Map.has_key?(bindings, :analysis) and
         type in ["string", "boolean", "date", "time", "date_time"],
       do: issue(bindings, :invalid_operands, :negate),
       else: type
  end

  defp infer({:unary, :not, expr}, bindings), do: boolean_type([expr], bindings)
  defp infer({:literal, value}, _), do: value_type(value)
  defp infer(nil, _), do: "Null"

  defp infer({:identifier, key}, bindings) do
    case Map.fetch(bindings, key) do
      {:ok, {:argument, type, _}} ->
        type

      {:ok, type} ->
        type

      :error ->
        case Map.fetch(bindings.closure, key) do
          {:ok, value} ->
            value_type(value)

          :error ->
            case Builtins.resolve(key) do
              {:ok, nil} when is_map_key(bindings, :dynamic_row) -> :unknown
              {:ok, nil} -> issue(bindings, :unknown_name, key)
              {:ok, fun} -> fun
            end
        end
    end
  end

  defp infer({:if, condition, yes, no}, bindings) do
    if Map.has_key?(bindings, :analysis) do
      infer(condition, bindings)
      # Inspect the unselected branch too without changing the predicted type.
      case known(condition, bindings) do
        {:literal, true} -> infer(no, bindings)
        {:literal, _} -> infer(yes, bindings)
        _ -> :ok
      end
    end

    case known(condition, bindings) do
      {:literal, true} -> infer(yes, bindings)
      {:literal, _} -> infer(no, bindings)
      _ -> BuiltinTypes.common([infer(yes, bindings), infer(no, bindings)])
    end
  end

  defp infer({:path, expr, key}, bindings) do
    source = infer(expr, bindings)

    case property(source, key, bindings.closure) do
      :unknown when source not in [:unknown, "Any"] -> issue(bindings, :unknown_property, key)
      type -> type
    end
  end

  defp infer({:descendant, expr, key}, bindings) do
    case infer(expr, bindings) do
      {:context, _} = source -> {:list, BuiltinTypes.common(descendants(source, key))}
      _ -> :unknown
    end
  end

  defp infer({:filter, source, predicate}, bindings) do
    case selected_item(source, predicate, bindings) do
      {:ok, expr} -> infer(expr, bindings)
      :unknown -> filter_type(source, predicate, bindings)
    end
  end

  defp infer({:range, _, _, first, last}, bindings),
    do: {:range, BuiltinTypes.common([infer(first, bindings), infer(last, bindings)])}

  defp infer({:unary_test, _, expr}, bindings), do: {:range, infer(expr, bindings)}
  defp infer({:sequence, first, _}, bindings), do: {:list, infer(first, bindings)}

  defp infer({:quantifier, _, key, source, body}, bindings) do
    if Map.has_key?(bindings, :analysis),
      do: infer(body, Map.put(bindings, key, element(infer(source, bindings))))

    "boolean"
  end

  defp infer({:between, a, b, c}, bindings), do: boolean_type([a, b, c], bindings)
  defp infer({:in, a, b}, bindings), do: boolean_type([a, b], bindings)
  defp infer({:instance_of, a, _}, bindings), do: boolean_type([a], bindings)

  defp infer({:for, key, source, body}, bindings),
    do: infer({:for, [{key, source}], body}, bindings)

  defp infer({:for, iterations, body}, bindings) do
    scope =
      Enum.reduce(iterations, bindings, fn {name, source}, scope ->
        Map.put(scope, name, element(infer(source, scope)))
      end)

    {:list, infer(body, Map.put(scope, "partial", {:list, "Any"}))}
  end

  defp infer({:context, entries}, bindings) do
    {named, result} = Enum.split_with(entries, fn {name, _} -> not is_nil(name) end)

    outer =
      if Map.has_key?(bindings, :analysis),
        do: Map.merge(bindings.closure, bindings),
        else: bindings.closure

    case Boxic.FEEL.ContextOrder.order(named, outer) do
      {:ok, ordered} ->
        {type, scope} = infer_fields(ordered, bindings)

        case result do
          [{nil, body}] -> infer(body, scope)
          _ -> type
        end

      :cycle ->
        issue(bindings, :cyclic_context, :context)
    end
  end

  defp infer({:list, items}, bindings),
    do: {:list, BuiltinTypes.common(Enum.map(items, &infer(&1, bindings)))}

  defp infer({:binary, op, a, b}, bindings)
       when op in [:eq, :neq, :lt, :gt, :lte, :gte, :and, :or],
       do: boolean_type([a, b], bindings)

  defp infer({:binary, op, a, b}, bindings) do
    left = infer(a, bindings)
    right = infer(b, bindings)

    type =
      case Extension.lookup(left) || Extension.lookup(right) do
        {_, d} -> if {op, left, right} in d.operators, do: d.name, else: :unknown
        nil -> arithmetic(op, left, right, BFEEL.enabled?(bindings.closure))
      end

    if type == :unknown and left not in [:unknown, "Any"] and right not in [:unknown, "Any"],
      do: issue(bindings, :invalid_operands, op),
      else: type
  end

  defp infer(_, _), do: :unknown

  defp boolean_type(nodes, bindings) do
    if Map.has_key?(bindings, :analysis), do: Enum.each(nodes, &infer(&1, bindings))
    "boolean"
  end

  defp call_type(target, args, bindings) do
    case target do
      {:builtin, name} ->
        with {:ok, ordered} <- Builtins.normalize_args(name, args) do
          infer_builtin(name, ordered, bindings)
        else
          _ -> :unknown
        end

      {:closure, _, _, _} = closure ->
        closure_result(closure, args, bindings)

      {:constructor, d} ->
        types =
          Enum.map(args, fn arg ->
            case infer(arg, bindings) do
              {:context, _} -> "context"
              type -> type
            end
          end)

        if types in d.signatures, do: d.name, else: :unknown

      {:registered, entry} ->
        registered_result(entry, args, bindings)

      {:function, params, type} ->
        if compatible_call?(args, params, bindings), do: type, else: :unknown

      _ ->
        :unknown
    end
  end

  defp report_call(:unknown, {:identifier, name}, _, bindings),
    do: issue(bindings, :unknown_function, name)

  defp report_call(target, callee, args, bindings) do
    subject =
      case callee do
        {:identifier, name} -> name
        _ -> :function
      end

    case target do
      {:builtin, id} ->
        code =
          if Boxic.FEEL.Catalog.accepts_arity?(id, length(args)),
            do: :invalid_arguments,
            else: :arity_error

        issue(bindings, code, subject)

      _ ->
        issue(bindings, :invalid_arguments, subject)
    end
  end

  # Select the syntax of a known position before combining element types.
  # Unknown positions still use the common type of the whole collection.
  defp selected_item({:list, items}, index, bindings) do
    with {:literal, %Decimal{} = n} <- known(index, bindings),
         true <- Decimal.integer?(n) and Decimal.compare(Decimal.abs(n), length(items)) != :gt,
         position when position != 0 <- Decimal.to_integer(n) do
      {:ok, Enum.at(items, if(position > 0, do: position - 1, else: position))}
    else
      _ -> :unknown
    end
  end

  defp selected_item(_, _, _), do: :unknown

  defp filter_type(source, predicate, bindings) do
    item = element(infer(source, bindings))

    fields =
      case item do
        {:context, fields} -> fields
        _ -> %{}
      end

    bindings =
      if item in [:unknown, "Any"], do: Map.put(bindings, :dynamic_row, true), else: bindings

    scope = bindings |> Map.merge(fields) |> Map.put("item", item)

    case infer(predicate, scope) do
      "number" -> item
      "boolean" -> {:list, item}
      _ -> :unknown
    end
  end

  defp compatible_call?(args, params, bindings) do
    length(args) == length(params) and
      Enum.all?(Enum.zip(args, params), fn {arg, param} ->
        converted_type(infer(arg, bindings), param, known(arg, bindings), bindings.closure) !=
          :invalid
      end)
  end

  # Bind types at the call site while resolving free names at the declaration.
  # An indirect call may pass a closure to itself. Do not unfold it recursively.
  defp closure_result({:closure, params, body, scope}, args, caller) do
    active = Map.get(caller, :active, [])
    names = Enum.map(params, &elem(&1, 0))

    with false <- body in active,
         {:ok, ordered} <- bind_arguments(names, args, %{}),
         {:ok, local} <- bind_types(params, ordered, scope, caller) do
      infer(body, Map.put(local, :active, [body | active]))
    else
      _ -> :unknown
    end
  end

  defp bind_arguments([], [], bound), do: {:ok, bound}

  defp bind_arguments(names, [{:named_arg, key, expr} | rest], bound) do
    case Enum.find(names, &Boxic.FEEL.Names.equal?(&1, key)) do
      nil -> :error
      name -> bind_arguments(List.delete(names, name), rest, Map.put(bound, name, expr))
    end
  end

  defp bind_arguments([key | names], [expr | rest], bound),
    do: bind_arguments(names, rest, Map.put(bound, key, expr))

  defp bind_arguments(_, _, _), do: :error

  defp bind_types(params, ordered, scope, caller) do
    Enum.reduce_while(params, {:ok, scope}, fn {key, target}, {:ok, local} ->
      expr = Map.fetch!(ordered, key)
      hint = known(expr, caller)

      actual = infer(expr, caller)
      declared = resolve(target || "Any", scope.closure)

      case converted_type(actual, declared, hint, scope.closure) do
        :invalid ->
          {:halt, :error}

        type ->
          fact = converted_hint(actual, type, hint)
          {:cont, {:ok, Map.put(local, key, {:argument, type, fact})}}
      end
    end)
  end

  defp converted_hint(t, t, hint), do: hint
  defp converted_hint({:list, _}, _, {:list, [v], scope}), do: known(v, scope)
  defp converted_hint(_, {:list, _}, hint), do: {:list, [hint], %{closure: %{}}}
  defp converted_hint(_, _, _), do: nil

  # §10.3.2.9.4 conversions belong to invocations, never to the contravariant
  # comparison of two function signatures. Unwrap only proven singletons.
  defp converted_type(actual, {:named, item}, hint, c),
    do: converted_type(actual, expand(item, c, []), hint, c)

  defp converted_type("date", "date_time", _, _), do: "date_time"

  defp converted_type({:list, t} = list, target, hint, c) do
    cond do
      conforms?(list, target, c) ->
        list

      match?({:list, [_], _}, hint) and not match?({:list, _}, target) ->
        converted_type(t, target, nil, c)

      true ->
        :invalid
    end
  end

  defp converted_type(actual, {:list, t}, _, c) do
    if conforms?(actual, t, c), do: {:list, actual}, else: :invalid
  end

  defp converted_type(actual, target, _, c),
    do: if(conforms?(actual, target, c), do: actual, else: :invalid)

  # Propagate literal facts only. Never invoke a function to learn a value.
  defp known({:identifier, key}, bindings) do
    case Map.fetch(bindings, key) do
      {:ok, {:argument, _, hint}} ->
        hint

      :error ->
        case Map.get(bindings.closure, key) do
          items when is_list(items) -> {:list, Enum.map(items, &{:literal, &1}), bindings}
          v when is_boolean(v) or is_binary(v) -> {:literal, v}
          _ -> nil
        end

      _ ->
        nil
    end
  end

  defp known({:filter, source, index}, bindings) do
    case selected_item(source, index, bindings) do
      {:ok, expr} -> known(expr, bindings)
      :unknown -> nil
    end
  end

  defp known({:unary, :negate, expr}, bindings) do
    case known(expr, bindings) do
      {:literal, %Decimal{} = n} -> {:literal, Decimal.negate(n)}
      _ -> nil
    end
  end

  defp known({:binary, op, left, right}, bindings) when op in [:eq, :neq, :plus] do
    with {:literal, a} <- known(left, bindings), {:literal, b} <- known(right, bindings) do
      constant(op, a, b)
    else
      _ -> nil
    end
  end

  defp known({:literal, _} = expr, _), do: expr
  defp known({:list, items}, scope), do: {:list, items, scope}
  defp known(_, _), do: nil

  # Bound string growth when a context repeatedly doubles prior entries.
  defp constant(:plus, a, b)
       when is_binary(a) and is_binary(b) and byte_size(a) + byte_size(b) <= 65_536,
       do: {:literal, a <> b}

  defp constant(op, a, b) when op in [:eq, :neq] do
    case Semantics.equal(a, b) do
      result when is_boolean(result) -> {:literal, if(op == :eq, do: result, else: not result)}
      _ -> nil
    end
  end

  defp constant(_, _, _), do: nil

  defp callable({:identifier, name} = expr, bindings) do
    case ExternalFunctions.resolve(bindings.closure, name) do
      {:ok, {:external_function, _}} ->
        {registry, _} = Map.fetch!(bindings.closure, ExternalFunctions)
        {:registered, Map.fetch!(registry.entries, name)}

      {:ok, fun} ->
        fun

      :error ->
        case {infer(expr, Map.delete(bindings, :analysis)), Extension.lookup(name)} do
          {:unknown, {_, d}} -> {:constructor, d}
          {type, _} -> type
        end
    end
  end

  defp callable(expr, bindings), do: infer(expr, bindings)

  # Registry metadata is a boundary contract, not permission to run a host
  # function during inspection. Untyped callbacks have no known result type.
  defp registered_result(%{parameters: parameters, returns: returns}, args, bindings) do
    params =
      case List.last(parameters) do
        {:varargs, t} ->
          fixed = Enum.drop(parameters, -1)
          fixed ++ List.duplicate(t, max(0, length(args) - length(fixed)))

        _ ->
          parameters
      end

    actual = Enum.map(args, &infer(&1, bindings))

    if arguments?(actual, Enum.map(params, &boundary_type/1), bindings.closure),
      do: boundary_type(returns),
      else: :unknown
  end

  defp boundary_type(t) when t in [:number, :float, :integer], do: "number"
  defp boundary_type(t) when t in [:char, :string], do: "string"
  defp boundary_type(:boolean), do: "boolean"
  defp boundary_type(:feel), do: "Any"
  defp boundary_type(_), do: :invalid

  defp infer_fields(entries, bindings) do
    {fields, scope} =
      Enum.map_reduce(entries, bindings, fn {key, expr}, scope ->
        type = infer(expr, scope)
        {{key, type}, Map.put(scope, key, {:argument, type, known(expr, scope)})}
      end)

    {{:context, Map.new(fields)}, scope}
  end

  # Table 82. A homogeneous list type loses field names and overwrite order.
  # Inspect the separate entries in their original lexical scope when available.
  defp infer_builtin("context", [{:call, callee, args}] = ordered, bindings) do
    with {:builtin, "get_entries"} <- callable(callee, bindings),
         {:ok, [source]} <- Builtins.normalize_args("get_entries", args),
         {:context, _} = context <- infer(source, bindings) do
      context
    else
      _ -> generic_builtin("context", ordered, bindings)
    end
  end

  defp infer_builtin("context", [{:context, _} = entry], bindings),
    do: combine_contexts("context", [entry], bindings)

  defp infer_builtin(name, [arg], bindings) when name in ["context", "context_merge"] do
    case known(arg, bindings) do
      {:list, items, scope} -> combine_contexts(name, items, scope)
      _ -> generic_builtin(name, [arg], bindings)
    end
  end

  defp infer_builtin(name, args, bindings), do: generic_builtin(name, args, bindings)

  defp generic_builtin(name, args, bindings) do
    actual = Enum.map(args, &infer(&1, bindings))
    builtin_result(name, Enum.map(args, &known(&1, bindings)), actual, bindings.closure)
  end

  defp combine_contexts(name, items, bindings) do
    Enum.reduce_while(items, {:context, %{}}, fn item, {:context, fields} ->
      case context_item(item, bindings) do
        {{:context, entries}, _} when name == "context_merge" ->
          {:cont, {:context, Map.merge(fields, entries)}}

        {{:context, %{"key" => "string", "value" => type}}, hint} ->
          case hint do
            {:literal, key} when is_binary(key) and not is_map_key(fields, key) ->
              {:cont, {:context, Map.put(fields, key, type)}}

            {:literal, _} ->
              {:halt, :unknown}

            _ ->
              {:cont, {:context, fields}}
          end

        _ ->
          {:halt, :unknown}
      end
    end)
  end

  defp context_item({:context, entries}, bindings) do
    {type, scope} = infer_fields(entries, bindings)
    {type, known({:identifier, "key"}, scope)}
  end

  defp context_item({:literal, %{"key" => key} = entry}, _),
    do: {value_type(entry), {:literal, key}}

  defp context_item(expr, bindings), do: {infer(expr, bindings), nil}

  defp put_path({:context, fields}, [key], type) when is_binary(key) and key != "",
    do: {:context, Map.put(fields, key, type)}

  defp put_path({:context, fields}, [key | rest], type) when is_binary(key) and key != "" do
    case put_path(Map.get(fields, key), rest, type) do
      {:context, _} = nested -> {:context, Map.put(fields, key, nested)}
      _ -> :unknown
    end
  end

  defp put_path(_, _, _), do: :unknown

  defp builtin_result("context_put", [_, {:list, keys, scope}, _], [context, _, type], _) do
    path =
      for key <- keys do
        case known(key, scope) do
          {:literal, name} -> name
          _ -> nil
        end
      end

    put_path(context, path, type)
  end

  defp builtin_result("context_merge", _, [{:context, _} = context], _), do: context

  defp builtin_result("get_entries", _, [{:context, fields}], _) do
    value = BuiltinTypes.common(Map.values(fields))
    {:list, {:context, %{"key" => "string", "value" => value}}}
  end

  defp builtin_result("range", [{:literal, text}], _, _) when is_binary(text) do
    case Range.parse_literal(text) do
      {:ok, range} -> value_type(range)
      :error -> :unknown
    end
  end

  defp builtin_result("duration", [{:literal, text}], _, _) when is_binary(text) do
    case Duration.parse_iso8601(text) do
      {:ok, value} -> primitive(value)
      _ -> :unknown
    end
  end

  defp builtin_result("get_value", [_, {:literal, key}], [{:context, fields}, _], _)
       when is_binary(key),
       do: Map.get(fields, key, :unknown)

  defp builtin_result("context_put", [_, {:literal, key}, _], [{:context, fields}, _, type], _)
       when is_binary(key),
       do: {:context, Map.put(fields, key, type)}

  defp builtin_result(name, hints, actual, context) do
    signatures = BuiltinTypes.signatures(name, actual)

    Enum.find_value(signatures, fn {params, result} ->
      if arguments?(actual, params, context), do: result
    end) || singleton_result(signatures, hints, actual, context)
  end

  defp singleton_result(signatures, hints, actual, context) do
    coerced =
      Enum.zip_with(actual, hints, fn
        {:list, t}, {:list, [_], _} -> t
        t, _ -> t
      end)

    Enum.find_value(signatures, :unknown, fn {params, result} ->
      if arguments?(coerced, params, context), do: result
    end)
  end

  defp value_type({:builtin, _} = fun), do: fun

  defp value_type(%Function{} = fun),
    do: infer({:function, fun.params, fun.body}, %{closure: fun.closure})

  defp value_type(%Range{} = r),
    do:
      {:range,
       BuiltinTypes.common(
         for bound <- [r.start, r.end], bound != :unbounded, do: primitive(bound)
       )}

  defp value_type(value) when is_non_struct_map(value),
    do:
      {:context, Map.new(OrderedContext.entries(value), fn {key, v} -> {key, value_type(v)} end)}

  defp value_type(value) when is_list(value),
    do: {:list, BuiltinTypes.common(Enum.map(value, &value_type/1))}

  defp value_type(value), do: primitive(value)

  defp element({:list, inner}), do: inner
  defp element(other), do: other

  defp property({:named, item}, key, c) do
    seen = Map.get(c, {__MODULE__, :properties}, MapSet.new())

    if MapSet.member?(seen, item) do
      :unknown
    else
      property(
        expand(item, c, []),
        key,
        Map.put(c, {__MODULE__, :properties}, MapSet.put(seen, item))
      )
    end
  end

  defp property({:context, fields}, key, _), do: Map.get(fields, key, :unknown)
  defp property({:list, t}, key, c), do: {:list, property(t, key, c)}
  defp property({:range, t}, key, _) when key in ~w(start end), do: t
  defp property({:range, _}, key, _) when key in ["start included", "end included"], do: "boolean"

  defp property(t, key, _)
       when t in ~w(date date_time) and key in ~w(year month day weekday value), do: "number"

  defp property(t, key, _) when t in ~w(time date_time) and key in ~w(hour minute second value),
    do: "number"

  defp property(t, "time offset", _) when t in ~w(time date_time), do: "day_time"
  defp property(t, "timezone", _) when t in ~w(time date_time), do: "string"
  defp property("year_month", key, _) when key in ~w(years months value), do: "number"
  defp property("day_time", key, _) when key in ~w(days hours minutes seconds value), do: "number"

  defp property(type, key, _) do
    case Extension.lookup(type) do
      {_, d} -> Map.get(d.properties, key, :unknown)
      nil -> :unknown
    end
  end

  defp descendants({:context, fields}, key) do
    Enum.flat_map(fields, fn {k, t} ->
      if k == key, do: [t | descendants(t, key)], else: descendants(t, key)
    end)
  end

  defp descendants({:list, t}, key), do: descendants(t, key)
  defp descendants(_, _), do: []

  @durations ~w(day_time year_month)
  defp arithmetic(_, "number", "number", _), do: "number"
  defp arithmetic(:plus, "string", "string", _), do: "string"

  defp arithmetic(op, l, r, true) when op in [:plus, :minus] and (l == "string" or r == "string"),
    do: "string"

  defp arithmetic(:minus, l, r, _) when l in ~w(date date_time) and r in ~w(date date_time),
    do: "day_time"

  defp arithmetic(:minus, "time", "time", _), do: "day_time"
  defp arithmetic(:div, t, t, _) when t in @durations, do: "number"
  defp arithmetic(op, t, t, _) when op in [:plus, :minus] and t in @durations, do: t
  defp arithmetic(op, t, "number", _) when op in [:mul, :div] and t in @durations, do: t
  defp arithmetic(:mul, "number", t, _) when t in @durations, do: t

  defp arithmetic(op, t, d, _)
       when op in [:plus, :minus] and t in ~w(date date_time) and d in @durations, do: t

  defp arithmetic(op, "time", "day_time", _) when op in [:plus, :minus], do: "time"

  defp arithmetic(:plus, d, t, b) when d in @durations and t in ~w(time date date_time),
    do: arithmetic(:plus, t, d, b)

  defp arithmetic(_, _, _, _), do: :unknown

  defp arguments?(expected, actual, context),
    do:
      length(expected) == length(actual) and
        Enum.zip(expected, actual) |> Enum.all?(fn {s, t} -> conforms?(s, t, context) end)

  defp conforms?(:invalid, _, _), do: false
  defp conforms?(_, :invalid, _), do: false
  defp conforms?(a, a, _), do: true

  defp conforms?({:named, a} = left, {:named, b} = right, c) do
    pair = {left, right}
    visited = Map.get(c, {__MODULE__, :seen}, MapSet.new())

    MapSet.member?(visited, pair) or
      conforms?(
        expand(a, c, []),
        expand(b, c, []),
        Map.put(c, {__MODULE__, :seen}, MapSet.put(visited, pair))
      )
  end

  defp conforms?("Null", _, _), do: true
  defp conforms?(_, "Any", _), do: true
  defp conforms?({:named, item}, t, c), do: conforms?(expand(item, c, []), t, c)
  defp conforms?(s, {:named, item}, c), do: conforms?(s, expand(item, c, []), c)
  defp conforms?({kind, s}, {kind, t}, c) when kind in [:range, :list], do: conforms?(s, t, c)

  defp conforms?({:context, s}, {:context, t}, c),
    do: Enum.all?(t, fn {k, v} -> Map.has_key?(s, k) and conforms?(s[k], v, c) end)

  defp conforms?({:closure, params, body, scope}, {:function, args, output}, context) do
    declared = Enum.map(params, fn {_, t} -> resolve(t || "Any", scope.closure) end)
    bound = Map.new(Enum.zip(params, args), fn {{key, _}, t} -> {key, t} end)

    arguments?(args, declared, context) and
      conforms?(infer(body, Map.merge(scope, bound)), output, context)
  end

  defp conforms?({:builtin, name}, {:function, args, output}, context) do
    Enum.any?(BuiltinTypes.signatures(name, args), fn {params, result} ->
      arguments?(args, params, context) and conforms?(result, output, context)
    end)
  end

  defp conforms?({:function, a, s}, {:function, b, t}, c),
    do: arguments?(b, a, c) and conforms?(s, t, c)

  defp conforms?(_, _, _), do: false
end
