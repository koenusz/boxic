defmodule Boxic.FEEL.Evaluator do
  @moduledoc false
  alias Boxic.FEEL.{
    BFEEL,
    Builtins,
    Diagnostics,
    Duration,
    Error,
    ExternalFunctions,
    Function,
    Range,
    Semantics
  }

  alias Boxic.FEEL.DateTime, as: FeelDateTime
  alias Boxic.FEEL.Time, as: FeelTime

  @epoch_gregorian_days Date.to_gregorian_days(~D[1970-01-01])

  def evaluate_unary_test(test_expression, value, context) do
    result = run_unary_test(test_expression, value, context)
    if BFEEL.enabled?(context), do: BFEEL.boolean_result(result), else: result
  end

  defp run_unary_test(expression, value, context) do
    with {:ok, tokens} <- Boxic.FEEL.Tokenizer.tokens(expression, context),
         {:ok, entry} <- Boxic.FEEL.Parser.parse_entry(tokens) do
      match_entry(entry, value, context)
    end
  end

  defp match_entry(:wildcard, _, _), do: {:ok, true}

  defp match_entry({kind, tests}, value, context) do
    result =
      Enum.reduce_while(tests, {:ok, false}, fn test, {:ok, previous} ->
        case match_test(test, value, context) do
          {:ok, true} -> {:halt, {:ok, true}}
          {:ok, other} -> {:cont, {:ok, feel_or(previous, other)}}
          error -> {:halt, error}
        end
      end)

    with {:ok, matched} <- result do
      matched = if BFEEL.enabled?(context) and is_nil(matched), do: false, else: matched
      {:ok, if(kind == :negative, do: feel_not(matched), else: matched)}
    end
  end

  defp match_test(test, value, context) do
    if placeholder?(test) do
      with {:ok, result} <- eval(test, Map.put(context, "?", value)) do
        {:ok, if(is_boolean(result), do: result)}
      end
    else
      evaluate_in(value, test, context)
    end
  end

  defp placeholder?({:identifier, "?"}), do: true
  defp placeholder?(node) when is_tuple(node), do: placeholder?(Tuple.to_list(node))
  defp placeholder?(nodes) when is_list(nodes), do: Enum.any?(nodes, &placeholder?/1)
  defp placeholder?(_), do: false

  def eval({:literal, value}, _context), do: {:ok, value}

  def eval({:identifier, name}, context) do
    case Map.fetch(context, name) do
      {:ok, value} ->
        {:ok, value}

      :error ->
        Builtins.resolve(name)
    end
  end

  def eval({:list, items}, context) do
    eval_list(items, context, [])
  end

  def eval({:context, entries}, context) do
    names = Enum.map(entries, &elem(&1, 0))

    if length(names) == length(Enum.uniq(names)) do
      case Boxic.FEEL.ContextOrder.order(entries, context) do
        {:ok, ordered} ->
          eval_context_entries(ordered, context, %{})

        :cycle ->
          Diagnostics.report(:cyclic_context, :context)
          {:ok, nil}
      end
    else
      Diagnostics.report(:duplicate_key, :context)
      {:ok, nil}
    end
  end

  def eval({:path, expr, key}, context) do
    with {:ok, value} <- eval(expr, context) do
      case value do
        list when is_list(list) ->
          {:ok, Enum.map(list, fn item -> if is_map(item), do: Map.get(item, key), else: nil end)}

        map when is_map(map) ->
          result = property_value(map, key)

          if is_nil(result) and
               ((not is_struct(map) and not Map.has_key?(map, key)) or is_struct(map, Duration)) do
            Diagnostics.report(:missing_property, :path)
          end

          {:ok, result}

        {:unary_test_value, operator, _operand} = unary_test
        when operator in [:lt, :lte, :gt, :gte, :eq] ->
          {:ok, property_value(unary_test, key)}

        _ ->
          Diagnostics.report(:missing_property, :path)
          {:ok, nil}
      end
    end
  end

  # DMN 1.6 descendant expression (`e...name`, grammar rule 68): the values of every
  # entry called `name` in a context and, recursively, in the contexts nested in it.
  def eval({:descendant, expr, key}, context) do
    with {:ok, value} <- eval(expr, context) do
      if is_map(value) and not is_struct(value),
        do: {:ok, descendant_values(value, key)},
        else: {:ok, nil}
    end
  end

  def eval({:filter, source_expr, predicate}, context) do
    with {:ok, source} <- eval(source_expr, context) do
      case source do
        list when is_list(list) ->
          eval_list_filter(list, predicate, context)

        scalar ->
          eval_scalar_filter(scalar, predicate, context)
      end
    end
  end

  def eval({:range, start_inclusive, end_inclusive, start_ast, end_ast}, context) do
    with {:ok, start_value} <- eval(start_ast, context),
         {:ok, end_value} <- eval(end_ast, context) do
      {:ok,
       %Range{
         start: start_value,
         end: end_value,
         start_inclusive: start_inclusive,
         end_inclusive: end_inclusive
       }}
    end
  end

  def eval({:if, condition_ast, then_ast, else_ast}, context) do
    with {:ok, condition} <- eval(condition_ast, context) do
      case condition do
        true ->
          eval(then_ast, context)

        false ->
          eval(else_ast, context)

        nil ->
          eval(else_ast, context)

        _ ->
          Diagnostics.recover(
            {:error, error(:type_error, "if condition must be boolean")},
            :condition
          )
      end
    end
  end

  def eval({:in, value_ast, tests_ast}, context) do
    with {:ok, value} <- eval(value_ast, context) do
      result = evaluate_in(value, tests_ast, context)

      if result == {:ok, nil} and not BFEEL.enabled?(context),
        do: Diagnostics.report(:type_error, :in)

      if BFEEL.enabled?(context), do: BFEEL.boolean_result(result), else: result
    end
  end

  def eval({:between, value_ast, lower_ast, upper_ast}, context) do
    with {:ok, value} <- eval(value_ast, context),
         {:ok, lower} <- eval(lower_ast, context),
         {:ok, upper} <- eval(upper_ast, context),
         {:ok, above} <- binary_operation(context, :gte, value, lower),
         {:ok, below} <- binary_operation(context, :lte, value, upper) do
      {:ok, feel_and(above, below)}
    end
  end

  def eval({:instance_of, value_ast, type}, context) do
    with {:ok, value} <- eval(value_ast, context) do
      {:ok, instance_of?(value, type, context)}
    end
  end

  def eval({:unary_test, operator, operand_ast}, context) do
    with {:ok, operand} <- eval(operand_ast, context) do
      {:ok, {:unary_test_value, operator, operand}}
    end
  end

  def eval({:sequence, first_ast, last_ast}, context) do
    with {:ok, first} <- eval(first_ast, context),
         {:ok, last} <- eval(last_ast, context) do
      {:ok, {:sequence, first, last}}
    end
  end

  def eval({:for, var, source_ast, body_ast}, context) do
    with {:ok, source} <- eval(source_ast, context) do
      case source do
        list when is_list(list) ->
          list
          |> Enum.reduce_while({:ok, []}, fn item, {:ok, acc} ->
            scoped_context = Map.put(context, var, item)

            case eval(body_ast, scoped_context) do
              {:ok, value} -> {:cont, {:ok, acc ++ [value]}}
              {:error, %Error{} = e} -> {:halt, {:error, e}}
            end
          end)

        _ ->
          {:error, error(:type_error, "for-expression source must be a list")}
      end
    end
  end

  def eval({:for, bindings, body_ast}, context) when is_list(bindings) do
    with {:ok, contexts} <- expand_for_contexts(bindings, [context]) do
      Enum.reduce_while(contexts, {:ok, []}, fn scoped_context, {:ok, acc} ->
        case eval(body_ast, Map.put(scoped_context, "partial", acc)) do
          {:ok, value} -> {:cont, {:ok, acc ++ [value]}}
          {:error, %Error{} = error} -> {:halt, {:error, error}}
        end
      end)
    end
  end

  def eval({:quantifier, kind, var, source_ast, predicate_ast}, context) do
    with {:ok, source} <- eval(source_ast, context) do
      case source do
        list when is_list(list) ->
          quantify(list, kind, var, predicate_ast, context)

        _ ->
          Diagnostics.report(:type_error, :quantifier)
          {:ok, nil}
      end
    end
  end

  def eval({:function, params, body}, context) do
    {:ok, %Function{params: params, body: body, closure: context}}
  end

  def eval({:call, callee_ast, args_ast}, context) do
    with {:ok, callee} <- resolve_callable(callee_ast, context),
         {:ok, arg_values} <- eval_call_args(args_ast, context, []) do
      call = fn args ->
        case callee do
          {:builtin, "range"} -> apply_range_function(args, context)
          _ -> apply_function(callee, args)
        end
      end

      case {callee, BFEEL.enabled?(context)} do
        {{:builtin, name}, true} ->
          BFEEL.builtin(name, arg_values, call)

        {{:builtin, name}, _} ->
          result = with {:ok, args} <- Builtins.normalize_args(name, arg_values), do: call.(args)
          Diagnostics.recover(result, :builtin)

        {%Function{}, _} ->
          Diagnostics.recover(call.(arg_values), :function)

        _ ->
          call.(arg_values)
      end
    end
  end

  def eval({:unary, :not, expr}, context) do
    with {:ok, value} <- eval(expr, context) do
      if value not in [nil, true, false],
        do:
          Diagnostics.report(
            :type_error,
            :not,
            if(BFEEL.enabled?(context), do: :warning, else: :error)
          )

      {:ok, if(BFEEL.enabled?(context), do: BFEEL.negate(value), else: feel_not(value))}
    end
  end

  def eval({:unary, :negate, expr}, context) do
    with {:ok, value} <- eval(expr, context) do
      case value do
        nil -> {:ok, nil}
        %Decimal{} = decimal -> finite_number(fn -> decimal_negate(decimal) end)
        %Duration{} = duration -> {:ok, Duration.negate(duration)}
        _ -> {:error, error(:type_error, "negation requires a number")}
      end
    end
  end

  def eval({:binary, op, left, right}, context) do
    with {:ok, left_value} <- eval(left, context),
         {:ok, right_value} <- eval(right, context) do
      binary_operation(context, op, left_value, right_value)
    end
  end

  # Operators are evaluated by FEEL unless the context selects the B-FEEL dialect.
  defp binary_operation(context, op, left, right) do
    bfeel = BFEEL.enabled?(context)

    cond do
      op == :div and match?(%Decimal{coef: 0}, right) and
          (is_struct(left, Decimal) or is_struct(left, Duration)) ->
        Diagnostics.report(:division_by_zero, :div, if(bfeel, do: :warning, else: :error))
        if bfeel, do: BFEEL.binary(op, left, right, &eval_binary/3), else: {:ok, nil}

      bfeel ->
        BFEEL.binary(op, left, right, &eval_binary/3)

      true ->
        case eval_binary(op, left, right) do
          {:ok, nil} when op not in [:and, :or] ->
            Diagnostics.report(:type_error, op)
            {:ok, nil}

          result ->
            Diagnostics.recover(result, op)
        end
    end
  end

  defp property_value(%Date{} = value, "year"), do: decimal_new(value.year)
  defp property_value(%Date{} = value, "month"), do: decimal_new(value.month)
  defp property_value(%Date{} = value, "day"), do: decimal_new(value.day)
  defp property_value(%Date{} = value, "weekday"), do: decimal_new(Date.day_of_week(value))

  # DMN 1.6 `value` property (Table 66). A date is equivalent to a date and time at
  # UTC midnight, so its value is the number of seconds between the epoch and then.
  defp property_value(%Date{} = value, "value"),
    do: decimal_new((Date.to_gregorian_days(value) - @epoch_gregorian_days) * 86_400)

  # valuedt is only defined for date-times with a UTC form; a floating (zone-less)
  # date-time has no position on the timeline, so its value is null.
  defp property_value(%FeelDateTime{} = value, "value") do
    case FeelDateTime.instant_seconds(value) do
      {:ok, seconds} -> Decimal.sub(seconds, decimal_new(@epoch_gregorian_days * 86_400))
      :error -> nil
    end
  end

  defp property_value(%FeelTime{} = value, "value"), do: FeelTime.local_seconds(value)

  defp property_value(%Duration{kind: :year_month, months: months}, "value"),
    do: decimal_new(months)

  defp property_value(%Duration{kind: :day_time, seconds: seconds}, "value"),
    do: if(is_integer(seconds), do: decimal_new(seconds), else: seconds)

  defp property_value(%FeelDateTime{date: date}, key) when key in ~w(year month day weekday),
    do: property_value(date, key)

  defp property_value(%FeelDateTime{time: time}, key), do: property_value(time, key)
  defp property_value(%FeelTime{} = value, "hour"), do: decimal_new(value.hour)
  defp property_value(%FeelTime{} = value, "minute"), do: decimal_new(value.minute)
  defp property_value(%FeelTime{} = value, "second"), do: value.second

  defp property_value(%FeelTime{zone: {:offset, seconds}}, "time offset"),
    do: Duration.from_seconds(seconds)

  defp property_value(%FeelTime{}, "time offset"), do: nil
  defp property_value(%FeelTime{zone: {:iana, name}}, "timezone"), do: name
  defp property_value(%FeelTime{}, "timezone"), do: nil

  defp property_value(%Duration{kind: :year_month, months: months}, "years"),
    do: decimal_new(div(months, 12))

  defp property_value(%Duration{kind: :year_month, months: months}, "months"),
    do: decimal_new(rem(months, 12))

  defp property_value(%Duration{}, key) when key in ~w(years months), do: nil

  defp property_value(%Duration{kind: :day_time, seconds: seconds}, "days"),
    do: seconds_component(seconds, 86_400, :quotient)

  defp property_value(%Duration{kind: :day_time, seconds: seconds}, "hours"),
    do: seconds_component(seconds, 3_600, :remainder)

  defp property_value(%Duration{kind: :day_time, seconds: seconds}, "minutes"),
    do: seconds_component(seconds, 60, :remainder)

  defp property_value(%Duration{kind: :day_time, seconds: seconds}, "seconds") do
    {whole, fraction} = Duration.split_seconds(seconds)
    decimal_add(decimal_new(rem(whole, 60)), fraction)
  end

  defp property_value(%Duration{}, key) when key in ~w(days hours minutes seconds), do: nil

  defp property_value(%Range{} = value, "start"), do: value.start
  defp property_value(%Range{} = value, "end"), do: value.end
  defp property_value(%Range{} = value, "start included"), do: value.start_inclusive
  defp property_value(%Range{} = value, "end included"), do: value.end_inclusive

  defp property_value({:unary_test_value, operator, operand}, property)
       when operator in [:lt, :lte, :gt, :gte, :eq] do
    range =
      case operator do
        :lt -> %Range{start: nil, end: operand, start_inclusive: false, end_inclusive: false}
        :lte -> %Range{start: nil, end: operand, start_inclusive: false, end_inclusive: true}
        :gt -> %Range{start: operand, end: nil, start_inclusive: false, end_inclusive: false}
        :gte -> %Range{start: operand, end: nil, start_inclusive: true, end_inclusive: false}
        :eq -> %Range{start: operand, end: operand, start_inclusive: true, end_inclusive: true}
      end

    property_value(range, property)
  end

  defp property_value(map, key), do: Map.get(map, key)

  defp descendant_values(context, key) do
    Enum.flat_map(context, fn {entry_key, entry_value} ->
      matches = if entry_key == key, do: [entry_value], else: []
      matches ++ nested_descendant_values(entry_value, key)
    end)
  end

  defp nested_descendant_values(value, key) when is_map(value) and not is_struct(value),
    do: descendant_values(value, key)

  defp nested_descendant_values(values, key) when is_list(values),
    do: Enum.flat_map(values, &nested_descendant_values(&1, key))

  defp nested_descendant_values(_value, _key), do: []

  defp seconds_component(seconds, divisor, :quotient) do
    {whole, _fraction} = Duration.split_seconds(seconds)
    decimal_new(div(whole, divisor))
  end

  defp seconds_component(seconds, divisor, :remainder) do
    {whole, _fraction} = Duration.split_seconds(seconds)
    decimal_new(rem(div(whole, divisor), if(divisor == 3_600, do: 24, else: 60)))
  end

  defp resolve_callable({:identifier, name}, context) do
    case ExternalFunctions.resolve(context, name) do
      {:ok, callable} ->
        {:ok, callable}

      :error ->
        case Map.fetch(context, name) do
          {:ok, callable} -> {:ok, callable}
          :error -> {:error, error(:unknown_identifier, "unknown identifier #{inspect(name)}")}
        end
    end
  end

  defp resolve_callable(ast, context), do: eval(ast, context)

  defp eval_call_args([], _context, acc), do: {:ok, Enum.reverse(acc)}

  defp eval_call_args([{:named_arg, name, value_ast} | rest], context, acc) do
    with {:ok, value} <- eval(value_ast, context) do
      eval_call_args(rest, context, [{:named_arg, name, value} | acc])
    end
  end

  defp eval_call_args([arg_ast | rest], context, acc) do
    with {:ok, value} <- eval(arg_ast, context) do
      eval_call_args(rest, context, [value | acc])
    end
  end

  defp eval_list([], _context, acc), do: {:ok, acc}

  defp eval_list([item_ast | rest], context, acc) do
    with {:ok, value} <- eval(item_ast, context) do
      eval_list(rest, context, acc ++ [value])
    end
  end

  defp eval_context_entries([], _context, acc), do: {:ok, acc}

  defp eval_context_entries([{key, value_ast} | rest], context, acc) do
    scoped_context = Map.merge(context, acc)

    with {:ok, value} <- eval(value_ast, scoped_context) do
      eval_context_entries(rest, context, Map.put(acc, key, value))
    end
  end

  defp expand_for_contexts([], contexts), do: {:ok, contexts}

  defp expand_for_contexts([{variable, source_ast} | rest], contexts) do
    contexts
    |> Enum.reduce_while({:ok, []}, fn scoped_context, {:ok, acc} ->
      with {:ok, source} <- eval(source_ast, scoped_context),
           {:ok, values} <- iteration_values(source) do
        expanded = Enum.map(values, &Map.put(scoped_context, variable, &1))
        {:cont, {:ok, acc ++ expanded}}
      else
        {:error, %Error{} = error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, expanded} -> expand_for_contexts(rest, expanded)
      {:error, %Error{} = error} -> {:error, error}
    end
  end

  defp iteration_values(values) when is_list(values), do: {:ok, values}

  defp iteration_values({:sequence, %Decimal{} = first, %Decimal{} = last}) do
    numeric_sequence(first, last, true)
  end

  defp iteration_values({:sequence, %Date{} = first, %Date{} = last}) do
    step = if Date.compare(first, last) in [:lt, :eq], do: 1, else: -1
    count = abs(Date.diff(last, first))
    {:ok, Enum.map(0..count, &Date.add(first, &1 * step))}
  end

  defp iteration_values(%Range{start: %Decimal{} = first, end: %Decimal{} = last}) do
    numeric_sequence(first, last, false)
  end

  defp iteration_values(_source),
    do: {:error, error(:type_error, "for-expression source must be a list or numeric range")}

  defp numeric_sequence(first, last, descending_allowed?) do
    with {:ok, first_integer} <- decimal_integer(first),
         {:ok, last_integer} <- decimal_integer(last),
         true <- descending_allowed? or first_integer <= last_integer do
      step = if first_integer <= last_integer, do: 1, else: -1

      values =
        first_integer
        |> Elixir.Range.new(last_integer, step)
        |> Enum.map(&decimal_new/1)

      {:ok, values}
    else
      false -> {:error, error(:evaluation_error, "range start must not exceed its end")}
      :error -> {:error, error(:type_error, "numeric iteration range requires integers")}
    end
  end

  defp eval_list_filter(list, predicate, context) do
    case eval(predicate, context) do
      {:ok, %Decimal{} = index} ->
        {:ok, list_index(list, index)}

      _ ->
        filtered =
          Enum.filter(list, fn item ->
            predicate_context = bind_item_context(context, item)

            case eval(predicate, predicate_context) do
              {:ok, true} -> true
              _ -> false
            end
          end)

        {:ok, filtered}
    end
  end

  defp eval_scalar_filter(scalar, predicate, context) do
    predicate_context = bind_item_context(context, scalar)

    case eval(predicate, predicate_context) do
      {:ok, true} -> {:ok, [scalar]}
      {:ok, false} -> {:ok, []}
      {:ok, nil} -> {:ok, []}
      {:ok, %Decimal{} = index} -> {:ok, scalar_index(scalar, index)}
      {:ok, _other} -> {:ok, nil}
      {:error, %Error{} = error} -> {:error, error}
    end
  end

  defp list_index(list, index) do
    with {:ok, position} <- decimal_integer(index),
         true <- position != 0 do
      if position > 0, do: Enum.at(list, position - 1), else: Enum.at(list, position)
    else
      _ -> nil
    end
  end

  defp scalar_index(scalar, index) do
    case decimal_integer(index) do
      {:ok, position} when position in [1, -1] -> scalar
      _ -> nil
    end
  end

  defp bind_item_context(context, item) do
    base = Map.put(context, "item", item)

    case item do
      map when is_map(map) and not is_struct(map) ->
        Enum.reduce(map, base, fn
          {k, v}, acc when is_binary(k) -> Map.put(acc, k, v)
          _entry, acc -> acc
        end)

      _ ->
        base
    end
  end

  defp quantify(list, kind, var, predicate, context) do
    decisive = kind == :some

    Enum.reduce_while(list, {:ok, not decisive}, fn item, {:ok, acc} ->
      case eval(predicate, Map.put(context, var, item)) do
        {:ok, ^decisive} ->
          {:halt, {:ok, decisive}}

        {:ok, value} when is_boolean(value) ->
          {:cont, {:ok, acc}}

        {:ok, nil} ->
          {:cont, {:ok, nil}}

        {:ok, _invalid} ->
          Diagnostics.report(:type_error, :quantifier)
          {:halt, {:ok, nil}}

        error ->
          {:halt, error}
      end
    end)
  end

  defp apply_function(%Function{params: params, body: body, closure: closure}, args) do
    with {:ok, args} <- order_function_args(params, args),
         true <- length(params) == length(args) do
      if Enum.zip(params, args)
         |> Enum.all?(fn {{_name, type}, value} -> parameter_type?(value, type) end) do
        call_context =
          params
          |> Enum.zip(args)
          |> Enum.reduce(closure, fn {{name, _type}, value}, acc -> Map.put(acc, name, value) end)

        eval(body, call_context)
      else
        {:error, error(:type_error, "function argument does not conform to parameter type")}
      end
    else
      _ -> {:error, error(:arity_error, "function called with invalid arguments")}
    end
  end

  defp apply_function({:builtin, "sort"}, [values, comparator]) when is_list(values) do
    sort_with_comparator(values, comparator)
  end

  defp apply_function({:builtin, "list_replace"}, [list, matcher, new_item])
       when is_list(list) and is_struct(matcher, Function) do
    Enum.reduce_while(list, {:ok, []}, fn item, {:ok, result} ->
      case apply_function(matcher, [item, new_item]) do
        {:ok, true} ->
          {:cont, {:ok, result ++ [new_item]}}

        {:ok, false} ->
          {:cont, {:ok, result ++ [item]}}

        {:ok, _value} ->
          {:halt, {:error, error(:type_error, "list replace match must return boolean")}}

        {:error, %Error{} = error} ->
          {:halt, {:error, error}}
      end
    end)
  end

  defp apply_function({:builtin, name}, args) do
    Builtins.invoke(name, args)
  end

  defp apply_function({:external_function, function}, args) when is_function(function, 1) do
    case function.(args) do
      {:ok, value} -> {:ok, value}
      {:error, %Error{} = error} -> {:error, error}
      {:error, reason} -> {:error, error(:evaluation_error, inspect(reason))}
    end
  end

  defp apply_function(fun, args) when is_function(fun, length(args)) do
    if Enum.any?(args, &match?({:named_arg, _name, _value}, &1)) do
      {:error, error(:arity_error, "a host function does not accept named arguments")}
    else
      {:ok, apply(fun, args)}
    end
  end

  defp apply_function(_callee, _args),
    do: {:error, error(:type_error, "attempted to call a non-function value")}

  defp order_function_args(params, args) do
    names = Enum.map(params, &elem(&1, 0))

    Enum.reduce_while(args, {:ok, %{}, names}, fn
      {:named_arg, name, value}, {:ok, bound, remaining} ->
        if name in remaining do
          {:cont, {:ok, Map.put(bound, name, value), List.delete(remaining, name)}}
        else
          {:halt, :error}
        end

      value, {:ok, bound, [name | remaining]} ->
        {:cont, {:ok, Map.put(bound, name, value), remaining}}

      _value, {:ok, _bound, []} ->
        {:halt, :error}
    end)
    |> case do
      {:ok, bound, []} ->
        {:ok, Enum.map(names, &Map.fetch!(bound, &1))}

      {:ok, bound, _remaining} when args != [] ->
        if Enum.all?(args, &match?({:named_arg, _, _}, &1)),
          do: {:ok, Enum.map(names, &Map.get(bound, &1))},
          else: :error

      _ ->
        :error
    end
  end

  defp apply_range_function([{:named_arg, "from", value}], context),
    do: apply_range_function([value], context)

  defp apply_range_function([source], context) when is_binary(source) do
    with {:ok, ast} <- Boxic.FEEL.parse(String.trim(source)),
         true <- valid_range_ast?(ast),
         {:ok, %Range{} = range} <- Boxic.FEEL.evaluate_ast(ast, context),
         {:ok, true} <- eval_binary(:lte, range.start, range.end) do
      {:ok, range}
    else
      _ -> {:error, error(:evaluation_error, "invalid range string")}
    end
  end

  defp apply_range_function(_args, _context),
    do: {:error, error(:type_error, "range expects one string argument")}

  defp valid_range_ast?({:range, _start_inclusive, _end_inclusive, start_ast, end_ast}),
    do: valid_range_endpoint_ast?(start_ast) and valid_range_endpoint_ast?(end_ast)

  defp valid_range_ast?(_ast), do: false

  defp valid_range_endpoint_ast?({:literal, value}), do: not is_nil(value)

  defp valid_range_endpoint_ast?({:call, {:identifier, name}, [{:literal, value}]})
       when name in ["date", "date_time", "time", "duration"],
       do: is_binary(value)

  defp valid_range_endpoint_ast?(_ast), do: false

  defp parameter_type?(_value, nil), do: true
  defp parameter_type?(%Decimal{}, "number"), do: true
  defp parameter_type?(value, "string"), do: is_binary(value)
  defp parameter_type?(value, "boolean"), do: is_boolean(value)
  defp parameter_type?(_value, _type), do: false

  defp sort_with_comparator(values, comparator) do
    values
    |> Enum.reduce_while({:ok, []}, fn value, {:ok, sorted} ->
      case insert_with_comparator(value, sorted, comparator, []) do
        {:ok, next} -> {:cont, {:ok, next}}
        {:error, %Error{} = error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp insert_with_comparator(value, [], _comparator, prefix),
    do: {:ok, Enum.reverse(prefix, [value])}

  defp insert_with_comparator(value, [head | tail] = remaining, comparator, prefix) do
    case apply_function(comparator, [value, head]) do
      {:ok, true} -> {:ok, Enum.reverse(prefix, [value | remaining])}
      {:ok, false} -> insert_with_comparator(value, tail, comparator, [head | prefix])
      {:ok, _} -> {:error, error(:type_error, "sort comparator must return a boolean")}
      {:error, %Error{} = error} -> {:error, error}
    end
  end

  defp eval_binary(:plus, left, right), do: plus(left, right)
  defp eval_binary(:minus, left, right), do: minus(left, right)

  defp eval_binary(:mul, %Duration{} = duration, %Decimal{} = factor),
    do: scale_duration(duration, factor)

  defp eval_binary(:mul, %Decimal{} = factor, %Duration{} = duration),
    do: scale_duration(duration, factor)

  defp eval_binary(:mul, left, right), do: decimal_binary(left, right, &decimal_mult/2)
  defp eval_binary(:pow, left, right), do: decimal_power(left, right)

  defp eval_binary(:div, left, right) do
    case {left, right} do
      {nil, _} ->
        {:ok, nil}

      {_, nil} ->
        {:ok, nil}

      {%Decimal{} = l, %Decimal{} = r} ->
        finite_number(fn ->
          if decimal_equal?(r, decimal_new("0")), do: nil, else: decimal_div(l, r)
        end)

      {%Duration{} = duration, %Decimal{} = divisor} ->
        with {:ok, %Decimal{} = reciprocal} <-
               finite_number(fn ->
                 if decimal_equal?(divisor, decimal_new("0")),
                   do: nil,
                   else: decimal_div(decimal_new("1"), divisor)
               end) do
          scale_duration(duration, reciprocal)
        else
          {:ok, nil} -> {:ok, nil}
        end

      {%Duration{} = left_duration, %Duration{} = right_duration} ->
        case Duration.ratio(left_duration, right_duration) do
          {:ok, ratio} -> {:ok, ratio}
          :error -> {:error, error(:type_error, "division requires compatible durations")}
        end

      _ ->
        {:error, error(:type_error, "division requires numbers")}
    end
  end

  defp eval_binary(op, nil, _right) when op in [:gt, :gte, :lt, :lte], do: {:ok, nil}
  defp eval_binary(op, _left, nil) when op in [:gt, :gte, :lt, :lte], do: {:ok, nil}

  defp eval_binary(op, left, right) when op in [:gt, :gte, :lt, :lte] do
    case Semantics.compare(left, right) do
      :not_comparable -> not_comparable(left, right)
      comparison -> {:ok, compare_from_op(op, comparison)}
    end
  end

  defp eval_binary(:eq, left, right), do: {:ok, Semantics.equal(left, right)}

  defp eval_binary(:neq, left, right) do
    case Semantics.equal(left, right) do
      nil -> {:ok, nil}
      equal? -> {:ok, not equal?}
    end
  end

  defp eval_binary(:and, left, right), do: {:ok, feel_and(left, right)}
  defp eval_binary(:or, left, right), do: {:ok, feel_or(left, right)}

  defp instance_of?(value, "Any", _context), do: not is_nil(value)
  defp instance_of?(value, "number", _context), do: match?(%Decimal{}, value)
  defp instance_of?(value, "string", _context), do: is_binary(value)
  defp instance_of?(value, "boolean", _context), do: is_boolean(value)
  defp instance_of?(value, "date", _context), do: match?(%Date{}, value)

  defp instance_of?(value, "time", _context),
    do: match?(%FeelTime{}, value) or match?(%Time{}, value)

  defp instance_of?(value, "date_time", _context),
    do:
      match?(%FeelDateTime{}, value) or match?(%DateTime{}, value) or
        match?(%NaiveDateTime{}, value)

  defp instance_of?(%Duration{kind: :year_month}, "years and months duration", _context),
    do: true

  defp instance_of?(%Duration{kind: :year_month}, "years_and_months_duration", _context),
    do: true

  defp instance_of?(%Duration{kind: :day_time}, "days and time duration", _context), do: true

  defp instance_of?(value, "context<>", _context),
    do: is_map(value) and not is_struct(value)

  defp instance_of?(value, "list<" <> rest, context) when is_list(value) do
    subtype = String.trim_trailing(rest, ">")
    Enum.all?(value, &instance_of?(&1, subtype, context))
  end

  defp instance_of?(value, "context<" <> rest, context)
       when is_map(value) and not is_struct(value) do
    rest
    |> String.trim_trailing(">")
    |> split_type_fields()
    |> Enum.all?(fn {key, subtype} ->
      Map.has_key?(value, key) and
        (is_nil(Map.get(value, key)) or instance_of?(Map.get(value, key), subtype, context))
    end)
  end

  defp instance_of?(%Range{} = range, "range<" <> rest, context) do
    subtype = String.trim_trailing(rest, ">")
    instance_of?(range.start, subtype, context) and instance_of?(range.end, subtype, context)
  end

  defp instance_of?(value, "function<" <> _signature, _context),
    do: match?(%Function{}, value) or match?({:external_function, _}, value)

  defp instance_of?(value, type, context) do
    types = Map.get(context, "__feel_types__", %{})

    case Enum.find_value(types, fn {_id, definition} ->
           Map.get(definition, :name) == type && definition
         end) do
      nil -> false
      definition -> instance_of_definition?(value, definition, context)
    end
  end

  defp instance_of_definition?(value, definition, context) do
    collection? = Map.get(definition, :is_collection) in [true, "true"]

    cond do
      collection? and is_list(value) ->
        Enum.all?(value, &instance_of?(&1, Map.get(definition, :type_ref) || "Any", context))

      collection? ->
        false

      Map.get(definition, :components, []) != [] and is_map(value) and not is_struct(value) ->
        Enum.all?(Map.get(definition, :components), fn component ->
          key = Map.get(component, :name)

          Map.has_key?(value, key) and
            (is_nil(Map.get(value, key)) or
               instance_of?(Map.get(value, key), Map.get(component, :type_ref), context))
        end)

      String.contains?(Map.get(definition, :name, ""), "Function") ->
        match?(%Function{}, value) or match?({:external_function, _}, value)

      is_binary(Map.get(definition, :type_ref)) ->
        instance_of?(value, Map.get(definition, :type_ref), context)

      true ->
        false
    end
  end

  defp split_type_fields(value) do
    value
    |> String.split(~r/,(?![^<]*>)/, trim: true)
    |> Enum.map(fn field ->
      case String.split(field, ":", parts: 2) do
        [key, type] -> {String.trim(key), String.trim(type)}
        _ -> {"", "Any"}
      end
    end)
  end

  defp plus(left, right) do
    case {left, right} do
      {nil, _} ->
        {:ok, nil}

      {_, nil} ->
        {:ok, nil}

      {%Decimal{} = l, %Decimal{} = r} ->
        finite_number(fn -> decimal_add(l, r) end)

      {left, right} when is_binary(left) and is_binary(right) ->
        {:ok, left <> right}

      {%Date{} = date, %Duration{} = duration} ->
        {:ok, Duration.add_to_date(date, duration)}

      {%Duration{} = duration, %Date{} = date} ->
        {:ok, Duration.add_to_date(date, duration)}

      {%DateTime{} = datetime, %Duration{} = duration} ->
        shift_datetime(datetime, duration)

      {%Duration{} = duration, %DateTime{} = datetime} ->
        shift_datetime(datetime, duration)

      {%FeelDateTime{} = datetime, %Duration{} = duration} ->
        temporal_arithmetic(FeelDateTime.add_duration(datetime, duration))

      {%Duration{} = duration, %FeelDateTime{} = datetime} ->
        temporal_arithmetic(FeelDateTime.add_duration(datetime, duration))

      {%Time{} = time, %Duration{} = duration} ->
        {:ok, Duration.add_to_time(time, duration)}

      {%Duration{} = duration, %Time{} = time} ->
        {:ok, Duration.add_to_time(time, duration)}

      {%FeelTime{} = time, %Duration{months: 0} = duration} ->
        {:ok, FeelTime.add_seconds(time, duration.seconds)}

      {%Duration{months: 0} = duration, %FeelTime{} = time} ->
        {:ok, FeelTime.add_seconds(time, duration.seconds)}

      {%Duration{kind: kind} = l, %Duration{kind: kind} = r} ->
        {:ok, Duration.add(l, r)}

      {%Duration{}, %Duration{}} ->
        {:error, error(:type_error, "duration kinds must match")}

      _ ->
        {:error, error(:type_error, "addition requires compatible values")}
    end
  end

  defp minus(left, right) do
    case {left, right} do
      {nil, _} ->
        {:ok, nil}

      {_, nil} ->
        {:ok, nil}

      {%Decimal{} = l, %Decimal{} = r} ->
        finite_number(fn -> decimal_sub(l, r) end)

      {%Date{} = left_date, %Date{} = right_date} ->
        {:ok, Duration.from_days(Date.diff(left_date, right_date))}

      {%DateTime{} = left_datetime, %DateTime{} = right_datetime} ->
        {:ok, Duration.from_seconds(DateTime.diff(left_datetime, right_datetime, :second))}

      {%FeelDateTime{} = left_datetime, %FeelDateTime{} = right_datetime} ->
        temporal_arithmetic(FeelDateTime.difference(left_datetime, right_datetime))

      {%FeelDateTime{} = left_datetime, %Date{} = right_date} ->
        temporal_arithmetic(
          FeelDateTime.difference(
            left_datetime,
            date_at_midnight(right_date, left_datetime.time.zone)
          )
        )

      {%Date{} = left_date, %FeelDateTime{} = right_datetime} ->
        temporal_arithmetic(
          FeelDateTime.difference(
            date_at_midnight(left_date, right_datetime.time.zone),
            right_datetime
          )
        )

      {%FeelTime{} = left_time, %FeelTime{} = right_time} ->
        temporal_arithmetic(FeelTime.difference(left_time, right_time))

      {%Date{} = date, %Duration{} = duration} ->
        {:ok, Duration.add_to_date(date, Duration.negate(duration))}

      {%DateTime{} = datetime, %Duration{} = duration} ->
        shift_datetime(datetime, Duration.negate(duration))

      {%FeelDateTime{} = datetime, %Duration{} = duration} ->
        temporal_arithmetic(FeelDateTime.add_duration(datetime, Duration.negate(duration)))

      {%Time{} = time, %Duration{} = duration} ->
        {:ok, Duration.add_to_time(time, Duration.negate(duration))}

      {%FeelTime{} = time, %Duration{months: 0} = duration} ->
        {:ok, FeelTime.add_seconds(time, Duration.negate(duration).seconds)}

      {%Duration{kind: kind} = l, %Duration{kind: kind} = r} ->
        {:ok, Duration.subtract(l, r)}

      {%Duration{}, %Duration{}} ->
        {:error, error(:type_error, "duration kinds must match")}

      _ ->
        {:error, error(:type_error, "subtraction requires compatible values")}
    end
  end

  # A wall-clock time that does not exist in the zone, or a zone that is not known, has no
  # shifted value.
  defp shift_datetime(datetime, duration) do
    case Duration.add_to_datetime(datetime, duration) do
      {:ok, shifted} -> {:ok, shifted}
      :error -> {:ok, nil}
    end
  end

  defp scale_duration(duration, factor) do
    case Duration.scale(duration, factor) do
      {:ok, scaled} -> {:ok, scaled}
      :error -> {:ok, nil}
    end
  end

  defp temporal_arithmetic({:ok, value}), do: {:ok, value}

  defp temporal_arithmetic(:error),
    do: {:error, error(:evaluation_error, "temporal operation failed")}

  defp date_at_midnight(date, _zone) do
    {:ok, time} = FeelTime.new(0, 0, 0, {:offset, 0})
    FeelDateTime.new(date, time)
  end

  defp compare_from_op(op, cmp) do
    case op do
      :gt -> cmp == :gt
      :gte -> cmp in [:gt, :eq]
      :lt -> cmp == :lt
      :lte -> cmp in [:lt, :eq]
    end
  end

  # Two values of one kind that have no order, such as durations of different kinds, compare as
  # null. Values of different kinds do not compare at all.
  defp not_comparable(left, right) do
    if Semantics.kind(left) != nil and Semantics.kind(left) == Semantics.kind(right),
      do: {:ok, nil},
      else: {:error, error(:type_error, "comparison requires compatible values")}
  end

  defp decimal_binary(left, right, operation) do
    case {left, right} do
      {nil, _} -> {:ok, nil}
      {_, nil} -> {:ok, nil}
      {%Decimal{} = l, %Decimal{} = r} -> finite_number(fn -> operation.(l, r) end)
      _ -> {:error, error(:type_error, "arithmetic requires numbers")}
    end
  end

  defp decimal_power(nil, _right), do: {:ok, nil}
  defp decimal_power(_left, nil), do: {:ok, nil}

  defp decimal_power(%Decimal{} = base, %Decimal{} = exponent) do
    finite_number(fn ->
      case decimal_integer(exponent) do
        {:ok, integer} when integer < 0 ->
          reciprocal_power(base, -integer)

        {:ok, integer} ->
          decimal_integer_power(base, integer)

        :error ->
          if Decimal.equal?(exponent, Decimal.new("0.5")),
            do: Decimal.sqrt(base),
            else: decimal_float_power(base, exponent)
      end
    end)
  end

  defp decimal_power(_left, _right),
    do: {:error, error(:type_error, "exponentiation requires numbers")}

  defp reciprocal_power(base, exponent) do
    powered = decimal_integer_power(base, exponent)

    if is_nil(powered) or decimal_equal?(powered, decimal_new("0")),
      do: nil,
      else: decimal_div(decimal_new("1"), powered)
  end

  # Repeated squaring. Returns nil as soon as the result overflows, instead of an infinity.
  defp decimal_integer_power(base, exponent) do
    decimal_integer_power(base, exponent, decimal_new("1"))
  end

  defp decimal_integer_power(_base, 0, acc), do: acc

  defp decimal_integer_power(base, exponent, acc) do
    acc = if rem(exponent, 2) == 1, do: decimal_mult(acc, base), else: acc
    remaining = div(exponent, 2)

    cond do
      not finite?(acc) ->
        nil

      remaining == 0 ->
        acc

      true ->
        squared = decimal_mult(base, base)
        if finite?(squared), do: decimal_integer_power(squared, remaining, acc)
    end
  end

  # A power with a fractional exponent is computed with floating-point numbers, so it is
  # null where they cannot represent the base, the exponent, or the result, and where the
  # result is not a real number: a negative base, or zero to a negative power.
  defp decimal_float_power(base, exponent) do
    with {:ok, float_base} <- decimal_to_float(base),
         {:ok, float_exponent} <- decimal_to_float(exponent),
         {:ok, result} <- float_pow(float_base, float_exponent) do
      Decimal.from_float(result)
    else
      :error -> nil
    end
  end

  defp decimal_to_float(value) do
    {:ok, Decimal.to_float(value)}
  rescue
    _ in [Decimal.Error, ArgumentError] -> :error
  end

  defp float_pow(base, exponent) do
    {:ok, :math.pow(base, exponent)}
  rescue
    ArithmeticError -> :error
  end

  defp decimal_integer(value) do
    integer = Decimal.to_integer(value)
    if decimal_equal?(value, decimal_new(integer)), do: {:ok, integer}, else: :error
  rescue
    _ -> :error
  end

  # A unary test `op x` on an input `v` means `v op x` (Table 55), so it has the result of the
  # operator: `=` and `!=` are the equality of FEEL, where null is equal to null only
  # (Table 49, clause 49.a). An order involving a null is null, and so is the order of values
  # that have none, such as a number and a string.
  defp compare_for_unary_test(op, lhs, rhs) when op in ["=", "!="] do
    case Semantics.equal(lhs, rhs) do
      nil -> {:ok, nil}
      equal? -> {:ok, if(op == "=", do: equal?, else: not equal?)}
    end
  end

  defp compare_for_unary_test(_op, nil, _rhs), do: {:ok, nil}
  defp compare_for_unary_test(_op, _lhs, nil), do: {:ok, nil}

  defp compare_for_unary_test(op, lhs, rhs) do
    case Semantics.compare(lhs, rhs) do
      :not_comparable -> {:ok, nil}
      comparison -> unary_compare_result(op, comparison)
    end
  end

  defp unary_compare_result(op, cmp) do
    result =
      case op do
        ">" -> cmp == :gt
        ">=" -> cmp in [:gt, :eq]
        "<" -> cmp == :lt
        "<=" -> cmp in [:lt, :eq]
      end

    {:ok, result}
  end

  defp range_contains?(%Range{}, nil), do: nil
  defp range_contains?(%Range{start: nil}, _value), do: nil
  defp range_contains?(%Range{end: nil}, _value), do: nil

  # A value that cannot be compared with the bounds is neither in the range nor out of it,
  # so the two bound tests combine with FEEL's three-valued `and`.
  defp range_contains?(%Range{} = range, value) do
    feel_and(range_lower_ok?(range, value), range_upper_ok?(range, value))
  end

  defp evaluate_in(value, {:unary_test, operator, operand_ast}, context) do
    with {:ok, operand} <- eval(operand_ast, context) do
      compare_for_unary_test(unary_operator(operator), value, operand)
    end
  end

  defp evaluate_in(value, {:unary_tests, tests}, context) do
    tests
    |> Enum.reduce_while({:ok, []}, fn test, {:ok, results} ->
      case evaluate_in(value, test, context) do
        {:ok, true} -> {:halt, {:ok, true}}
        {:ok, result} -> {:cont, {:ok, [result | results]}}
        {:error, %Error{} = error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, true} -> {:ok, true}
      {:ok, results} -> {:ok, equality_any(results)}
      {:error, %Error{} = error} -> {:error, error}
    end
  end

  defp evaluate_in(value, tests_ast, context) do
    with {:ok, tests} <- eval(tests_ast, context) do
      {:ok, membership_result(value, tests)}
    end
  end

  defp membership_result(value, tests) when is_list(tests) do
    tests
    |> Enum.map(&membership_candidate(value, &1))
    |> equality_any()
  end

  defp membership_result(value, test), do: membership_candidate(value, test)

  defp membership_candidate(value, %Range{} = range), do: range_contains?(range, value)
  defp membership_candidate(value, test), do: Semantics.equal(value, test)

  # A value is in no test of an empty list of tests (Table 49: an empty `or` is false).
  defp equality_any([]), do: false

  defp equality_any(results) do
    cond do
      Enum.any?(results, &(&1 == true)) -> true
      Enum.any?(results, &(&1 == false)) -> false
      true -> nil
    end
  end

  defp unary_operator(:eq), do: "="
  defp unary_operator(:neq), do: "!="
  defp unary_operator(:lt), do: "<"
  defp unary_operator(:lte), do: "<="
  defp unary_operator(:gt), do: ">"
  defp unary_operator(:gte), do: ">="

  defp range_lower_ok?(%Range{start: start, start_inclusive: inclusive}, value) do
    case Semantics.compare(value, start) do
      :gt -> true
      :eq -> inclusive
      :not_comparable -> nil
      _ -> false
    end
  end

  defp range_upper_ok?(%Range{end: finish, end_inclusive: inclusive}, value) do
    case Semantics.compare(value, finish) do
      :lt -> true
      :eq -> inclusive
      :not_comparable -> nil
      _ -> false
    end
  end

  defp feel_not(nil), do: nil
  defp feel_not(true), do: false
  defp feel_not(false), do: true
  defp feel_not(_), do: nil

  defp feel_and(false, _), do: false
  defp feel_and(_, false), do: false
  defp feel_and(nil, _), do: nil
  defp feel_and(_, nil), do: nil
  defp feel_and(true, true), do: true
  defp feel_and(_, _), do: nil

  defp feel_or(true, _), do: true
  defp feel_or(_, true), do: true
  defp feel_or(nil, _), do: nil
  defp feel_or(_, nil), do: nil
  defp feel_or(false, false), do: false
  defp feel_or(_, _), do: nil

  defp error(code, message), do: %Error{code: code, message: message}

  # FEEL numbers are finite. Decimal reports an overflow as an infinity, and an operation on
  # one as an exception, so a result that is not a finite number is null.
  defp finite_number(operation) do
    case operation.() do
      %Decimal{} = number -> if finite?(number), do: {:ok, number}, else: {:ok, nil}
      _no_number -> {:ok, nil}
    end
  rescue
    Decimal.Error -> {:ok, nil}
  end

  defp finite?(%Decimal{coef: coef}), do: is_integer(coef)

  defp decimal_new(value), do: apply(Decimal, :new, [value])
  defp decimal_add(left, right), do: apply(Decimal, :add, [left, right])
  defp decimal_sub(left, right), do: apply(Decimal, :sub, [left, right])
  defp decimal_mult(left, right), do: apply(Decimal, :mult, [left, right])
  defp decimal_div(left, right), do: apply(Decimal, :div, [left, right])
  defp decimal_negate(value), do: apply(Decimal, :negate, [value])
  defp decimal_equal?(left, right), do: apply(Decimal, :equal?, [left, right])
end
