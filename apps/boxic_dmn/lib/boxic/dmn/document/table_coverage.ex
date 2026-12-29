defmodule Boxic.DMN.Document.TableCoverage do
  @moduledoc false

  alias Boxic.DMN.Compatibility
  alias Boxic.FEEL
  import Boxic.DMN.XML.Nodes

  @max_cells 1024
  # Bound repeated parsing independently of the Cartesian product. Charge
  # one unit per 64 bytes per comparison, even for an empty or skipped test.
  @max_work 32_768

  # Table 46 makes a dash cover the declared domain. Without a domain,
  # null can still take the default. Do not execute arbitrary model expressions.
  def analyze(inputs, rules, language) do
    width = length(inputs)

    rows =
      for rule <- rules,
          entries = all(rule, "inputEntry"),
          length(entries) == width,
          do: Enum.map(entries, &entry(&1, language))

    universal = Enum.count(rows, &Enum.all?(&1, fn entry -> entry == :any end))
    complete = universal > 0 and Enum.all?(inputs, &covered_input?(&1, language))

    {covered, overlap} = partitions(inputs, rows, language)
    {complete or covered, (complete and universal > 1) or overlap}
  end

  defp covered_input?(input, language) do
    case one(input, "inputValues") do
      nil ->
        expr = one(input, "inputExpression")

        dialect(expr, language) != nil and
          match?({:ok, {:literal, value}} when not is_nil(value), FEEL.parse(text(expr)))

      domain ->
        entry(domain, language) != :unknown
    end
  end

  defp dialect(node, language) do
    case Compatibility.expression_language(:dmn_1_6, language, attr(node, "expressionLanguage")) do
      {:ok, uri} -> if uri == FEEL.BFEEL.language(), do: :b_feel, else: :feel
      _ -> nil
    end
  end

  # The same entry parser as the evaluator handles separators, negation and
  # alternate range brackets. Only comparisons with literal operands qualify.
  defp entry(nil, _), do: :unknown

  defp entry(node, language) do
    source = String.trim(text(node))

    with dialect when not is_nil(dialect) <- dialect(node, language),
         {:ok, tokens} <- FEEL.Tokenizer.tokens(source, %{}),
         {:ok, {kind, tests}} <- FEEL.Parser.parse_entry(tokens),
         values = Enum.map(tests, &bounds/1),
         false <- Enum.any?(values, &(&1 == :unknown)) do
      %{source: source, dialect: dialect, kind: kind, bounds: values}
    else
      {:ok, :wildcard} -> :any
      _ -> :unknown
    end
  end

  defp bounds({:range, _, _, low, high}) do
    with {:ok, a} <- literal(low), {:ok, b} <- literal(high), do: {:range, [a, b]}
  end

  defp bounds({:unary_test, op, ast}) do
    with {:ok, value} <- literal(ast), do: {op, [value]}
  end

  defp bounds(ast), do: bounds({:unary_test, :eq, ast})
  defp literal({:literal, value}), do: {:ok, value}
  defp literal({:unary, :negate, {:literal, %Decimal{} = n}}), do: {:ok, Decimal.negate(n)}
  defp literal(_), do: :unknown

  defp partitions([], rows, _), do: {rows != [], length(rows) > 1}
  defp partitions(_, [], _), do: {false, false}

  defp partitions(inputs, rows, language) do
    domains = Enum.map(inputs, &entry(one(&1, "inputValues"), language))
    columns = Enum.zip_with(rows, & &1)

    Enum.zip(domains, columns)
    |> Enum.reduce_while({1, @max_work, []}, fn {domain, column}, {size, budget, acc} ->
      values = representatives(domain, column)
      cost = length(values) * Enum.reduce(column, work(domain), &(work(&1) + &2))

      if values == [] or size * length(values) > @max_cells or cost > budget do
        {:halt, :unknown}
      else
        allowed =
          if literals?(domain), do: values, else: Enum.filter(values, &matches?(domain, &1))

        hits =
          for value <- allowed do
            for {test, index} <- Enum.with_index(column),
                matches?(test, value),
                into: MapSet.new(),
                do: index
          end

        if hits == [],
          do: {:halt, :unknown},
          else: {:cont, {size * length(hits), budget - cost, [hits | acc]}}
      end
    end)
    |> case do
      :unknown ->
        {false, false}

      {_, _, [initial | rest]} ->
        results =
          Enum.reduce(rest, initial, fn column, states ->
            for a <- states, b <- column, do: MapSet.intersection(a, b)
          end)

        {Enum.all?(results, &(MapSet.size(&1) > 0)), Enum.any?(results, &(MapSet.size(&1) > 1))}
    end
  end

  defp work(%{source: source}), do: 1 + div(byte_size(source), 64)
  defp work(_), do: 1

  defp matches?(:any, _), do: true
  defp matches?(:unknown, _), do: false

  defp matches?(entry, value) do
    FEEL.evaluate_unary_test(entry.source, value, %{}, dialect: entry.dialect) == {:ok, true}
  end

  defp literals?(%{bounds: bounds}), do: Enum.all?(bounds, &match?({:eq, [_]}, &1))

  defp representatives(%{kind: :positive, bounds: bounds} = domain, column) do
    cond do
      literals?(domain) ->
        for {:eq, [v]} <- bounds, do: v

      Enum.any?(bounds, fn {op, _} -> op == :neq end) ->
        []

      true ->
        domain_types = for {_, values} <- bounds, value <- values, do: ordered_type(value)

        case Enum.uniq(domain_types) do
          [type] when not is_nil(type) ->
            points =
              for %{bounds: tests} <- [domain | column],
                  {_, values} <- tests,
                  value <- values,
                  ordered_type(value) == type,
                  do: value

            if length(points) <= @max_work, do: cells(type, Enum.uniq(points)), else: []

          _ ->
            []
        end
    end
  end

  defp representatives(_, _), do: []

  defp ordered_type(%Decimal{}), do: :number
  defp ordered_type(%Date{}), do: :date
  defp ordered_type(value) when is_binary(value), do: :string
  defp ordered_type(_), do: nil

  # For a discrete order, its minimum and each boundary and successor
  # witness every nonempty cell, including gaps only one day wide.
  defp cells(:date, points) do
    successors =
      for day <- points,
          Date.compare(day, Date.new!(999_999_999, 12, 31)) == :lt,
          do: Date.add(day, 1)

    Enum.uniq([Date.new!(-999_999_999, 1, 1) | points ++ successors])
  end

  # Table 55 pads shorter strings with NUL for ordering, but equality
  # distinguishes trailing NULs. Sample every literal, an unlisted tied
  # string and a point strictly between successive ordering boundaries.
  defp cells(:string, points) do
    boundaries = ["" | points]
    width = boundaries |> Enum.map(&byte_size/1) |> Enum.max()

    if (width + 2) * length(boundaries) <= @max_work do
      extra =
        for point <- boundaries, suffix <- [0, 1] do
          padding = :binary.copy(<<0>>, width - byte_size(point))
          point <> padding <> <<suffix>>
        end

      Enum.uniq(boundaries ++ extra)
    else
      []
    end
  end

  # A literal comparison is constant on each open interval between endpoints.
  # Check the endpoints independently for strict/inclusive edges. If decimal
  # rounding erases a gap, abandon the proof instead of asserting coverage.
  defp cells(:number, points) do
    if Enum.all?(points, &(&1.exp in -1000..1000)) do
      FEEL.Numeric.run(fn ->
        sorted = Enum.sort(points, Decimal) |> Enum.dedup_by(&Decimal.normalize/1)
        low = hd(sorted)
        high = List.last(sorted)
        first = Decimal.sub(low, Decimal.max(1, Decimal.abs(low)))
        last = Decimal.add(high, Decimal.max(1, Decimal.abs(high)))

        mids =
          for [a, b] <- Enum.chunk_every(sorted, 2, 1, :discard), Decimal.lt?(a, b) do
            mid = Decimal.div(Decimal.add(a, b), 2)
            if Decimal.lt?(a, mid) and Decimal.lt?(mid, b), do: mid
          end

        if nil in mids, do: [], else: [first, last | sorted ++ mids]
      end)
    else
      []
    end
  end
end
