defmodule Boxic.FEEL.Range do
  @moduledoc """
  FEEL range value. A missing lower or upper bound is represented by
  `:unbounded` and projects to null in FEEL. An explicit null endpoint
  remains distinct from an absent bound.
  """

  defstruct [:start, :end, :start_inclusive, :end_inclusive]

  @type t :: %__MODULE__{
          start: term(),
          end: term(),
          start_inclusive: boolean(),
          end_inclusive: boolean()
        }

  @doc false
  def parse_literal(source) do
    # Rules 66–67. Parse just the two literal endpoints, never arbitrary
    # expressions, variable bindings or user-provided functions.
    with {:ok, [left | tokens]} when left in [:lparen, :rbracket, :lbracket] <-
           Boxic.FEEL.Tokenizer.tokens(String.trim(source), %{}),
         {first, [:range_dots | tail]} <- Enum.split_while(tokens, &(&1 != :range_dots)),
         {right, last} when right in [:rparen, :lbracket, :rbracket] <- List.pop_at(tail, -1),
         {:ok, a} <- endpoint(first, left == :lbracket),
         {:ok, b} <- endpoint(last, right == :rbracket),
         true <- ordered?(a, b) do
      {:ok,
       %__MODULE__{
         start: a,
         end: b,
         start_inclusive: left == :lbracket,
         end_inclusive: right == :rbracket
       }}
    else
      _ -> :error
    end
  end

  defp endpoint([], false), do: {:ok, :unbounded}
  defp endpoint([:minus, {:number, n}], _), do: {:ok, Decimal.negate(n)}
  defp endpoint([{t, value}], _) when t in [:string, :number], do: {:ok, value}
  defp endpoint([{:literal, value}], _), do: temporal(value)

  defp endpoint([{:identifier, name}, :lparen, {:string, text}, :rparen], _)
       when name in ["date", "date_time", "time", "duration"] do
    with {:ok, value} <- Boxic.FEEL.Builtins.invoke(name, [text]), do: temporal(value)
  end

  defp endpoint(_, _), do: :error

  defp temporal(value) do
    if Boxic.FEEL.Semantics.kind(value) in [:date, :time, :date_time, :duration],
      do: {:ok, value},
      else: :error
  end

  defp ordered?(:unbounded, :unbounded), do: false
  defp ordered?(:unbounded, _), do: true
  defp ordered?(_, :unbounded), do: true
  defp ordered?(a, b), do: Boxic.FEEL.Semantics.order_test(:lte, a, b) == true
end
