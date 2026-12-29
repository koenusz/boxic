defmodule Boxic.FEEL.Types do
  @moduledoc false
  alias Boxic.FEEL.{Diagnostics, Duration, Function, Range}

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
    name = Map.get(@aliases, name, name)

    cond do
      name in @primitives -> {name, rest}
      item = find_type(context, name) -> {{:named, item}, rest}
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
    do: accepts?(r.start, type, context) and accepts?(r.end, type, context)

  defp accepts?(value, {:context, fields}, context) when is_non_struct_map(value),
    do:
      Enum.all?(fields, fn {k, t} -> Map.has_key?(value, k) and accepts?(value[k], t, context) end)

  defp accepts?(%Function{} = fun, {:function, args, output}, context) do
    params = Enum.map(fun.params, fn {_, type} -> resolve(type || "Any", context) end)
    bindings = Map.new(Enum.zip(fun.params, args), fn {{key, _}, type} -> {key, type} end)
    bindings = Map.put(bindings, :closure, fun.closure)
    arguments?(args, params, context) and conforms?(infer(fun.body, bindings), output, context)
  end

  defp accepts?({:external_function, _}, {:function, _, _}, _), do: true

  defp accepts?({:builtin, name}, {:function, _, _} = target, context) do
    case builtin_type(name) do
      :unknown -> false
      {:overloads, signatures} -> Enum.any?(signatures, &conforms?(&1, target, context))
      signature -> conforms?(signature, target, context)
    end
  end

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
      nil -> :unknown
      kind -> Atom.to_string(kind)
    end
  end

  # Inspect the body without invoking it. In particular, type tests must never
  # execute registered host functions or evaluate an unselected branch.
  defp builtin_type("string_length"), do: {:function, ["string"], "number"}

  defp builtin_type(name) when name in ~w(upper_case lower_case),
    do: {:function, ["string"], "string"}

  defp builtin_type(name) when name in ~w(contains starts_with ends_with),
    do: {:function, ["string", "string"], "boolean"}

  defp builtin_type(name) when name in ~w(substring_before substring_after),
    do: {:function, ["string", "string"], "string"}

  defp builtin_type(name) when name in ~w(sqrt exp log), do: {:function, ["number"], "number"}
  defp builtin_type(name) when name in ~w(odd even), do: {:function, ["number"], "boolean"}
  defp builtin_type("modulo"), do: {:function, ["number", "number"], "number"}
  defp builtin_type("count"), do: {:function, [{:list, "Any"}], "number"}

  defp builtin_type(name) when name in ~w(sum product mean median stddev),
    do: {:function, [{:list, "number"}], "number"}

  defp builtin_type("abs"),
    do: {:overloads, for(t <- ~w(number day_time year_month), do: {:function, [t], t})}

  defp builtin_type("today"), do: {:function, [], "date"}
  defp builtin_type("now"), do: {:function, [], "date_time"}
  defp builtin_type("string"), do: {:function, ["Any"], "string"}
  defp builtin_type("is"), do: {:function, ["Any", "Any"], "boolean"}
  defp builtin_type("split"), do: {:function, ["string", "string"], {:list, "string"}}
  defp builtin_type("list_contains"), do: {:function, [{:list, "Any"}, "Any"], "boolean"}
  defp builtin_type("index_of"), do: {:function, [{:list, "Any"}, "Any"], {:list, "number"}}

  defp builtin_type(name) when name in ~w(all any),
    do: {:function, [{:list, "boolean"}], "boolean"}

  defp builtin_type(name)
       when name in ~w(decimal round_up round_down round_half_up round_half_down),
       do: {:function, ["number", "number"], "number"}

  defp builtin_type(name) when name in ~w(floor ceiling),
    do:
      {:overloads,
       [{:function, ["number"], "number"}, {:function, ["number", "number"], "number"}]}

  defp builtin_type(name) when name in ~w(day_of_year day_of_week month_of_year week_of_year) do
    result = if name in ~w(day_of_year week_of_year), do: "number", else: "string"
    {:overloads, for(t <- ~w(date date_time), do: {:function, [t], result})}
  end

  defp builtin_type(_), do: :unknown

  defp infer({:call, callee, args}, bindings) do
    case infer(callee, bindings) do
      {:overloads, signatures} ->
        actual = Enum.map(args, &infer(&1, bindings))

        Enum.find_value(signatures, :unknown, fn {:function, params, result} ->
          if arguments?(actual, params, bindings.closure), do: result
        end)

      {:function, params, type} when length(params) == length(args) ->
        type

      _ ->
        :unknown
    end
  end

  defp infer({:unary, :negate, expr}, bindings), do: infer(expr, bindings)
  defp infer({:unary, :not, _}, _), do: "boolean"

  defp infer({:literal, value}, _), do: primitive(value)

  defp infer({:identifier, key}, bindings) do
    Map.get_lazy(bindings, key, fn ->
      case Map.fetch(bindings.closure, key) do
        {:ok, {:builtin, name}} -> builtin_type(name)
        {:ok, value} -> primitive(value)
        :error -> builtin_type(key)
      end
    end)
  end

  defp infer({:if, _, yes, no}, bindings) do
    case {infer(yes, bindings), infer(no, bindings)} do
      {t, t} -> t
      {"Null", t} -> t
      {t, "Null"} -> t
      _ -> "Any"
    end
  end

  defp infer({:path, expr, key}, bindings) do
    case infer(expr, bindings) do
      {:context, fields} -> Map.get(fields, key, :unknown)
      _ -> :unknown
    end
  end

  defp infer({:range, _, _, first, _}, bindings), do: {:range, infer(first, bindings)}
  defp infer({:instance_of, _, _}, _), do: "boolean"

  defp infer({:context, entries}, bindings),
    do: {:context, Map.new(entries, fn {key, expr} -> {key, infer(expr, bindings)} end)}

  defp infer({:list, items}, bindings) do
    case Enum.uniq(Enum.map(items, &infer(&1, bindings))) do
      [] -> {:list, "Null"}
      [type] -> {:list, type}
      _ -> {:list, "Any"}
    end
  end

  defp infer({:binary, op, _, _}, _) when op in [:eq, :neq, :lt, :gt, :lte, :gte, :and, :or],
    do: "boolean"

  defp infer({:binary, _, a, b}, bindings) do
    case {infer(a, bindings), infer(b, bindings)} do
      {type, type} when type in ["string", "number"] -> type
      _ -> :unknown
    end
  end

  defp infer(_, _), do: :unknown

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

  defp conforms?({:function, a, s}, {:function, b, t}, c),
    do: arguments?(b, a, c) and conforms?(s, t, c)

  defp conforms?(_, _, _), do: false
end
