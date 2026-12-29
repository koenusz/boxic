defmodule Boxic.FEEL.Builtins do
  @moduledoc false

  alias Boxic.FEEL.{Duration, Numeric, OrderedContext, Semantics, XPathRegex}
  alias Boxic.FEEL.DateTime, as: FeelDateTime
  alias Boxic.FEEL.Time, as: FeelTime

  @builtins ~w(
    string_length
    upper_case
    lower_case
    substring
    substring_before
    substring_after
    contains
    ends_with
    starts_with
    split
    replace
    matches
    string_join
    get_value
    get_entries
    context
    context_put
    context_merge
    is
    day_of_year
    day_of_week
    month_of_year
    week_of_year
    years_and_months_duration
    now
    today
    before
    after
    meets
    met_by
    overlaps_before
    overlaps_after
    finishes
    finished_by
    includes
    during
    starts
    started_by
    coincides
    overlaps
    list_contains
    list_replace
    count
    all
    any
    sum
    min
    max
    mean
    append
    concatenate
    insert_before
    remove
    reverse
    sort
    index_of
    union
    distinct_values
    flatten
    sublist
    abs
    sqrt
    exp
    log
    even
    odd
    modulo
    product
    median
    mode
    stddev
    round
    floor
    ceiling
    decimal
    round_up
    round_down
    round_half_up
    round_half_down
    string
    number
    date
    time
    date_time
    duration
    range
    not
  )

  @range_relations ~w(before after meets met_by overlaps_before overlaps_after finishes
                      finished_by includes during starts started_by coincides overlaps)

  @spec resolve(String.t()) :: {:ok, {:builtin, String.t()}} | {:ok, nil}
  def resolve(name) when is_binary(name) do
    if name in @builtins do
      {:ok, {:builtin, name}}
    else
      {:ok, nil}
    end
  end

  @spec invoke(String.t(), [term()]) :: {:ok, term()} | {:error, Boxic.FEEL.Error.t()}
  def invoke(name, args) do
    with {:ok, normalized_args} <- normalize_args(name, args) do
      invoke_converted(name, normalized_args)
      |> null_if_not_finite()
    end
  rescue
    _ -> {:error, err(:evaluation_error, "built-in invocation failed")}
  end

  # A point or range parameter never expects a list. A direct call may
  # return null for incomparable operands, so convert before comparison.
  defp invoke_converted(name, [_, _ | _] = args)
       when name in @range_relations or name in ["min", "max"] do
    args = if Semantics.legacy_profile?(), do: args, else: Enum.map(args, &scalar/1)
    invoke_normalized(name, args)
  end

  defp invoke_converted(name, args) do
    case invoke_normalized(name, args) do
      {:error, _error} = original ->
        coerced_args = coerce_arguments(name, args)

        if coerced_args == args,
          do: original,
          else: invoke_normalized(name, coerced_args)

      result ->
        result
    end
  end

  # §10.3.2.9.4 applies conversions per parameter after direct overloads
  # have been tried. Never unwrap the list itself while converting an index
  # or a delimiter, or alter a list supplied as an Any-valued item.
  defp coerce_arguments(name, lists) when name in ~w(concatenate union),
    do: Enum.map(lists, &as_list/1)

  defp coerce_arguments(name, [list | rest])
       when name in ~w(append list_contains index_of count reverse distinct_values flatten context context_merge),
       do: [as_list(list) | rest]

  defp coerce_arguments(name, [list, position | rest])
       when name in ~w(insert_before list_replace remove string_join),
       do: [as_list(list), scalar(position) | rest]

  defp coerce_arguments(name, [list | rest]) when name in ~w(string_join sublist),
    do: [as_list(list) | Enum.map(rest, &scalar/1)]

  defp coerce_arguments("context_put", [context, key, value]), do: [scalar(context), key, value]
  defp coerce_arguments(_, args), do: Enum.map(args, &scalar/1)

  defp as_list(value) when is_list(value) or is_nil(value), do: value
  defp as_list(value), do: [value]

  defp scalar([value]), do: value
  defp scalar(value), do: value

  # FEEL numbers are finite. Decimal reports an overflow, such as in sum([9e6144, 9e6144]),
  # as an infinity, which is null.
  defp null_if_not_finite({:ok, %Decimal{coef: coef}}) when not is_integer(coef), do: {:ok, nil}
  defp null_if_not_finite(result), do: result

  defp finite_number(%Decimal{coef: coef} = number) when is_integer(coef), do: number
  defp finite_number(%Decimal{}), do: nil

  defp invoke_normalized(name, args) do
    case {name, args} do
      {"not", [value]} when is_boolean(value) ->
        {:ok, not value}

      {"not", [nil]} ->
        {:ok, nil}

      {"string_length", [value]} when is_binary(value) ->
        {:ok, Decimal.new(length(String.to_charlist(value)))}

      {"upper_case", [value]} when is_binary(value) ->
        {:ok, String.upcase(value)}

      {"lower_case", [value]} when is_binary(value) ->
        {:ok, String.downcase(value)}

      {"substring", [value, %Decimal{} = start]} when is_binary(value) ->
        substring(value, start, nil)

      {"substring", [value, %Decimal{} = start, %Decimal{} = len]} when is_binary(value) ->
        substring(value, start, len)

      {"substring_before", [value, match]} when is_binary(value) and is_binary(match) ->
        {:ok, substring_before(value, match)}

      {"substring_after", [value, match]} when is_binary(value) and is_binary(match) ->
        {:ok, substring_after(value, match)}

      {"contains", [value, match]} when is_binary(value) and is_binary(match) ->
        {:ok, String.contains?(value, match)}

      {"ends_with", [value, match]} when is_binary(value) and is_binary(match) ->
        {:ok, String.ends_with?(value, match)}

      {"starts_with", [value, match]} when is_binary(value) and is_binary(match) ->
        {:ok, String.starts_with?(value, match)}

      {"split", [value, delimiter]} when is_binary(value) and is_binary(delimiter) ->
        XPathRegex.split(value, delimiter)

      {"replace", [input, pattern, replacement]}
      when is_binary(input) and is_binary(pattern) and is_binary(replacement) ->
        XPathRegex.replace(input, pattern, replacement, "")

      {"replace", [input, pattern, replacement, flags]}
      when is_binary(input) and is_binary(pattern) and is_binary(replacement) and is_binary(flags) ->
        XPathRegex.replace(input, pattern, replacement, flags)

      {"matches", [input, pattern]} when is_binary(input) and is_binary(pattern) ->
        XPathRegex.matches(input, pattern, "")

      {"matches", [input, pattern, flags]}
      when is_binary(input) and is_binary(pattern) and is_binary(flags) ->
        XPathRegex.matches(input, pattern, flags)

      {"matches", [input, pattern, nil]} when is_binary(input) and is_binary(pattern) ->
        XPathRegex.matches(input, pattern, "")

      {"string_join", [list]} when is_list(list) ->
        string_join(list, "")

      {"string_join", [list, delimiter]} when is_list(list) and is_binary(delimiter) ->
        string_join(list, delimiter)

      {"string_join", [list, nil]} when is_list(list) ->
        string_join(list, "")

      {"string_join", [value]} when is_binary(value) ->
        {:ok, value}

      {"string_join", [value, delimiter]} when is_binary(value) and is_binary(delimiter) ->
        {:ok, value}

      {"get_value", [map, key]}
      when is_map(map) and not is_struct(map) and is_binary(key) ->
        {:ok, Map.get(map, key)}

      {"get_entries", [map]} when is_map(map) and not is_struct(map) ->
        {:ok,
         map
         |> OrderedContext.entries()
         |> Enum.map(fn {key, value} -> %{"key" => key, "value" => value} end)}

      {"context", [entries]} when is_list(entries) ->
        context_from_entries(entries)

      {"context", [entry]} when is_map(entry) and not is_struct(entry) ->
        context_from_entries([entry])

      {"context_put", [context, key, value]}
      when is_map(context) and not is_struct(context) and is_binary(key) ->
        {:ok, OrderedContext.put(context, key, value)}

      {"context_put", [context, keys, value]}
      when is_map(context) and not is_struct(context) and is_list(keys) ->
        context_put_path(context, keys, value)

      {"context_merge", [contexts]} when is_list(contexts) ->
        context_merge(contexts)

      {"context_merge", [context]} when is_map(context) and not is_struct(context) ->
        {:ok, context}

      {"is", [left, right]} ->
        {:ok, identical?(left, right)}

      {"is", args} when length(args) != 2 ->
        if Semantics.legacy_profile?(),
          do: {:ok, false},
          else: {:error, err(:arity_error, "is requires two positional arguments")}

      {"day_of_year", [value]} ->
        with {:ok, date} <- calendar_date(value), do: {:ok, Decimal.new(Date.day_of_year(date))}

      {"day_of_week", [value]} ->
        with {:ok, date} <- calendar_date(value),
             do:
               {:ok,
                Enum.at(
                  ~w(Monday Tuesday Wednesday Thursday Friday Saturday Sunday),
                  Date.day_of_week(date) - 1
                )}

      {"month_of_year", [value]} ->
        with {:ok, date} <- calendar_date(value),
             do:
               {:ok,
                Enum.at(
                  ~w(January February March April May June July August September October November December),
                  date.month - 1
                )}

      {"week_of_year", [value]} ->
        with {:ok, date} <- calendar_date(value) do
          {_year, week} = :calendar.iso_week_number({date.year, date.month, date.day})
          {:ok, Decimal.new(week)}
        end

      {"years_and_months_duration", [from, to]} ->
        years_and_months_duration(from, to)

      {"now", []} ->
        now = DateTime.utc_now()
        {:ok, time} = FeelTime.new(now.hour, now.minute, Decimal.new(now.second), {:offset, 0})
        {:ok, FeelDateTime.new(DateTime.to_date(now), time)}

      {"today", []} ->
        {:ok, Date.utc_today()}

      {relation, [left, right]}
      when relation in @range_relations and (is_nil(left) or is_nil(right)) ->
        {:ok, nil}

      {relation, [left, right]} when relation in @range_relations ->
        interval_relation(relation, bounded(left), bounded(right))

      {"count", [list]} when is_list(list) ->
        {:ok, Decimal.new(length(list))}

      {name, [nil]} when name in ["all", "any", "stddev"] ->
        {:error, err(:type_error, "aggregate requires a list or scalar value")}

      {"all", [list]} when is_list(list) ->
        boolean_aggregate(list, :all)

      {"all", values} when values != [] ->
        boolean_aggregate(values, :all)

      {"any", [list]} when is_list(list) ->
        boolean_aggregate(list, :any)

      {"any", values} when values != [] ->
        boolean_aggregate(values, :any)

      {"list_contains", [list, element]} when is_list(list) ->
        {:ok, Enum.any?(list, &Semantics.equal?(&1, element))}

      {"sum", [list]} when is_list(list) ->
        sum_list(list)

      {"sum", values} when values != [] ->
        sum_list(values)

      {"min", [list]} when is_list(list) ->
        min_list(list)

      {"min", values} when values != [] ->
        min_list(values)

      {"max", [list]} when is_list(list) ->
        max_list(list)

      {"max", values} when values != [] ->
        max_list(values)

      {"mean", [list]} when is_list(list) ->
        mean_list(list)

      {"mean", values} when values != [] ->
        mean_list(values)

      {"append", [list | values]} when is_list(list) and values != [] ->
        {:ok, list ++ values}

      {"concatenate", lists} when lists != [] ->
        if Enum.all?(lists, &is_list/1),
          do: {:ok, Enum.concat(lists)},
          else: {:error, err(:evaluation_error, "concatenate expects lists")}

      {"insert_before", [list, %Decimal{} = position, value]} when is_list(list) ->
        insert_before(list, position, value)

      {"remove", [list, %Decimal{} = position]} when is_list(list) ->
        remove_at(list, position)

      {"list_replace", [list, %Decimal{} = position, value]} when is_list(list) ->
        list_replace_at(list, position, value)

      {"list_replace", [value, %Decimal{} = position, new_value]} when not is_nil(value) ->
        list_replace_at([value], position, new_value)

      {"reverse", [list]} when is_list(list) ->
        {:ok, Enum.reverse(list)}

      {"index_of", [list, match]} when is_list(list) ->
        indexes =
          list
          |> Enum.with_index(1)
          |> Enum.filter(fn {value, _index} -> Semantics.equal?(value, match) end)
          |> Enum.map(fn {_value, index} -> Decimal.new(index) end)

        {:ok, indexes}

      {"union", lists} when lists != [] ->
        if Enum.all?(lists, &is_list/1),
          do: {:ok, lists |> Enum.concat() |> distinct()},
          else: {:error, err(:evaluation_error, "union expects lists")}

      {"distinct_values", [list]} when is_list(list) ->
        {:ok, distinct(list)}

      {"flatten", [list]} when is_list(list) ->
        {:ok, flatten(list)}

      {"sublist", [list, %Decimal{} = start]} when is_list(list) ->
        sublist(list, start, nil)

      {"sublist", [list, %Decimal{} = start, %Decimal{} = length]} when is_list(list) ->
        sublist(list, start, length)

      {"abs", [%Decimal{} = value]} ->
        {:ok, Decimal.abs(value)}

      {"sqrt", [%Decimal{} = value]} ->
        decimal_sqrt(value)

      {"exp", [%Decimal{} = value]} ->
        decimal_transcendental(Boxic.FEEL.Numeric.exp(value))

      {"log", [%Decimal{} = value]} ->
        if Decimal.compare(value, Decimal.new(0)) == :gt,
          do: decimal_transcendental(Boxic.FEEL.Numeric.log(value)),
          else: {:error, err(:type_error, "value outside function domain")}

      {"even", [%Decimal{} = value]} ->
        {:ok, even_number?(value)}

      {"odd", [%Decimal{} = value]} ->
        {:ok, not even_number?(value)}

      {name, [nil]} when name in ["sqrt", "exp", "log", "even", "odd", "product"] ->
        {:error, err(:type_error, "numeric argument required")}

      {"modulo", [%Decimal{} = dividend, %Decimal{} = divisor]} ->
        decimal_modulo(dividend, divisor)

      {"product", [list]} when is_list(list) ->
        product_list(list)

      {"product", values} when values != [] ->
        product_list(values)

      {"median", [list]} when is_list(list) ->
        median(list)

      {"median", values} when values != [] ->
        median(values)

      {"mode", [list]} when is_list(list) ->
        mode(list)

      {"mode", values} when values != [] ->
        mode(values)

      {"stddev", [list]} when is_list(list) ->
        stddev(list)

      {"stddev", values} when values != [] ->
        stddev(values)

      {"abs", [%Duration{} = value]} ->
        {:ok, Duration.abs(value)}

      {"round", [%Decimal{} = value]} ->
        {:ok, Decimal.round(value)}

      {"floor", [%Decimal{} = value]} ->
        round_at_scale(value, Decimal.new(0), :floor)

      {"floor", [%Decimal{} = value, %Decimal{} = scale]} ->
        round_at_scale(value, scale, :floor)

      {"ceiling", [%Decimal{} = value]} ->
        round_at_scale(value, Decimal.new(0), :ceiling)

      {"ceiling", [%Decimal{} = value, %Decimal{} = scale]} ->
        round_at_scale(value, scale, :ceiling)

      {"decimal", [%Decimal{} = value, %Decimal{} = scale]} ->
        round_at_scale(value, scale, :half_even)

      {"round_up", [%Decimal{} = value]} ->
        round_at_scale(value, Decimal.new(0), :up)

      {"round_up", [%Decimal{} = value, %Decimal{} = scale]} ->
        round_at_scale(value, scale, :up)

      {"round_down", [%Decimal{} = value]} ->
        round_at_scale(value, Decimal.new(0), :down)

      {"round_down", [%Decimal{} = value, %Decimal{} = scale]} ->
        round_at_scale(value, scale, :down)

      {"round_half_up", [%Decimal{} = value]} ->
        round_at_scale(value, Decimal.new(0), :half_up)

      {"round_half_up", [%Decimal{} = value, %Decimal{} = scale]} ->
        round_at_scale(value, scale, :half_up)

      {"round_half_down", [%Decimal{} = value]} ->
        round_at_scale(value, Decimal.new(0), :half_down)

      {"round_half_down", [%Decimal{} = value, %Decimal{} = scale]} ->
        round_at_scale(value, scale, :half_down)

      {"string", [value]} when is_binary(value) ->
        {:ok, value}

      {"string", [%Decimal{} = value]} ->
        {:ok, Decimal.to_string(value, :normal)}

      {"string", [value]} when is_boolean(value) ->
        {:ok, Atom.to_string(value)}

      {"string", [nil]} ->
        {:ok, nil}

      {"string", [%Date{} = value]} ->
        {:ok, Date.to_iso8601(value)}

      {"string", [%FeelTime{} = value]} ->
        {:ok, FeelTime.to_string(value)}

      {"string", [%FeelDateTime{} = value]} ->
        {:ok, FeelDateTime.to_string(value)}

      {"string", [%Duration{} = value]} ->
        {:ok, Duration.to_string(value)}

      {"string", [%Boxic.FEEL.Range{} = value]} ->
        {:ok, stringify_value(value)}

      {"string", [value]} when is_list(value) ->
        {:ok, stringify_value(value)}

      {"string", [value]} when is_map(value) and not is_struct(value) ->
        {:ok, stringify_value(value)}

      {"number", [value]} when is_binary(value) ->
        parse_number(value, nil, nil)

      {"number", [%Decimal{} = value]} ->
        {:ok, finite_number(value)}

      {"number", [value, grouping_separator, decimal_separator]} when is_binary(value) ->
        parse_number(value, grouping_separator, decimal_separator)

      {"date", [value]} when is_binary(value) ->
        parse_date(value)

      {"date", [%DateTime{} = value]} ->
        {:ok, DateTime.to_date(value)}

      {"date", [%NaiveDateTime{} = value]} ->
        {:ok, NaiveDateTime.to_date(value)}

      {"date", [%Date{} = value]} ->
        {:ok, value}

      {"date", [%FeelDateTime{} = value]} ->
        {:ok, value.date}

      {"date", [%Decimal{} = year, %Decimal{} = month, %Decimal{} = day]} ->
        new_date(year, month, day)

      {"time", [value]} when is_binary(value) ->
        parse_time(value)

      {"time", [%FeelTime{} = value]} ->
        {:ok, value}

      {"time", [%FeelDateTime{} = value]} ->
        {:ok, value.time}

      {"time", [%Time{} = value]} ->
        {:ok, FeelTime.from_elixir(value)}

      {"time", [%DateTime{} = value]} ->
        {:ok, value |> DateTime.to_time() |> FeelTime.from_elixir()}

      {"time", [%NaiveDateTime{} = value]} ->
        {:ok, value |> NaiveDateTime.to_time() |> FeelTime.from_elixir()}

      {"time", [%Date{}]} ->
        FeelTime.new(0, 0, 0, {:offset, 0})

      {"time", [%Decimal{} = hour, %Decimal{} = minute, %Decimal{} = second]} ->
        new_time(hour, minute, second, nil)

      {"time", [%Decimal{} = hour, %Decimal{} = minute, %Decimal{} = second, offset]} ->
        new_time(hour, minute, second, offset)

      {"date_time", [value]} when is_binary(value) ->
        parse_date_time(value)

      {"date_time", [%Date{} = date, %FeelTime{} = time]} ->
        {:ok, FeelDateTime.new(date, time)}

      {"date_time", [%FeelDateTime{} = datetime, %FeelTime{} = time]} ->
        {:ok, FeelDateTime.new(datetime.date, time)}

      {"date_time", [date, %FeelTime{} = time, zone]}
      when is_binary(zone) and (is_struct(date, Date) or is_struct(date, FeelDateTime)) ->
        date_time_with_zone(date, time, zone)

      {"date_time", [%DateTime{} = datetime, %Time{} = time]} ->
        DateTime.new(DateTime.to_date(datetime), time, datetime.time_zone)

      {"duration", [value]} when is_binary(value) ->
        case Duration.parse_iso8601(value) do
          {:ok, duration} -> {:ok, duration}
          _ -> {:error, err(:evaluation_error, "invalid duration literal")}
        end

      _ ->
        {:error, err(:arity_error, "invalid built-in invocation: #{name}/#{length(args)}")}
    end
  end

  defp decimal_sqrt(%Decimal{} = value) do
    case Decimal.compare(value, Decimal.new(0)) do
      :lt -> {:error, err(:type_error, "value outside function domain")}
      _ -> {:ok, Decimal.sqrt(value)}
    end
  end

  defp decimal_transcendental(nil),
    do: {:error, err(:evaluation_error, "number outside decimal range")}

  defp decimal_transcendental(value) do
    if Semantics.legacy_profile?(),
      do: {:ok, Decimal.round(value, 8, :half_even)},
      else: {:ok, value}
  end

  defp even_number?(%Decimal{exp: exp}) when exp > 0, do: true
  defp even_number?(value), do: exact_modulo(value, Decimal.new(2)).coef == 0

  defp decimal_modulo(_, %Decimal{coef: 0}),
    do: {:error, err(:type_error, "value outside function domain")}

  defp decimal_modulo(dividend, divisor), do: {:ok, exact_modulo(dividend, divisor)}

  # Table 77 requires the sign of the divisor. Compute the integer remainder
  # at a common decimal scale so a rounded quotient cannot change it.
  defp exact_modulo(%Decimal{exp: x} = a, %Decimal{exp: y} = b)
       when x in -6176..6144 and y in -6176..6144 do
    exp = min(x, y)
    dividend = a.sign * a.coef * Integer.pow(10, x - exp)
    divisor = b.sign * b.coef * Integer.pow(10, y - exp)
    remainder = Integer.mod(dividend, divisor)
    Decimal.new(b.sign, abs(remainder), exp) |> Decimal.apply_context()
  end

  @parameters %{
    "not" => ["negand"],
    "sort" => ["list", "precedes"],
    "union" => ["list"],
    "concatenate" => ["list"],
    "round" => ["n"],
    "string_length" => ["string"],
    "upper_case" => ["string"],
    "lower_case" => ["string"],
    "substring" => ["string", "start_position", "length"],
    "substring_before" => ["string", "match"],
    "substring_after" => ["string", "match"],
    "contains" => ["string", "match"],
    "ends_with" => ["string", "match"],
    "starts_with" => ["string", "match"],
    "split" => ["string", "delimiter"],
    "replace" => ["input", "pattern", "replacement", "flags"],
    "matches" => ["input", "pattern", "flags"],
    "string_join" => ["list", "delimiter"],
    "get_value" => ["m", "key"],
    "get_entries" => ["m"],
    "context" => ["entries"],
    "context_put" => [["context", "key", "value"], ["context", "keys", "value"]],
    "context_merge" => ["contexts"],
    "is" => ["value1", "value2"],
    "day_of_year" => ["date"],
    "day_of_week" => ["date"],
    "month_of_year" => ["date"],
    "week_of_year" => ["date"],
    "years_and_months_duration" => ["from", "to"],
    "list_contains" => ["list", "element"],
    "list_replace" => [["list", "position", "newItem"], ["list", "match", "newItem"]],
    "all" => ["list"],
    "any" => ["list"],
    "append" => ["list", "item"],
    "insert_before" => [["list", "position", "newItem"], ["list", "position", "new_item"]],
    "remove" => ["list", "position"],
    "reverse" => ["list"],
    "index_of" => ["list", "match"],
    "distinct_values" => ["list"],
    "flatten" => ["list"],
    "sublist" => ["list", "start_position", "length"],
    "floor" => ["n", "scale"],
    "ceiling" => ["n", "scale"],
    "decimal" => ["n", "scale"],
    "sqrt" => ["number"],
    "exp" => ["number"],
    "log" => ["number"],
    "even" => ["number"],
    "odd" => ["number"],
    "modulo" => ["dividend", "divisor"],
    "count" => ["list"],
    "sum" => ["list"],
    "mean" => ["list"],
    "min" => ["list"],
    "max" => ["list"],
    "product" => ["list"],
    "median" => ["list"],
    "mode" => ["list"],
    "stddev" => ["list"],
    "round_up" => ["n", "scale"],
    "round_down" => ["n", "scale"],
    "round_half_up" => ["n", "scale"],
    "round_half_down" => ["n", "scale"],
    "abs" => ["n"],
    "string" => ["from"],
    "number" => ["from", "grouping_separator", "decimal_separator"],
    "duration" => ["from"],
    "range" => ["from"],
    "date" => [["from"], ["year", "month", "day"]],
    "time" => [["from"], ["hour", "minute", "second", "offset"]],
    "date_time" => [["from"], ["date", "time"], ["date", "time", "timezone"]]
  }

  @doc false
  def normalize_args(name, args) do
    if Enum.any?(args, &match?({:named_arg, _, _}, &1)) do
      normalize_named_args(name, args)
    else
      {:ok, args}
    end
  end

  # Table 79. The two mixed before/after overloads have the same set of
  # parameter names. Preserve their declared call order to select the overload.
  defp signatures(name) when name in ["before", "after"],
    do: [~w(point1 point2), ~w(range1 range2), ~w(point range), ~w(range point)]

  defp signatures(name) when name in ["during", "finishes", "starts"],
    do: [~w(point range), ~w(range1 range2)]

  defp signatures(name) when name in ["includes", "finished_by", "started_by"],
    do: [~w(range point), ~w(range1 range2)]

  defp signatures("coincides"), do: [~w(point1 point2), ~w(range1 range2)]
  defp signatures(name) when name in @range_relations, do: [~w(range1 range2)]
  defp signatures(name), do: Map.get(@parameters, name, [])

  # These functions have a shorter overload or an optional trailing
  # parameter. Preserve its default when selecting a named signature.
  @optional_tail ~w(substring replace matches string_join sublist floor ceiling
                    round_up round_down round_half_up round_half_down time)

  def names, do: @builtins

  def parameters(name) do
    case signatures(name) do
      [head | _] = names when is_binary(head) -> [names]
      [] -> [[]]
      alternatives -> alternatives
    end
  end

  def optional_tail?(name), do: name in @optional_tail

  defp named_values(name, parameters, supplied) do
    formals =
      cond do
        Semantics.legacy_profile?() ->
          Enum.reverse(parameters)
          |> Enum.drop_while(&(not Map.has_key?(supplied, &1)))
          |> Enum.reverse()

        name == "number" and Map.keys(supplied) == ["from"] ->
          ["from"]

        name in @optional_tail and not Map.has_key?(supplied, List.last(parameters)) ->
          Enum.drop(parameters, -1)

        true ->
          parameters
      end

    # Table 64 binds every unsupplied formal of the selected signature to null.
    Enum.map(formals, &Map.get(supplied, &1))
  end

  defp normalize_named_args(name, args) do
    signatures = signatures(name)

    signatures =
      if signatures != [] and is_binary(hd(signatures)), do: [signatures], else: signatures

    if Enum.all?(args, &match?({:named_arg, _, _}, &1)) do
      entries = Enum.map(args, fn {:named_arg, key, value} -> {key, value} end)
      names = Enum.map(entries, &elem(&1, 0))

      invalid_context_key? =
        name == "context_put" and
          Enum.any?(entries, fn
            {"key", [_]} -> Semantics.legacy_profile?()
            {"key", values} when is_list(values) -> true
            _ -> false
          end)

      parameters =
        Enum.find(signatures, &(&1 == names)) ||
          Enum.find(signatures, fn signature -> names -- signature == [] end)

      if parameters != nil and length(names) == length(Enum.uniq(names)) and
           not invalid_context_key? do
        {:ok, named_values(name, parameters, Map.new(entries))}
      else
        {:error, err(:arity_error, "invalid named arguments for #{name}")}
      end
    else
      {:error, err(:arity_error, "cannot mix positional and named arguments")}
    end
  end

  defp parse_date_time(value) do
    case FeelDateTime.parse(value) do
      {:ok, datetime} ->
        {:ok, datetime}

      :error ->
        with {:ok, date} <- parse_date_only(value),
             {:ok, time} <- FeelTime.new(0, 0, 0) do
          {:ok, FeelDateTime.new(date, time)}
        else
          _ -> {:error, err(:evaluation_error, "invalid date_time literal")}
        end
    end
  end

  defp parse_date(value) do
    case parse_date_only(value) do
      {:ok, date} ->
        {:ok, date}

      {:error, _error} ->
        with {:ok, %FeelDateTime{} = datetime} <- parse_date_time(value),
             do: {:ok, datetime.date}
    end
  end

  defp parse_date_only(value) do
    case FeelDateTime.parse_date(value) do
      {:ok, date} -> {:ok, date}
      :error -> {:error, err(:evaluation_error, "invalid date literal")}
    end
  end

  defp parse_time(value) do
    case FeelTime.parse(value) do
      {:ok, time} ->
        {:ok, time}

      :error ->
        with {:ok, %FeelDateTime{} = datetime} <- parse_date_time(value), do: {:ok, datetime.time}
    end
  end

  defp new_date(year, month, day) do
    with {:ok, year} <- decimal_to_integer(year),
         {:ok, month} <- decimal_to_integer(month),
         {:ok, day} <- decimal_to_integer(day),
         true <- year in -999_999_999..999_999_999,
         {:ok, date} <- Date.new(year, month, day) do
      {:ok, date}
    else
      _ -> {:error, err(:evaluation_error, "invalid date components")}
    end
  end

  # The DMN 1.5 profile preserves decimal seconds in the component overload.
  # Table 73 note 2 of 1.6 also converts seconds to an integer.
  defp component_second(second) do
    if Semantics.legacy_profile?(), do: {:ok, second}, else: decimal_to_integer(second)
  end

  defp new_time(hour, minute, second, offset) do
    with {:ok, hour} <- decimal_to_integer(hour),
         {:ok, minute} <- decimal_to_integer(minute),
         {:ok, second} <- component_second(second),
         {:ok, zone} <- time_zone(offset),
         {:ok, time} <- FeelTime.new(hour, minute, second, zone) do
      {:ok, time}
    else
      _ -> {:error, err(:evaluation_error, "invalid time components")}
    end
  end

  # DMN 1.6 `date and time(date, time, timezone)`: `time` must not carry its own zone.
  defp date_time_with_zone(date, %FeelTime{zone: :floating} = time, zone) do
    date = if is_struct(date, FeelDateTime), do: date.date, else: date

    case FeelTime.with_zone(time, zone) do
      {:ok, zoned} -> {:ok, FeelDateTime.new(date, zoned)}
      :error -> {:error, err(:evaluation_error, "invalid time zone")}
    end
  end

  defp date_time_with_zone(_date, _time, _zone),
    do: {:error, err(:evaluation_error, "time must not have a time zone")}

  defp time_zone(nil), do: {:ok, :floating}

  defp time_zone(%Duration{kind: :year_month, months: 0}) do
    if Semantics.legacy_profile?(), do: {:ok, {:offset, 0}}, else: :error
  end

  defp time_zone(%Duration{kind: :day_time, seconds: seconds}) do
    case seconds do
      %Decimal{} ->
        case decimal_integer(seconds) do
          {:ok, value} -> {:ok, {:offset, value}}
          :error -> :error
        end

      value when is_integer(value) ->
        {:ok, {:offset, value}}
    end
  end

  defp time_zone(_value), do: :error

  defp substring_before(value, match) do
    case match do
      "" -> ""
      _ -> substring_before_match(value, match)
    end
  end

  defp substring_before_match(value, match) do
    case :binary.match(value, match) do
      {index, _length} -> binary_part(value, 0, index)
      :nomatch -> ""
    end
  end

  defp substring_after(value, match) do
    case match do
      "" -> value
      _ -> substring_after_match(value, match)
    end
  end

  defp substring_after_match(value, match) do
    case :binary.match(value, match) do
      {index, length} ->
        start = index + length
        binary_part(value, start, byte_size(value) - start)

      :nomatch ->
        ""
    end
  end

  defp substring(value, start, length) do
    start_position = decimal_truncate(start)

    codepoints = String.to_charlist(value)
    size = length(codepoints)
    index = if start_position > 0, do: start_position - 1, else: size + start_position
    available = size - index
    count = if length, do: decimal_truncate(length), else: available

    if index >= 0 and count > 0 and count <= available do
      {:ok, codepoints |> Enum.slice(index, count) |> List.to_string()}
    else
      {:error, err(:evaluation_error, "substring position or length outside the string")}
    end
  end

  defp round_at_scale(value, scale, mode) do
    case decimal_to_integer(scale) do
      {:ok, integer} when integer in -6111..6176 ->
        # No digits are discarded when the requested decimal place is
        # already below the least significant digit, even at negative scales.
        if integer >= -value.exp,
          do: {:ok, value},
          else: {:ok, Decimal.round(value, integer, mode)}

      {:ok, _integer} ->
        {:error, err(:type_error, "value outside function domain")}

      :error ->
        {:error, err(:type_error, "rounding scale must be an integer")}
    end
  end

  defp product_list([]), do: {:ok, nil}

  defp product_list(values) do
    with :ok <- validate_numeric_values(values), do: {:ok, Numeric.product(values)}
  end

  defp boolean_aggregate(values, operation) do
    if Enum.all?(values, &(&1 in [true, false, nil])) do
      result =
        case operation do
          :all ->
            cond do
              false in values -> false
              nil in values -> nil
              true -> true
            end

          :any ->
            cond do
              true in values -> true
              nil in values -> nil
              true -> false
            end
        end

      {:ok, result}
    else
      {:error, err(:type_error, "#{operation} expects boolean values")}
    end
  end

  defp median([]), do: {:ok, nil}

  defp median(values) do
    with :ok <- validate_numeric_values(values) do
      sorted = Enum.sort(values, &(Decimal.compare(&1, &2) != :gt))
      middle = div(length(sorted), 2)

      if rem(length(sorted), 2) == 1 do
        {:ok, Enum.at(sorted, middle)}
      else
        sorted |> Enum.slice(middle - 1, 2) |> mean_list()
      end
    end
  end

  defp mode([]), do: {:ok, []}

  defp mode(values) do
    with :ok <- validate_numeric_values(values) do
      frequencies = Enum.frequencies_by(values, &Decimal.normalize/1)
      highest_frequency = frequencies |> Map.values() |> Enum.max()

      modes =
        frequencies
        |> Enum.filter(fn {_value, frequency} -> frequency == highest_frequency end)
        |> Enum.map(&elem(&1, 0))
        |> Enum.sort(&(Decimal.compare(&1, &2) != :gt))

      {:ok, modes}
    end
  end

  # The standard deviation of fewer than two numbers is null.
  defp stddev(values) when length(values) < 2, do: {:ok, nil}

  defp stddev(values) do
    with :ok <- validate_numeric_values(values), do: {:ok, Numeric.stddev(values)}
  end

  defp validate_numeric_values(values) do
    if Enum.all?(values, &match?(%Decimal{}, &1)),
      do: :ok,
      else: {:error, err(:type_error, "aggregate expects numeric values")}
  end

  defp parse_number(value, grouping_separator, decimal_separator) do
    with true <- grouping_separator in [nil, " ", ",", "."],
         true <- decimal_separator in [nil, ",", "."],
         true <- grouping_separator != decimal_separator or is_nil(grouping_separator),
         without_grouping = remove_separator(value, grouping_separator),
         true <- valid_decimal_marker?(without_grouping, decimal_separator) do
      normalized = replace_decimal_separator(without_grouping, decimal_separator)

      # Table 73 note 1 refers to digits (rule 37). §10.3.2.3.1 identifies
      # rule 35 as the complete numeric literal, including fractions and exponents.
      with true <-
             Semantics.legacy_profile?() or
               Regex.match?(~r/\A-?(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?\z/, normalized),
           {:ok, number} <- Numeric.parse(normalized) do
        {:ok, number}
      else
        _ -> {:error, err(:evaluation_error, "invalid number literal")}
      end
    else
      false -> {:error, err(:evaluation_error, "invalid number separators")}
    end
  end

  defp remove_separator(value, nil), do: value
  defp remove_separator(value, separator), do: String.replace(value, separator, "")

  defp replace_decimal_separator(value, nil), do: value
  defp replace_decimal_separator(value, "."), do: value
  defp replace_decimal_separator(value, separator), do: String.replace(value, separator, ".")

  defp valid_decimal_marker?(_value, nil), do: true
  defp valid_decimal_marker?(_value, "."), do: true
  defp valid_decimal_marker?(value, _separator), do: not String.contains?(value, ".")

  defp decimal_truncate(value) do
    value
    |> Decimal.round(0, :down)
    |> Decimal.to_integer()
  end

  defp decimal_integer(value) do
    integer = Decimal.to_integer(value)
    if Decimal.equal?(value, Decimal.new(integer)), do: {:ok, integer}, else: :error
  rescue
    _ -> :error
  end

  # DMN 1.6 (10.3.2.9.4): a number supplied where an integer is expected is
  # implicitly converted by discarding its fractional part.
  defp decimal_to_integer(value) do
    value |> Decimal.round(0, :down) |> decimal_integer()
  rescue
    _ -> :error
  end

  defp sum_list([]), do: {:ok, nil}

  defp sum_list(values) do
    with :ok <- validate_numeric_values(values), do: {:ok, Numeric.sum(values)}
  end

  defp min_list([]), do: {:ok, nil}
  defp min_list(values), do: extreme(values, :lt)

  defp max_list([]), do: {:ok, nil}
  defp max_list(values), do: extreme(values, :gt)

  # `min` and `max` take comparable items (Table 75): numbers, strings, dates, times,
  # date-times, and durations, ordered as in Table 54. Items that cannot be compared with each
  # other, such as a number and a string, or two durations of different kinds, give null, and
  # so does an item that has no order at all, such as a list or a context.
  defp extreme([first | rest], wanted) do
    if Semantics.compare(first, first) == :not_comparable do
      {:ok, nil}
    else
      Enum.reduce_while(rest, {:ok, first}, fn value, {:ok, current} ->
        case Semantics.compare(value, current) do
          :not_comparable -> {:halt, {:ok, nil}}
          ^wanted -> {:cont, {:ok, value}}
          _ordering -> {:cont, {:ok, current}}
        end
      end)
    end
  end

  defp mean_list([]), do: {:ok, nil}

  defp mean_list(values) do
    with :ok <- validate_numeric_values(values), do: {:ok, Numeric.mean(values)}
  end

  defp insert_before(list, position, value) do
    with {:ok, position} <- decimal_to_integer(position),
         true <- position != 0 and abs(position) <= length(list) do
      index = if position > 0, do: position - 1, else: length(list) + position
      {:ok, List.insert_at(list, index, value)}
    else
      _ -> {:error, err(:evaluation_error, "insert position is outside the list")}
    end
  end

  defp remove_at(list, position) do
    with {:ok, position} <- decimal_to_integer(position),
         true <- position != 0 and abs(position) <= length(list) do
      index = if position > 0, do: position - 1, else: length(list) + position
      {:ok, List.delete_at(list, index)}
    else
      _ -> {:error, err(:evaluation_error, "remove position is outside the list")}
    end
  end

  defp list_replace_at(list, position, value) do
    index = position |> Decimal.round(0, :down) |> Decimal.to_integer()

    cond do
      index == 0 ->
        {:error, err(:evaluation_error, "list replace position cannot be zero")}

      abs(index) > length(list) ->
        {:error, err(:evaluation_error, "list replace position out of bounds")}

      index > 0 ->
        {:ok, List.replace_at(list, index - 1, value)}

      true ->
        {:ok, List.replace_at(list, index, value)}
    end
  end

  defp sublist(list, start, requested_length) do
    with {:ok, start} <- decimal_to_integer(start),
         true <- start != 0,
         {:ok, count} <- sublist_length(requested_length),
         index = if(start > 0, do: start - 1, else: length(list) + start),
         true <- index >= 0 and index < length(list),
         true <- is_nil(count) or index + count <= length(list) do
      {:ok, Enum.slice(list, index, count || length(list))}
    else
      _ -> {:error, err(:evaluation_error, "invalid sublist bounds")}
    end
  end

  defp sublist_length(nil), do: {:ok, nil}

  defp sublist_length(value) do
    with {:ok, length} <- decimal_to_integer(value),
         true <- length > 0,
         do: {:ok, length},
         else: (_ -> :error)
  end

  defp distinct(values) do
    Enum.reduce(values, [], fn value, result ->
      if Enum.any?(result, &Semantics.equal?(&1, value)), do: result, else: result ++ [value]
    end)
  end

  defp flatten(values) do
    Enum.flat_map(values, fn
      value when is_list(value) -> flatten(value)
      value -> [value]
    end)
  end

  defp string_join(values, delimiter) do
    values = Enum.reject(values, &is_nil/1)

    if Enum.all?(values, &is_binary/1),
      do: {:ok, Enum.join(values, delimiter)},
      else: {:error, err(:type_error, "string join expects strings")}
  end

  defp context_from_entries(entries) do
    entries
    |> Enum.reduce_while({:ok, %{}, []}, fn
      %{"key" => key, "value" => value}, {:ok, result, keys} when is_binary(key) ->
        if Map.has_key?(result, key),
          do: {:halt, {:error, err(:evaluation_error, "duplicate context key")}},
          else: {:cont, {:ok, Map.put(result, key, value), [key | keys]}}

      _entry, _result ->
        {:halt, {:error, err(:type_error, "invalid context entry")}}
    end)
    |> case do
      {:ok, result, keys} -> {:ok, OrderedContext.ordered(result, Enum.reverse(keys))}
      error -> error
    end
  end

  defp context_put_path(_context, [], _value),
    do: {:error, err(:evaluation_error, "context path cannot be empty")}

  defp context_put_path(context, keys, value) do
    if Enum.all?(keys, &is_binary/1) do
      put_context_path(context, keys, value)
    else
      {:error, err(:type_error, "context path expects string keys")}
    end
  end

  defp put_context_path(context, [key], value), do: {:ok, OrderedContext.put(context, key, value)}

  defp put_context_path(context, [key | rest], value) do
    case Map.get(context, key) do
      nested when is_map(nested) and not is_struct(nested) ->
        with {:ok, updated} <- put_context_path(nested, rest, value) do
          {:ok, OrderedContext.put(context, key, updated)}
        end

      _ ->
        {:error, err(:evaluation_error, "context path does not exist")}
    end
  end

  defp context_merge(contexts) do
    if Enum.all?(contexts, &(is_map(&1) and not is_struct(&1))) do
      {:ok, Enum.reduce(contexts, %{}, &OrderedContext.merge(&2, &1))}
    else
      {:error, err(:type_error, "context merge expects contexts")}
    end
  end

  defp identical?(%Decimal{} = left, %Decimal{} = right), do: Decimal.equal?(left, right)
  defp identical?(%FeelTime{} = left, %FeelTime{} = right), do: left == right
  defp identical?(%FeelDateTime{} = left, %FeelDateTime{} = right), do: left == right

  defp identical?(%Duration{} = left, %Duration{} = right),
    do: Duration.compare(left, right) == :eq

  defp identical?(left, right), do: OrderedContext.public(left) == OrderedContext.public(right)

  defp calendar_date(%Date{} = date), do: {:ok, date}
  defp calendar_date(%FeelDateTime{date: date}), do: {:ok, date}
  defp calendar_date(_value), do: {:error, err(:type_error, "calendar function expects a date")}

  defp years_and_months_duration(from, to) do
    with {:ok, from_date} <- calendar_date(from),
         {:ok, to_date} <- calendar_date(to) do
      months = (to_date.year - from_date.year) * 12 + to_date.month - from_date.month

      months =
        cond do
          months > 0 and to_date.day < from_date.day -> months - 1
          months < 0 and to_date.day > from_date.day -> months + 1
          true -> months
        end

      {:ok, %Duration{kind: :year_month, months: months, seconds: 0}}
    end
  end

  # Missing bounds participate in interval relations only. They are never
  # ordinary comparable FEEL values or aliases for explicit null endpoints.
  defp bounded(%Boxic.FEEL.Range{start: :unbounded} = r), do: %{r | start: :negative_infinity}
  defp bounded(%Boxic.FEEL.Range{end: :unbounded} = r), do: %{r | end: :positive_infinity}
  defp bounded(value), do: value

  defp interval_relation("before", left, right), do: {:ok, before?(left, right)}
  defp interval_relation("after", left, right), do: {:ok, after?(left, right)}

  defp interval_relation("meets", %Boxic.FEEL.Range{} = left, %Boxic.FEEL.Range{} = right),
    do: {:ok, meets?(left, right)}

  defp interval_relation("met_by", %Boxic.FEEL.Range{} = left, %Boxic.FEEL.Range{} = right),
    do: {:ok, met_by?(left, right)}

  defp interval_relation(
         "overlaps_before",
         %Boxic.FEEL.Range{} = left,
         %Boxic.FEEL.Range{} = right
       ),
       do: {:ok, overlaps_before?(left, right)}

  defp interval_relation(
         "overlaps_after",
         %Boxic.FEEL.Range{} = left,
         %Boxic.FEEL.Range{} = right
       ),
       do: {:ok, overlaps_after?(left, right)}

  defp interval_relation("includes", %Boxic.FEEL.Range{} = range, value),
    do: {:ok, includes?(range, value)}

  defp interval_relation("during", value, %Boxic.FEEL.Range{} = range),
    do: {:ok, during?(value, range)}

  defp interval_relation("starts", value, %Boxic.FEEL.Range{} = range),
    do: {:ok, starts?(value, range)}

  defp interval_relation("started_by", %Boxic.FEEL.Range{} = range, value),
    do: {:ok, started_by?(range, value)}

  defp interval_relation("finishes", value, %Boxic.FEEL.Range{} = range),
    do: {:ok, finishes?(value, range)}

  defp interval_relation("finished_by", %Boxic.FEEL.Range{} = range, value),
    do: {:ok, finished_by?(range, value)}

  defp interval_relation("coincides", left, right), do: {:ok, coincides?(left, right)}

  defp interval_relation("overlaps", %Boxic.FEEL.Range{} = left, %Boxic.FEEL.Range{} = right),
    do: {:ok, overlaps?(left, right)}

  defp interval_relation(_relation, _left, _right),
    do: {:error, err(:type_error, "invalid interval relation operands")}

  # The relations below are the formulas of DMN 1.5 Table 78 ("Semantics of range functions"),
  # written the way the table writes them. `point`, `point1`, and `point2` are values;
  # `range`, `range1`, and `range2` are ranges, and "range.end included" is the flag
  # `end_inclusive` of the range.
  #
  # The formulas are logic over `<`, `=`, and `>` of endpoints, evaluated as FEEL evaluates `and`,
  # `or`, and `not`: with null as the third value. Endpoints that cannot be compared with each
  # other, such as a number and a string, or a null endpoint, make the comparison null, and the
  # relation is null unless a `false` or a `true` elsewhere in the formula decides it.

  # before(point1, point2) ...
  defp before?(%Boxic.FEEL.Range{} = range1, %Boxic.FEEL.Range{} = range2) do
    # (d) range1.end < range2.start or
    #     ((not(range1.end included) or not(range2.start included)) and
    #      range1.end = range2.start)
    any3([
      lt(range1.end, range2.start),
      all3([
        any3([not3(range1.end_inclusive), not3(range2.start_inclusive)]),
        eq(range1.end, range2.start)
      ])
    ])
  end

  defp before?(%Boxic.FEEL.Range{} = range, point) do
    # (c) range.end < point or (range.end = point and not(range.end included))
    any3([lt(range.end, point), all3([eq(range.end, point), not3(range.end_inclusive)])])
  end

  defp before?(point, %Boxic.FEEL.Range{} = range) do
    # (b) point < range.start or (point = range.start and not(range.start included))
    any3([lt(point, range.start), all3([eq(point, range.start), not3(range.start_inclusive)])])
  end

  # (a) point1 < point2
  defp before?(point1, point2), do: lt(point1, point2)

  # after(point1, point2) ...
  defp after?(%Boxic.FEEL.Range{} = range1, %Boxic.FEEL.Range{} = range2) do
    # (d) range1.start > range2.end or
    #     ((not(range1.start included) or not(range2.end included)) and
    #      range1.start = range2.end)
    any3([
      gt(range1.start, range2.end),
      all3([
        any3([not3(range1.start_inclusive), not3(range2.end_inclusive)]),
        eq(range1.start, range2.end)
      ])
    ])
  end

  defp after?(%Boxic.FEEL.Range{} = range, point) do
    # (c) range.start > point or (range.start = point and not(range.start included))
    any3([gt(range.start, point), all3([eq(range.start, point), not3(range.start_inclusive)])])
  end

  defp after?(point, %Boxic.FEEL.Range{} = range) do
    # (b) point > range.end or (point = range.end and not(range.end included))
    any3([gt(point, range.end), all3([eq(point, range.end), not3(range.end_inclusive)])])
  end

  # (a) point1 > point2
  defp after?(point1, point2), do: gt(point1, point2)

  # (a) meets(range1, range2): range1.end included and range2.start included and
  #     range1.end = range2.start
  defp meets?(range1, range2) do
    all3([range1.end_inclusive, range2.start_inclusive, eq(range1.end, range2.start)])
  end

  # (a) met by(range1, range2): range1.start included and range2.end included and
  #     range1.start = range2.end
  defp met_by?(range1, range2) do
    all3([range1.start_inclusive, range2.end_inclusive, eq(range1.start, range2.end)])
  end

  # (a) overlaps(range1, range2):
  #     (range1.end > range2.start or
  #      (range1.end = range2.start and range1.end included and range2.start included)) and
  #     (range1.start < range2.end or
  #      (range1.start = range2.end and range1.start included and range2.end included))
  defp overlaps?(range1, range2) do
    all3([
      any3([
        gt(range1.end, range2.start),
        all3([eq(range1.end, range2.start), range1.end_inclusive, range2.start_inclusive])
      ]),
      any3([
        lt(range1.start, range2.end),
        all3([eq(range1.start, range2.end), range1.start_inclusive, range2.end_inclusive])
      ])
    ])
  end

  # (a) overlaps before(range1, range2):
  #     (range1.start < range2.start or
  #      (range1.start = range2.start and range1.start included and
  #       not(range2.start included))) and
  #     (range1.end > range2.start or
  #      (range1.end = range2.start and range1.end included and range2.start included)) and
  #     (range1.end < range2.end or
  #      (range1.end = range2.end and (not(range1.end included) or range2.end included)))
  defp overlaps_before?(range1, range2) do
    all3([
      any3([
        lt(range1.start, range2.start),
        all3([
          eq(range1.start, range2.start),
          range1.start_inclusive,
          not3(range2.start_inclusive)
        ])
      ]),
      any3([
        gt(range1.end, range2.start),
        all3([eq(range1.end, range2.start), range1.end_inclusive, range2.start_inclusive])
      ]),
      any3([
        lt(range1.end, range2.end),
        all3([
          eq(range1.end, range2.end),
          any3([not3(range1.end_inclusive), range2.end_inclusive])
        ])
      ])
    ])
  end

  # (a) overlaps after(range1, range2):
  #     (range2.start < range1.start or
  #      (range2.start = range1.start and range2.start included and
  #       not(range1.start included))) and
  #     (range2.end > range1.start or
  #      (range2.end = range1.start and range2.end included and range1.start included)) and
  #     (range2.end < range1.end or
  #      (range2.end = range1.end and (not(range2.end included) or range1.end included)))
  defp overlaps_after?(range1, range2) do
    all3([
      any3([
        lt(range2.start, range1.start),
        all3([
          eq(range2.start, range1.start),
          range2.start_inclusive,
          not3(range1.start_inclusive)
        ])
      ]),
      any3([
        gt(range2.end, range1.start),
        all3([eq(range2.end, range1.start), range2.end_inclusive, range1.start_inclusive])
      ]),
      any3([
        lt(range2.end, range1.end),
        all3([
          eq(range2.end, range1.end),
          any3([not3(range2.end_inclusive), range1.end_inclusive])
        ])
      ])
    ])
  end

  # finishes(point, range) ...
  defp finishes?(%Boxic.FEEL.Range{} = range1, %Boxic.FEEL.Range{} = range2) do
    # (b) range1.end included = range2.end included and range1.end = range2.end and
    #     (range1.start > range2.start or
    #      (range1.start = range2.start and
    #       (not(range1.start included) or range2.start included)))
    all3([
      range1.end_inclusive == range2.end_inclusive,
      eq(range1.end, range2.end),
      any3([
        gt(range1.start, range2.start),
        all3([
          eq(range1.start, range2.start),
          any3([not3(range1.start_inclusive), range2.start_inclusive])
        ])
      ])
    ])
  end

  # (a) range.end included and range.end = point
  defp finishes?(point, range), do: all3([range.end_inclusive, eq(range.end, point)])

  # finished by(range, point) ...
  defp finished_by?(%Boxic.FEEL.Range{} = range1, %Boxic.FEEL.Range{} = range2) do
    # (b) range1.end included = range2.end included and range1.end = range2.end and
    #     (range1.start < range2.start or
    #      (range1.start = range2.start and
    #       (range1.start included or not(range2.start included))))
    all3([
      range1.end_inclusive == range2.end_inclusive,
      eq(range1.end, range2.end),
      any3([
        lt(range1.start, range2.start),
        all3([
          eq(range1.start, range2.start),
          any3([range1.start_inclusive, not3(range2.start_inclusive)])
        ])
      ])
    ])
  end

  # (a) range.end included and range.end = point
  defp finished_by?(range, point), do: all3([range.end_inclusive, eq(range.end, point)])

  # includes(range, point) ...
  defp includes?(range1, %Boxic.FEEL.Range{} = range2) do
    # (b) (range1.start < range2.start or
    #      (range1.start = range2.start and
    #       (range1.start included or not(range2.start included)))) and
    #     (range1.end > range2.end or
    #      (range1.end = range2.end and (range1.end included or not(range2.end included))))
    all3([
      any3([
        lt(range1.start, range2.start),
        all3([
          eq(range1.start, range2.start),
          any3([range1.start_inclusive, not3(range2.start_inclusive)])
        ])
      ]),
      any3([
        gt(range1.end, range2.end),
        all3([
          eq(range1.end, range2.end),
          any3([range1.end_inclusive, not3(range2.end_inclusive)])
        ])
      ])
    ])
  end

  defp includes?(range, point), do: point_in_range?(range, point)

  # during(point, range) ...
  defp during?(%Boxic.FEEL.Range{} = range1, %Boxic.FEEL.Range{} = range2) do
    # (b) (range2.start < range1.start or
    #      (range2.start = range1.start and
    #       (range2.start included or not(range1.start included)))) and
    #     (range2.end > range1.end or
    #      (range2.end = range1.end and (range2.end included or not(range1.end included))))
    all3([
      any3([
        lt(range2.start, range1.start),
        all3([
          eq(range2.start, range1.start),
          any3([range2.start_inclusive, not3(range1.start_inclusive)])
        ])
      ]),
      any3([
        gt(range2.end, range1.end),
        all3([
          eq(range2.end, range1.end),
          any3([range2.end_inclusive, not3(range1.end_inclusive)])
        ])
      ])
    ])
  end

  defp during?(point, range), do: point_in_range?(range, point)

  # (a) of includes(range, point) and of during(point, range):
  #     (range.start < point and range.end > point) or
  #     (range.start = point and range.start included) or
  #     (range.end = point and range.end included)
  defp point_in_range?(range, point) do
    any3([
      all3([lt(range.start, point), gt(range.end, point)]),
      all3([eq(range.start, point), range.start_inclusive]),
      all3([eq(range.end, point), range.end_inclusive])
    ])
  end

  # starts(point, range) ...
  defp starts?(%Boxic.FEEL.Range{} = range1, %Boxic.FEEL.Range{} = range2) do
    # (b) range1.start = range2.start and range1.start included = range2.start included and
    #     (range1.end < range2.end or
    #      (range1.end = range2.end and (not(range1.end included) or range2.end included)))
    all3([
      eq(range1.start, range2.start),
      range1.start_inclusive == range2.start_inclusive,
      any3([
        lt(range1.end, range2.end),
        all3([
          eq(range1.end, range2.end),
          any3([not3(range1.end_inclusive), range2.end_inclusive])
        ])
      ])
    ])
  end

  # (a) range.start = point and range.start included
  defp starts?(point, range), do: all3([eq(range.start, point), range.start_inclusive])

  # started by(range, point) ...
  defp started_by?(%Boxic.FEEL.Range{} = range1, %Boxic.FEEL.Range{} = range2) do
    # (b) range1.start = range2.start and range1.start included = range2.start included and
    #     (range2.end < range1.end or
    #      (range2.end = range1.end and (not(range2.end included) or range1.end included)))
    all3([
      eq(range1.start, range2.start),
      range1.start_inclusive == range2.start_inclusive,
      any3([
        lt(range2.end, range1.end),
        all3([
          eq(range2.end, range1.end),
          any3([not3(range2.end_inclusive), range1.end_inclusive])
        ])
      ])
    ])
  end

  # (a) range.start = point and range.start included
  defp started_by?(range, point), do: all3([eq(range.start, point), range.start_inclusive])

  # coincides(point1, point2) ...
  defp coincides?(%Boxic.FEEL.Range{} = range1, %Boxic.FEEL.Range{} = range2) do
    # (b) range1.start = range2.start and range1.start included = range2.start included and
    #     range1.end = range2.end and range1.end included = range2.end included
    all3([
      eq(range1.start, range2.start),
      range1.start_inclusive == range2.start_inclusive,
      eq(range1.end, range2.end),
      range1.end_inclusive == range2.end_inclusive
    ])
  end

  # §10.3.4.7 admits scalar points and ranges, even though FEEL equality
  # itself is also defined for lists and contexts.
  defp coincides?(point1, point2) do
    if Semantics.legacy_profile?() or
         (Semantics.kind(point1) != nil and Semantics.kind(point2) != nil),
       do: Semantics.equal(point1, point2)
  end

  # `<`, `=`, and `>` of two endpoints, or null when they have no order.
  defp lt(left, right), do: ordered?(left, right, :lt)
  defp eq(left, right) when is_binary(left) and is_binary(right), do: left == right
  defp eq(left, right), do: ordered?(left, right, :eq)
  defp gt(left, right), do: ordered?(left, right, :gt)

  defp ordered?(a, a, op) when a in [:negative_infinity, :positive_infinity], do: op == :eq
  defp ordered?(a, b, op) when a == :negative_infinity or b == :positive_infinity, do: op == :lt
  defp ordered?(a, b, op) when a == :positive_infinity or b == :negative_infinity, do: op == :gt

  defp ordered?(left, right, expected) do
    case Semantics.compare(left, right) do
      :not_comparable -> nil
      ^expected -> true
      _other -> false
    end
  end

  # FEEL's `and`, `or`, and `not` (Tables 50 and 51), over a list of operands.
  defp all3(operands) do
    cond do
      Enum.any?(operands, &(&1 == false)) -> false
      Enum.any?(operands, &is_nil/1) -> nil
      true -> true
    end
  end

  defp any3(operands) do
    cond do
      Enum.any?(operands, &(&1 == true)) -> true
      Enum.any?(operands, &is_nil/1) -> nil
      true -> false
    end
  end

  defp not3(true), do: false
  defp not3(false), do: true
  defp not3(_other), do: nil

  defp stringify_value(value) when is_binary(value), do: "\"#{escape_string(value)}\""
  defp stringify_value(%Decimal{} = value), do: Decimal.to_string(value, :normal)
  defp stringify_value(value) when is_boolean(value), do: Atom.to_string(value)
  defp stringify_value(:unbounded), do: ""
  defp stringify_value(nil), do: "null"
  defp stringify_value(%Date{} = value), do: ~s|@"#{Date.to_iso8601(value)}"|
  defp stringify_value(%FeelTime{} = value), do: ~s|@"#{FeelTime.to_string(value)}"|
  defp stringify_value(%FeelDateTime{} = value), do: ~s|@"#{FeelDateTime.to_string(value)}"|
  defp stringify_value(%Duration{} = value), do: ~s|@"#{Duration.to_string(value)}"|

  defp stringify_value(%Boxic.FEEL.Range{} = range) do
    open = if range.start_inclusive, do: "[", else: "("
    close = if range.end_inclusive, do: "]", else: ")"
    open <> stringify_value(range.start) <> ".." <> stringify_value(range.end) <> close
  end

  defp stringify_value(value) when is_list(value),
    do: "[" <> Enum.map_join(value, ", ", &stringify_value/1) <> "]"

  defp stringify_value(value) when is_map(value) and not is_struct(value) do
    entries =
      value
      |> OrderedContext.entries()
      |> Enum.map_join(", ", fn {key, item} ->
        "#{stringify_context_key(key)}: #{stringify_value(item)}"
      end)

    "{" <> entries <> "}"
  end

  defp stringify_context_key(key) do
    if Regex.match?(~r/^[\p{L}_][\p{L}\p{N}_ ]*$/u, key),
      do: key,
      else: "\"#{escape_string(key)}\""
  end

  defp escape_string(value),
    do: value |> String.replace("\\", "\\\\") |> String.replace("\"", "\\\"")

  defp err(code, message), do: %Boxic.FEEL.Error{code: code, message: message}
end
