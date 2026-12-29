defmodule Boxic.FEEL.BuiltinTypes do
  @moduledoc false

  # DMN 1.6 Tables 73–81. Instantiate polymorphic and variadic signatures
  # at the requested argument types. The caller still checks conformance.
  @list {:list, "Any"}
  @strings {:list, "string"}
  @context {:context, %{}}
  @entry {:context, %{"key" => "string", "value" => "Any"}}
  @ordered ~w(number string date time date_time day_time year_month)

  def signatures("date", _),
    do: [
      {["string"], "date"},
      {["date_time"], "date"},
      {["date"], "date"},
      {~w(number number number), "date"}
    ]

  def signatures("time", _),
    do: [
      {["string"], "time"},
      {["date_time"], "time"},
      {["time"], "time"},
      {["date"], "time"},
      {~w(number number number), "time"},
      {~w(number number number day_time), "time"}
    ]

  def signatures("date_time", _),
    do: [
      {["string"], "date_time"}
      | for(d <- ~w(date date_time), z <- [[], ["string"]], do: {[d, "time" | z], "date_time"})
    ]

  def signatures("number", _),
    do: [{["string"], "number"}, {["number"], "number"}, {~w(string string string), "number"}]

  def signatures("string", _), do: [{["Any"], "string"}]
  def signatures("duration", _), do: [{["string"], "Any"}]
  def signatures("range", _), do: [{["string"], {:range, "Any"}}]

  def signatures("years_and_months_duration", _),
    do: for(a <- ~w(date date_time), b <- ~w(date date_time), do: {[a, b], "year_month"})

  def signatures("today", _), do: [{[], "date"}]
  def signatures("now", _), do: [{[], "date_time"}]

  def signatures(name, _) when name in ~w(day_of_year day_of_week month_of_year week_of_year) do
    result = if name in ~w(day_of_year week_of_year), do: "number", else: "string"
    for t <- ~w(date date_time), do: {[t], result}
  end

  def signatures("string_length", _), do: [{["string"], "number"}]
  def signatures(name, _) when name in ~w(upper_case lower_case), do: [{["string"], "string"}]

  def signatures(name, _) when name in ~w(contains starts_with ends_with),
    do: [{~w(string string), "boolean"}]

  def signatures(name, _) when name in ~w(substring_before substring_after),
    do: [{~w(string string), "string"}]

  def signatures("substring", _),
    do: [{~w(string number), "string"}, {~w(string number number), "string"}]

  def signatures("matches", _),
    do: [{~w(string string), "boolean"}, {~w(string string string), "boolean"}]

  def signatures("replace", _),
    do: [{~w(string string string), "string"}, {~w(string string string string), "string"}]

  def signatures("split", _), do: [{~w(string string), @strings}]
  def signatures("string_join", _), do: [{[@strings], "string"}, {[@strings, "string"], "string"}]
  def signatures("not", _), do: [{["boolean"], "boolean"}]
  def signatures("is", _), do: [{~w(Any Any), "boolean"}]

  def signatures(name, _) when name in ~w(sqrt exp log round), do: [{["number"], "number"}]
  def signatures(name, _) when name in ~w(odd even), do: [{["number"], "boolean"}]
  def signatures(name, _) when name in ~w(modulo decimal), do: [{~w(number number), "number"}]

  def signatures(name, _)
      when name in ~w(floor ceiling round_up round_down round_half_up round_half_down),
      do: [{["number"], "number"}, {~w(number number), "number"}]

  def signatures("abs", _), do: for(t <- ~w(number day_time year_month), do: {[t], t})

  def signatures("get_value", _), do: [{[@context, "string"], "Any"}]
  def signatures("get_entries", _), do: [{[@context], {:list, @entry}}]
  def signatures("context", _), do: [{[{:list, @entry}], @context}]

  def signatures("context_put", _),
    do: for(k <- ["string", @strings], do: {[@context, k, "Any"], @context})

  def signatures("context_merge", _), do: [{[{:list, @context}], @context}]

  def signatures("count", _), do: [{[@list], "number"}]
  def signatures("list_contains", _), do: [{[@list, "Any"], "boolean"}]
  def signatures("index_of", _), do: [{[@list, "Any"], {:list, "number"}}]

  def signatures(name, [_ | _] = args)
      when name in ~w(all any sum product mean median stddev mode min max) do
    types =
      cond do
        name in ~w(min max) -> ordered_types()
        name in ~w(all any) -> ["boolean"]
        true -> ["number"]
      end

    for t <- types,
        params <- [[{:list, t}], List.duplicate(t, length(args))],
        do: {params, if(name == "mode", do: {:list, t}, else: t)}
  end

  def signatures(name, [{:list, t} = list | rest])
      when name in ~w(reverse distinct_values flatten sublist remove append insert_before list_replace sort concatenate union) do
    comparator = {:function, [t, t], "boolean"}

    case name do
      "sublist" ->
        [{[list, "number"], list}, {[list, "number", "number"], list}]

      "remove" ->
        [{[list, "number"], list}]

      "sort" ->
        [{[list, comparator], list}]

      "flatten" ->
        [{[list], {:list, leaf(t)}}]

      "append" when rest == [] ->
        []

      "append" ->
        [{[list | rest], {:list, common([t | rest])}}]

      "list_replace" ->
        [
          {[list, comparator, "Any"], replaced(t, rest)},
          {[list, "number", "Any"], replaced(t, rest)}
        ]

      "insert_before" ->
        [{[list, "number", "Any"], replaced(t, rest)}]

      op when op in ~w(concatenate union) ->
        elements = for {:list, element} <- rest, do: element
        [{[list | List.duplicate(@list, length(rest))], {:list, common([t | elements])}}]

      _ ->
        [{[list], list}]
    end
  end

  def signatures("coincides", [_, _]) do
    [
      {~w(boolean boolean), "boolean"}
      | for(t <- @ordered, args <- [[t, t], [{:range, t}, {:range, t}]], do: {args, "boolean"})
    ]
  end

  def signatures(name, [_, _])
      when name in ~w(before after meets met_by overlaps overlaps_before overlaps_after finishes finished_by includes during starts started_by) do
    for t <- ordered_types(),
        range = {:range, t},
        args <- relation_args(name, t, range),
        do: {args, "boolean"}
  end

  def signatures(_, _), do: []

  defp ordered_types do
    if Boxic.FEEL.Semantics.legacy_profile?(), do: ["boolean" | @ordered], else: @ordered
  end

  defp relation_args(name, t, r) when name in ~w(before after),
    do: [[t, t], [r, t], [t, r], [r, r]]

  defp relation_args(name, t, r) when name in ~w(during starts finishes), do: [[t, r], [r, r]]

  defp relation_args(name, t, r) when name in ~w(includes started_by finished_by),
    do: [[r, t], [r, r]]

  defp relation_args(_, _, r), do: [[r, r]]

  defp replaced(t, [_, new]), do: {:list, common([t, new])}
  defp replaced(_, _), do: @list

  defp leaf({:list, t}), do: leaf(t)
  defp leaf(t), do: t

  # A branch or collection retains fields guaranteed by every alternative.
  def common(types), do: Enum.reduce(types, "Null", &join/2)
  defp join(t, t), do: t
  defp join(t, "Null"), do: t
  defp join("Null", t), do: t
  defp join({kind, a}, {kind, b}) when kind in [:list, :range], do: {kind, join(a, b)}

  defp join({:context, a}, {:context, b}) do
    fields = for {key, t} <- a, Map.has_key?(b, key), into: %{}, do: {key, join(t, b[key])}
    {:context, fields}
  end

  defp join(_, _), do: "Any"
end
