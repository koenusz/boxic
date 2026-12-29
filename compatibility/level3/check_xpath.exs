defmodule Boxic.XPathCheck do
  def run(path) do
    rows = path |> File.read!() |> :zlib.gunzip() |> String.split("\n", trim: true)

    7496 = length(rows)

    mismatches =
      for row <- rows,
          [op, s, p, flags, r, expected] = String.split(row, "\t"),
          input = Base.decode64!(s),
          pattern = Base.decode64!(p),
          replacement = Base.decode64!(r),
          actual = observe(op, input, pattern, flags, replacement),
          actual != expected do
        {op, pattern, flags, input, replacement, expected, actual}
      end

    IO.puts("#{length(rows) - length(mismatches)}/#{length(rows)} XPath comparisons passed")

    if mismatches != [] do
      mismatches
      |> Enum.frequencies_by(fn {op, p, _, _, _, _, _} -> {op, p} end)
      |> inspect(limit: :infinity)
      |> IO.puts()

      mismatches
      |> Enum.uniq_by(fn {op, p, _, _, _, _, _} -> {op, p} end)
      |> Enum.each(&IO.inspect/1)

      System.halt(1)
    end
  end

  defp observe(op, input, pattern, flags, replacement) do
    args =
      case op do
        "matches" -> [input, pattern, flags]
        "split" -> [input, pattern]
        "replace" -> [input, pattern, replacement, flags]
      end

    case Boxic.FEEL.Builtins.invoke(op, args) do
      {:ok, result} when is_binary(result) ->
        "text:" <> Base.encode64(result)

      {:ok, result} when is_list(result) ->
        "list:" <> Enum.map_join(result, ",", &Base.encode64/1)

      {:ok, bool} when is_boolean(bool) ->
        to_string(bool)

      {:error, %Boxic.FEEL.Error{}} ->
        "error"
    end
  end
end

Boxic.XPathCheck.run(Path.join(__DIR__, "xpath/results.tsv.gz"))
