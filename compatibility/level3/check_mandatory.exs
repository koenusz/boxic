# Run from the umbrella root with MIX_ENV=test mix run compatibility/level3/check_mandatory.exs
# Each expression is evaluated independently in standard FEEL. Invalid inputs
# must produce a semantic error and null (§7.3.8), not a parse error or a crash.
defmodule Boxic.MandatoryChecks do
  @cases [
    # Table 73, note 1
    {"73", ~S|number("1 000,5", " ", ",")|, Decimal.new("1000.5")},
    {"73", ~S|number("1.2", null, null)|, Decimal.new("1.2")},
    {"73", ~S|number("1_000", "_", ".")|, :error},
    {"73", ~S|number("1:25", null, ":")|, :error},
    {"73", ~S|number("1.25", ".", ".")|, :error},
    # Table 75, note 1, after the conversion in §10.3.2.9.4
    {"75.1", ~S|substring("abc", -3, 3)|, "abc"},
    {"75.1", ~S|substring("abc", 1.5, 2)|, "ab"},
    {"75.1", ~S|substring("abc", 0)|, :error},
    {"75.1", ~S|substring("abc", 4)|, :error},
    {"75.1", ~S|substring("abc", -4)|, :error},
    {"75.1", ~S|substring("abc", 1, 0)|, :error},
    {"75.1", ~S|substring("abc", 1, 5)|, :error},
    {"75.1", ~S|substring("abc", -1, 2)|, :error},
    # Table 75, note 2, XQuery 1.0 and XPath 2.0 Functions and Operators §7.6
    {"75.2", ~S|matches("abc", "[a-z-[aeiou]]")|, true},
    {"75.2", ~S|matches("a", "[a-z-[aeiou]]")|, false},
    {"75.2", ~S|replace("abc", "([a-z])", "$1!")|, "a!b!c!"},
    {"75.2", ~S|split("a;b;;", ";")|, ["a", "b", "", ""]},
    {"75.2", ~S|matches("abc", "(?=a)")|, :error},
    {"75.2", ~S|matches("x", "x", "q")|, :error},
    {"75.2", ~S|replace("abc", "a*", "X")|, :error},
    {"75.2", ~S|replace("abc", "a", "$x")|, :error},
    {"75.2", ~S|split("abc", "a*")|, :error}
  ]

  def run do
    failures =
      for {table, expression, expected} <- @cases,
          observed = evaluate(expression),
          not matches?(observed, expected) do
        IO.puts(
          "Table #{table} #{expression} expected #{inspect(expected)}, got #{inspect(observed)}"
        )

        expression
      end

    IO.puts("#{length(@cases) - length(failures)}/#{length(@cases)} boundary checks passed")
    if failures != [], do: System.halt(1)
  end

  defp evaluate(expression) do
    ref = make_ref()
    report = fn event -> send(self(), {ref, event.severity}) end
    result = Boxic.FEEL.evaluate(expression, %{}, on_diagnostic: report)
    {result, diagnostics(ref)}
  end

  defp diagnostics(ref) do
    receive do
      {^ref, severity} -> [severity | diagnostics(ref)]
    after
      0 -> []
    end
  end

  defp matches?({{:ok, nil}, events}, :error), do: :error in events

  defp matches?({{:ok, %Decimal{} = actual}, []}, %Decimal{} = expected),
    do: Decimal.equal?(actual, expected)

  defp matches?({{:ok, actual}, []}, expected), do: actual === expected
  defp matches?(_, _), do: false
end

Boxic.MandatoryChecks.run()
