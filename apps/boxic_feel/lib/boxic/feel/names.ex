defmodule Boxic.FEEL.Names do
  @moduledoc false
  alias Boxic.FEEL.Tokenizer

  # §10.3.1.4 compares token sequences, ignoring whitespace between
  # tokens but preserving case and the contents of string literals.
  def key(name) when is_binary(name) do
    case Tokenizer.name_tokens(name) do
      {:ok, tokens} -> tokens
      _ -> String.trim(name)
    end
  end

  def key(name), do: name

  def equal?(name, name), do: true
  def equal?(left, right), do: key(left) == key(right)

  # Normalize only the multi-word primitive names. User-defined types
  # retain their original spelling for namespace lookup and diagnostics.
  def primitive_name(name) do
    case key(name) do
      [{:identifier, "date"}, :and, {:identifier, "time"}] ->
        "date and time"

      [{:identifier, "days"}, :and, {:identifier, "time"}, {:identifier, "duration"}] ->
        "days and time duration"

      [{:identifier, "years"}, :and, {:identifier, "months"}, {:identifier, "duration"}] ->
        "years and months duration"

      _ ->
        name
    end
  end

  # Match tokens, never source text. Strings and comments are opaque and
  # punctuation outside a name stops matching (§10.3.1.4–6).
  def resolve(tokens, context) do
    names = context |> Map.keys() |> Enum.sort() |> Enum.reduce(%{}, &index/2)
    collect(tokens, names, context, [])
  end

  defp fields(map) when is_non_struct_map(map), do: Map.keys(map)
  defp fields(list) when is_list(list), do: Enum.flat_map(list, &fields/1)
  defp fields(_), do: []

  defp scope([:dot, {:identifier, name} | previous], context) do
    case scope(previous, context) do
      map when is_non_struct_map(map) -> Map.get(map, name)
      list when is_list(list) -> for row <- list, is_non_struct_map(row), do: Map.get(row, name)
      _ -> nil
    end
  end

  defp scope(_, context), do: context

  # Resolve names declared inside braces only in that context. Look ahead
  # for keys so a reference can precede its declaration.
  defp split_context([], _, _), do: :error
  defp split_context([:rbrace | rest], 0, acc), do: {Enum.reverse(acc), rest}

  defp split_context([t | rest], depth, acc) do
    next =
      case t do
        :lbrace -> depth + 1
        :rbrace -> depth - 1
        _ -> depth
      end

    split_context(rest, next, [t | acc])
  end

  defp keys([], _, _, names), do: names

  defp keys([token | rest], depth, key, names) do
    cond do
      token in [:lparen, :lbrace, :lbracket] -> keys(rest, depth + 1, nil, names)
      token in [:rparen, :rbrace, :rbracket] -> keys(rest, max(0, depth - 1), nil, names)
      depth != 0 -> keys(rest, depth, nil, names)
      token == :comma -> keys(rest, depth, [], names)
      is_nil(key) -> keys(rest, depth, nil, names)
      token == :colon -> keys(rest, depth, nil, add_key(Enum.reverse(key), names))
      true -> keys(rest, depth, [token | key], names)
    end
  end

  defp add_key(key, names) do
    case Boxic.FEEL.Parser.context_key(key) do
      {:ok, name} -> index(name, names)
      _ -> names
    end
  end

  defp index(name, names) when is_binary(name) do
    if String.valid?(name) and Regex.match?(~r/[^a-zA-Z0-9_]/, name) do
      case Tokenizer.name_tokens(name) do
        {:ok, [{:qualified_name, _} | _] = tokens} ->
          if Enum.all?(tokens, &part?/1), do: put(names, tokens, name), else: names

        {:ok, [{:identifier, _}, _ | _] = tokens} ->
          if Enum.all?(tokens, &part?/1), do: put(names, tokens, name), else: names

        _ ->
          names
      end
    else
      names
    end
  end

  defp index(_, names), do: names

  defp part?({kind, _}), do: kind in [:identifier, :qualified_name, :number, :boolean, :null]

  defp part?(token),
    do:
      token in [
        :plus,
        :minus,
        :mul,
        :div,
        :dot,
        :apostrophe,
        :ascii_apostrophe,
        :and,
        :or,
        :if,
        :then,
        :else,
        :return,
        :in,
        :some,
        :every,
        :satisfies,
        :function,
        :of,
        :for,
        :between,
        :instance,
        :not
      ]

  defp put(tree, [], name), do: Map.put_new(tree, :name, name)
  defp put(tree, [h | t], name), do: Map.put(tree, h, put(Map.get(tree, h, %{}), t, name))

  defp longest(tree, tokens, previous) do
    best = if tree[:name], do: {tree.name, tokens}, else: previous

    case tokens do
      [head | tail] when is_map_key(tree, head) -> longest(tree[head], tail, best)
      _ -> best
    end
  end

  defp collect([], _, _, acc), do: Enum.reverse(acc)

  defp collect([:lbrace | rest], names, context, acc) do
    case split_context(rest, 0, []) do
      :error ->
        Enum.reverse(acc, [:lbrace | rest])

      {inside, tail} ->
        local = keys(inside, 0, [], %{})
        body = collect(inside, keys(inside, 0, [], names), context, [])
        acc = [:rbrace | Enum.reverse(body, [:lbrace | acc])]

        case tail do
          [:dot | more] -> take(more, local, names, context, [:dot | acc])
          _ -> collect(tail, names, context, acc)
        end
    end
  end

  defp collect(tokens, names, context, [:dot | _] = acc) do
    fields = acc |> scope(context) |> fields() |> Enum.sort() |> Enum.reduce(%{}, &index/2)
    take(tokens, fields, names, context, acc)
  end

  defp collect(tokens, names, context, acc), do: take(tokens, names, names, context, acc)

  defp take([], _, _, _, acc), do: Enum.reverse(acc)

  defp take(tokens, active, names, context, acc) do
    case longest(active, tokens, nil) do
      nil ->
        {token, rest} = phrase(tokens)
        collect(rest, names, context, [token | acc])

      {name, rest} ->
        collect(rest, names, context, [{:identifier, name} | acc])
    end
  end

  defp phrase([{:identifier, "substring"}, {:identifier, "before"} | tail]),
    do: {{:identifier, "substring_before"}, tail}

  defp phrase([{:identifier, "substring"}, {:identifier, "after"} | tail]),
    do: {{:identifier, "substring_after"}, tail}

  defp phrase([{:identifier, "string"}, {:identifier, "length"} | tail]),
    do: {{:identifier, "string_length"}, tail}

  defp phrase([{:identifier, "string"}, {:identifier, "join"} | tail]),
    do: {{:identifier, "string_join"}, tail}

  defp phrase([{:identifier, "get"}, {:identifier, "value"} | tail]),
    do: {{:identifier, "get_value"}, tail}

  defp phrase([{:identifier, "get"}, {:identifier, "entries"} | tail]),
    do: {{:identifier, "get_entries"}, tail}

  defp phrase([{:identifier, "context"}, {:identifier, "put"} | tail]),
    do: {{:identifier, "context_put"}, tail}

  defp phrase([{:identifier, "context"}, {:identifier, "merge"} | tail]),
    do: {{:identifier, "context_merge"}, tail}

  defp phrase([{:identifier, "day"}, :of, {:identifier, "year"} | tail]),
    do: {{:identifier, "day_of_year"}, tail}

  defp phrase([{:identifier, "day"}, :of, {:identifier, "week"} | tail]),
    do: {{:identifier, "day_of_week"}, tail}

  defp phrase([{:identifier, "month"}, :of, {:identifier, "year"} | tail]),
    do: {{:identifier, "month_of_year"}, tail}

  defp phrase([{:identifier, "week"}, :of, {:identifier, "year"} | tail]),
    do: {{:identifier, "week_of_year"}, tail}

  defp phrase([
         {:identifier, "years"},
         :and,
         {:identifier, "months"},
         {:identifier, "duration"} | tail
       ]),
       do: {{:identifier, "years_and_months_duration"}, tail}

  defp phrase([{:identifier, "overlaps"}, {:identifier, "before"} | tail]),
    do: {{:identifier, "overlaps_before"}, tail}

  defp phrase([{:identifier, "overlaps"}, {:identifier, "after"} | tail]),
    do: {{:identifier, "overlaps_after"}, tail}

  defp phrase([{:identifier, "finished"}, {:identifier, "by"} | tail]),
    do: {{:identifier, "finished_by"}, tail}

  defp phrase([{:identifier, "started"}, {:identifier, "by"} | tail]),
    do: {{:identifier, "started_by"}, tail}

  defp phrase([{:identifier, "met"}, {:identifier, "by"} | tail]),
    do: {{:identifier, "met_by"}, tail}

  defp phrase([{:identifier, "ends"}, {:identifier, "with"} | tail]),
    do: {{:identifier, "ends_with"}, tail}

  defp phrase([{:identifier, "starts"}, {:identifier, "with"} | tail]),
    do: {{:identifier, "starts_with"}, tail}

  defp phrase([{:identifier, "upper"}, {:identifier, "case"} | tail]),
    do: {{:identifier, "upper_case"}, tail}

  defp phrase([{:identifier, "lower"}, {:identifier, "case"} | tail]),
    do: {{:identifier, "lower_case"}, tail}

  defp phrase([{:identifier, "round"}, {:identifier, "half"}, {:identifier, "up"} | tail]),
    do: {{:identifier, "round_half_up"}, tail}

  defp phrase([{:identifier, "round"}, {:identifier, "half"}, {:identifier, "down"} | tail]),
    do: {{:identifier, "round_half_down"}, tail}

  defp phrase([{:identifier, "round"}, {:identifier, "up"} | tail]),
    do: {{:identifier, "round_up"}, tail}

  defp phrase([{:identifier, "round"}, {:identifier, "down"} | tail]),
    do: {{:identifier, "round_down"}, tail}

  defp phrase([{:identifier, "list"}, {:identifier, "contains"} | tail]),
    do: {{:identifier, "list_contains"}, tail}

  defp phrase([{:identifier, "list"}, {:identifier, "replace"} | tail]),
    do: {{:identifier, "list_replace"}, tail}

  defp phrase([{:identifier, "insert"}, {:identifier, "before"} | tail]),
    do: {{:identifier, "insert_before"}, tail}

  defp phrase([{:identifier, "index"}, :of | tail]), do: {{:identifier, "index_of"}, tail}

  defp phrase([{:identifier, "distinct"}, {:identifier, "values"} | tail]),
    do: {{:identifier, "distinct_values"}, tail}

  defp phrase([{:identifier, "new"}, {:identifier, "item"} | tail]),
    do: {{:identifier, "new_item"}, tail}

  defp phrase([{:identifier, "start"}, {:identifier, "position"} | tail]),
    do: {{:identifier, "start_position"}, tail}

  defp phrase([{:identifier, "grouping"}, {:identifier, "separator"} | tail]),
    do: {{:identifier, "grouping_separator"}, tail}

  defp phrase([{:identifier, "decimal"}, {:identifier, "separator"} | tail]),
    do: {{:identifier, "decimal_separator"}, tail}

  defp phrase([{:identifier, "time"}, {:identifier, "offset"} | tail]),
    do: {{:identifier, "time offset"}, tail}

  defp phrase([{:identifier, "start"}, {:identifier, "included"} | tail]),
    do: {{:identifier, "start included"}, tail}

  defp phrase([{:identifier, "end"}, {:identifier, "included"} | tail]),
    do: {{:identifier, "end included"}, tail}

  defp phrase([{:identifier, "date"}, :and, {:identifier, "time"} | tail]),
    do: {{:identifier, "date_time"}, tail}

  defp phrase([{:identifier, first}, {:identifier, second} | rest]) do
    {parts, tail} = Enum.split_while(rest, &match?({:identifier, _}, &1))
    words = [first, second | Enum.map(parts, &elem(&1, 1))]
    {{:identifier, Enum.join(words, " ")}, tail}
  end

  defp phrase([head | tail]), do: {head, tail}
end
