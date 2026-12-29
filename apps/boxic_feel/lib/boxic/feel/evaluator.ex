defmodule Boxic.FEEL.Evaluator do
  @moduledoc false
  alias Boxic.FEEL.{
    BFEEL,
    Builtins,
    Diagnostics,
    Duration,
    Error,
    Extension,
    ExternalFunctions,
    Function,
    Names,
    OrderedContext,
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
    with {:ok, entry} <- Boxic.FEEL.parse_unary_tests(expression, context) do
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
        result = Builtins.resolve(name)
        if result == {:ok, nil}, do: Diagnostics.missing_input()
        result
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
          with {:ok, result} <- eval_context_entries(ordered, context, %{}),
               do: {:ok, OrderedContext.ordered(result, names)}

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
          {:ok,
           Enum.map(list, fn item -> if is_map(item), do: property_value(item, key), else: nil end)}

        map when is_map(map) ->
          result = property_value(map, key)

          if is_nil(result) and
               ((not is_struct(map) and not Map.has_key?(map, key)) or
                  (is_struct(map, Duration) and
                     (Semantics.legacy_profile?() or
                        key not in ~w(years months days hours minutes seconds)))) do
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

        nil ->
          if Semantics.legacy_profile?() or BFEEL.enabled?(context),
            do: eval_scalar_filter(nil, predicate, context),
            else: {:ok, nil}

        scalar ->
          eval_scalar_filter(scalar, predicate, context)
      end
    end
  end

  def eval({:range, start_inclusive, end_inclusive, start_ast, end_ast}, context) do
    with {:ok, start_value} <- eval(start_ast, context),
         {:ok, end_value} <- eval(end_ast, context) do
      if (Semantics.kind(start_value) in [:number, :string, :date, :time, :date_time, :duration] or
            not is_nil(Extension.owner(start_value))) and
           Semantics.order_test(:lte, start_value, end_value) do
        {:ok,
         %Range{
           start: start_value,
           end: end_value,
           start_inclusive: start_inclusive,
           end_inclusive: end_inclusive
         }}
      else
        if BFEEL.enabled?(context) do
          Diagnostics.report(:type_error, :range, :warning)
          {:ok, BFEEL.default(:range)}
        else
          Diagnostics.report(:type_error, :range)
          {:ok, nil}
        end
      end
    end
  end

  def eval({:if, condition_ast, then_ast, else_ast}, context) do
    with {:ok, condition} <- eval(condition_ast, context) do
      # Table 50 defines textual if for every condition. The Boolean-only
      # rule in §10.2.1.8 applies to a boxed conditional.
      cond do
        condition == true ->
          eval(then_ast, context)

        condition in [false, nil] or
            not (Semantics.legacy_profile?() or BFEEL.enabled?(context)) ->
          eval(else_ast, context)

        true ->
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
      {:ok, Boxic.FEEL.Types.instance?(value, type, context)}
    end
  end

  # Rule 7a is also a textual expression (2h). When stored as a value,
  # an ordered comparison denotes the same range as a one-sided range string.
  def eval({:unary_test, op, ast}, context) when op in [:lt, :lte, :gt, :gte] do
    with {:ok, bound} <- eval(ast, context) do
      if Semantics.kind(bound) in [:number, :string, :date, :time, :date_time, :duration] do
        lower = op in [:gt, :gte]

        {:ok,
         %Range{
           start: if(lower, do: bound, else: :unbounded),
           end: if(lower, do: :unbounded, else: bound),
           start_inclusive: op == :gte,
           end_inclusive: op == :lte
         }}
      else
        Diagnostics.report(:type_error, :range)
        {:ok, nil}
      end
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
      value =
        case value do
          [single] -> single
          other -> other
        end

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
        nil ->
          {:ok, nil}

        %Decimal{} = decimal ->
          finite_number(fn -> decimal_negate(decimal) end)

        %Duration{} = duration ->
          {:ok, Duration.negate(duration)}

        _ ->
          case Extension.owner(value) do
            {module, _} -> Extension.result(module.arithmetic(:negate, value, nil), :negate)
            nil -> {:error, error(:type_error, "negation requires a number")}
          end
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
    owner =
      if op in [:plus, :minus, :mul, :div, :pow],
        do: Extension.owner(left) || Extension.owner(right)

    case owner do
      {module, _} -> Extension.result(module.arithmetic(op, left, right), op)
      nil -> standard_binary(context, op, left, right)
    end
  end

  defp standard_binary(context, op, left, right) do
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
    do: decimal_new(component_quotient(months, 12))

  defp property_value(%Duration{kind: :year_month, months: months}, "months"),
    do: decimal_new(component_remainder(months, 12))

  defp property_value(%Duration{}, key) when key in ~w(years months), do: nil

  defp property_value(%Duration{kind: :day_time, seconds: seconds}, "days"),
    do: seconds_component(seconds, 86_400, :quotient)

  defp property_value(%Duration{kind: :day_time, seconds: seconds}, "hours"),
    do: seconds_component(seconds, 3_600, :remainder)

  defp property_value(%Duration{kind: :day_time, seconds: seconds}, "minutes"),
    do: seconds_component(seconds, 60, :remainder)

  defp property_value(%Duration{kind: :day_time, seconds: seconds}, "seconds") do
    {whole, fraction} = normalized_seconds(seconds)
    decimal_add(decimal_new(component_remainder(whole, 60)), fraction)
  end

  defp property_value(%Duration{}, key) when key in ~w(days hours minutes seconds), do: nil

  defp property_value(%Range{start: :unbounded}, "start"), do: nil
  defp property_value(%Range{end: :unbounded}, "end"), do: nil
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

  defp property_value(map, key) do
    case Extension.owner(map) do
      {module, _} -> module.property(map, key)
      nil -> Map.get(map, key)
    end
  end

  defp descendant_values(context, key) do
    Enum.flat_map(OrderedContext.entries(context), fn {entry_key, entry_value} ->
      matches = if entry_key == key, do: [entry_value], else: []
      matches ++ nested_descendant_values(entry_value, key)
    end)
  end

  defp nested_descendant_values(value, key) when is_map(value) and not is_struct(value),
    do: descendant_values(value, key)

  defp nested_descendant_values(values, key) when is_list(values),
    do: Enum.flat_map(values, &nested_descendant_values(&1, key))

  defp nested_descendant_values(_value, _key), do: []

  # Table 67 bounds each subordinate component even for negative values.
  # Borrow from the next higher unit, so recomposition preserves the value.
  defp normalized_seconds(seconds) do
    {whole, fraction} = Duration.split_seconds(seconds)

    if not Semantics.legacy_profile?() and Decimal.negative?(fraction),
      do: {whole - 1, Decimal.add(fraction, 1)},
      else: {whole, fraction}
  end

  defp component_quotient(n, d),
    do: if(Semantics.legacy_profile?(), do: div(n, d), else: Integer.floor_div(n, d))

  defp component_remainder(n, d),
    do: if(Semantics.legacy_profile?(), do: rem(n, d), else: Integer.mod(n, d))

  defp seconds_component(seconds, divisor, kind) do
    {whole, _fraction} = normalized_seconds(seconds)
    units = component_quotient(whole, divisor)

    case kind do
      :quotient ->
        decimal_new(units)

      :remainder ->
        decimal_new(component_remainder(units, if(divisor == 3_600, do: 24, else: 60)))
    end
  end

  defp resolve_callable({:identifier, name}, context) do
    case ExternalFunctions.resolve(context, name) do
      {:ok, callable} ->
        {:ok, callable}

      :error ->
        case Map.fetch(context, name) do
          {:ok, callable} -> {:ok, callable}
          :error -> resolve_constructor(name)
        end
    end
  end

  defp resolve_callable(ast, context), do: eval(ast, context)

  defp resolve_constructor(name) do
    case Extension.lookup(name) do
      {module, _} ->
        {:ok,
         {:external_function,
          fn args ->
            Extension.result(module.construct(OrderedContext.public(args)), :constructor)
          end}}

      nil ->
        {:error, error(:unknown_identifier, "unknown identifier #{inspect(name)}")}
    end
  end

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

  defp iteration_values(%Range{start: %Decimal{} = first, end: %Decimal{} = last} = range) do
    with {:ok, values} <- numeric_sequence(first, last, false),
         do: {:ok, endpoints(values, range)}
  end

  defp iteration_values(%Range{start: %Date{} = first, end: %Date{} = last} = range) do
    with {:ok, values} <- iteration_values({:sequence, first, last}),
         do: {:ok, endpoints(values, range)}
  end

  defp iteration_values(_source),
    do:
      {:error,
       error(:type_error, "for-expression source must be a list or numeric or date range")}

  defp endpoints(values, range) do
    values = if range.start_inclusive, do: values, else: Enum.drop(values, 1)
    if range.end_inclusive, do: values, else: Enum.drop(values, -1)
  end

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

  # An index and a predicate share syntax. Never probe a predicate in the
  # outer scope first: doing so can call a function twice or abort strict mode.
  defp eval_list_filter([], predicate, context) do
    refs = Boxic.FEEL.ContextOrder.references(predicate)

    if Enum.any?(
         refs,
         &(&1 == "item" or match?({:error, _}, resolve_callable({:identifier, &1}, context)))
       ) do
      {:ok, []}
    else
      case eval(predicate, context) do
        {:ok, %Decimal{}} -> {:ok, nil}
        _ -> {:ok, []}
      end
    end
  end

  defp eval_list_filter([first | rest] = list, predicate, context) do
    test = fn item -> eval(predicate, bind_item_context(context, item)) end

    case test.(first) do
      {:ok, %Decimal{} = index} ->
        {:ok, list_index(list, index)}

      result ->
        tail = Enum.filter(rest, &(test.(&1) == {:ok, true}))
        {:ok, if(result == {:ok, true}, do: [first | tail], else: tail)}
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

  @doc false
  def bind_item_context(context, item) do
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

  defp apply_function(%Function{implementation: implementation}, args)
       when is_function(implementation, 1),
       do: invoke_callback(implementation, args)

  defp apply_function(%Function{params: params, body: body, closure: closure}, args) do
    with {:ok, args} <- order_function_args(params, args),
         true <- length(params) == length(args) do
      Enum.zip(params, args)
      |> Enum.reduce_while({:ok, closure}, fn {{name, type}, value}, {:ok, scope} ->
        case Boxic.FEEL.Types.convert(value, type, closure) do
          {:ok, converted} ->
            {:cont, {:ok, Map.put(scope, name, converted)}}

          :error ->
            {:halt,
             {:error, error(:type_error, "function argument does not conform to parameter type")}}
        end
      end)
      |> case do
        {:ok, scope} -> eval(body, scope)
        error -> error
      end
    else
      _ -> {:error, error(:arity_error, "function called with invalid arguments")}
    end
  end

  defp apply_function({:builtin, "sort"}, [values, comparator]) when not is_nil(values) do
    with {:ok, comparator} <- binary_callable(comparator),
         do: sort_with_comparator(List.wrap(values), comparator)
  end

  defp apply_function({:builtin, "list_replace"}, [values, argument, new_item] = args)
       when not is_nil(values) do
    case binary_callable(argument) do
      {:ok, matcher} -> replace_matching(List.wrap(values), matcher, new_item)
      {:error, _} -> Builtins.invoke("list_replace", args)
    end
  end

  defp apply_function({:builtin, name}, args) do
    Builtins.invoke(name, args)
  end

  defp apply_function({:external_function, function}, args) when is_function(function, 1),
    do: invoke_callback(function, args)

  defp apply_function(fun, args) when is_function(fun, length(args)) do
    if Enum.any?(args, &match?({:named_arg, _name, _value}, &1)) do
      {:error, error(:arity_error, "a host function does not accept named arguments")}
    else
      {:ok, apply(fun, OrderedContext.public(args))}
    end
  end

  defp apply_function(_callee, _args),
    do: {:error, error(:type_error, "attempted to call a non-function value")}

  defp invoke_callback(function, args) do
    case function.(args) do
      {:ok, value} -> {:ok, value}
      {:error, %Error{} = error} -> {:error, error}
      {:error, reason} -> {:error, error(:evaluation_error, inspect(reason))}
    end
  end

  # Table 64 permits conversion from a singleton list to the expected
  # function parameter. Only unwrap once, as for other built-in arguments.
  defp binary_callable([value]), do: binary_function(value)
  defp binary_callable(value), do: binary_function(value)

  defp binary_function(%Function{params: [_, _]} = fun), do: {:ok, fun}
  defp binary_function({:builtin, _} = fun), do: {:ok, fun}
  defp binary_function({:external_function, _} = fun), do: {:ok, fun}
  defp binary_function(_), do: {:error, error(:type_error, "expected a binary function")}

  defp replace_matching(list, matcher, new_item) do
    Enum.reduce_while(list, {:ok, []}, fn item, {:ok, result} ->
      case apply_function(matcher, [item, new_item]) do
        {:ok, true} ->
          {:cont, {:ok, [new_item | result]}}

        {:ok, false} ->
          {:cont, {:ok, [item | result]}}

        {:ok, _} ->
          {:halt, {:error, error(:type_error, "list replace match must return boolean")}}

        {:error, %Error{} = error} ->
          {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, reversed} -> {:ok, Enum.reverse(reversed)}
      error -> error
    end
  end

  defp order_function_args(params, args) do
    names = Enum.map(params, &elem(&1, 0))

    Enum.reduce_while(args, {:ok, %{}, names}, fn
      {:named_arg, name, value}, {:ok, bound, remaining} ->
        case Enum.find(remaining, &Names.equal?(&1, name)) do
          nil -> {:halt, :error}
          key -> {:cont, {:ok, Map.put(bound, key, value), List.delete(remaining, key)}}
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

  defp apply_range_function([[source]], context) when is_binary(source),
    do: apply_range_function([source], context)

  defp apply_range_function([source], _context) when is_binary(source) do
    case Range.parse_literal(source) do
      {:ok, range} -> {:ok, range}
      :error -> {:error, error(:evaluation_error, "invalid range string")}
    end
  end

  defp apply_range_function(_args, _context),
    do: {:error, error(:type_error, "range expects one string argument")}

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

  defp eval_binary(:mul, left, right), do: scaled_number(left, right, &decimal_mult/2)
  defp eval_binary(:pow, left, right), do: decimal_power(left, right)

  defp eval_binary(:div, left, right) do
    case {left, right} do
      {nil, _} ->
        {:ok, nil}

      {_, nil} ->
        {:ok, nil}

      {%Decimal{} = l, %Decimal{} = r} ->
        if r.coef == 0, do: {:ok, nil}, else: scaled_number(l, r, &decimal_div/2)

      {%Duration{} = duration, %Decimal{} = divisor} ->
        case Duration.divide(duration, divisor) do
          {:ok, result} -> {:ok, result}
          :error -> {:ok, nil}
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
    case Semantics.order_test(op, left, right) do
      nil -> not_comparable(left, right)
      result -> {:ok, result}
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
        temporal_arithmetic(Duration.shift_date(date, duration))

      {%Duration{} = duration, %Date{} = date} ->
        temporal_arithmetic(Duration.shift_date(date, duration))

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
        temporal_arithmetic(Duration.shift_date(date, Duration.negate(duration)))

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

  # Two values of one kind that have no order, such as durations of different kinds, compare as
  # null. Values of different kinds do not compare at all.
  defp not_comparable(left, right) do
    if Semantics.kind(left) != nil and Semantics.kind(left) == Semantics.kind(right),
      do: {:ok, nil},
      else: {:error, error(:type_error, "comparison requires compatible values")}
  end

  # Table 60 forbids a nonzero product or quotient vanishing below the
  # decimal128 scale limit. A true zero is still a valid result.
  defp scaled_number(left, right, operation) do
    case decimal_binary(left, right, operation) do
      {:ok, %Decimal{coef: 0}} when left.coef != 0 and right.coef != 0 -> {:ok, nil}
      result -> result
    end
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
      if Decimal.compare(Decimal.abs(exponent), 999_999_999) != :gt do
        bounded_power(base, exponent)
      end
    end)
  end

  defp decimal_power(_left, _right),
    do: {:error, error(:type_error, "exponentiation requires numbers")}

  defp bounded_power(base, exponent) do
    case decimal_integer(exponent) do
      {:ok, integer} when integer < 0 ->
        Boxic.FEEL.Numeric.rounded(fn -> reciprocal_power(base, -integer) end)

      {:ok, integer} ->
        Boxic.FEEL.Numeric.rounded(fn ->
          case decimal_integer_power(base, integer) do
            %Decimal{coef: 0} when base.coef != 0 -> nil
            value -> value
          end
        end)

      :error ->
        if Decimal.equal?(exponent, Decimal.new("0.5")),
          do: Decimal.sqrt(base),
          else: Boxic.FEEL.Numeric.fractional_power(base, exponent)
    end
  end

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

  defp decimal_integer(value) do
    integer = Decimal.to_integer(value)
    if decimal_equal?(value, decimal_new(integer)), do: {:ok, integer}, else: :error
  rescue
    _ -> :error
  end

  defp compare_for_unary_test(op, lhs, rhs) when op in [:eq, :neq], do: eval_binary(op, lhs, rhs)

  defp compare_for_unary_test(op, lhs, rhs), do: {:ok, Semantics.order_test(op, lhs, rhs)}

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
      compare_for_unary_test(operator, value, operand)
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

  defp evaluate_in(value, {:range, _, _, _, _} = ast, context) do
    case eval(ast, context) do
      {:ok, nil} -> {:ok, nil}
      {:ok, range} -> {:ok, range_contains?(range, value)}
      error -> error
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

  defp membership_candidate(value, {:unary_test_value, :eq, bound}),
    do: Semantics.equal(value, bound)

  defp membership_candidate(value, {:unary_test_value, :neq, bound}),
    do: feel_not(Semantics.equal(value, bound))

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

  defp range_lower_ok?(%Range{start: :unbounded}, _), do: true

  defp range_lower_ok?(%Range{start: start, start_inclusive: inclusive}, value),
    do: Semantics.order_test(if(inclusive, do: :gte, else: :gt), value, start)

  defp range_upper_ok?(%Range{end: :unbounded}, _), do: true

  defp range_upper_ok?(%Range{end: finish, end_inclusive: inclusive}, value),
    do: Semantics.order_test(if(inclusive, do: :lte, else: :lt), value, finish)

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
