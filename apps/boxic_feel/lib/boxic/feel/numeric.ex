defmodule Boxic.FEEL.Numeric do
  @moduledoc false

  # §10.3.2.3.1 applies independently of the caller's Decimal settings.
  def run(fun),
    do: Decimal.Context.with(%Decimal.Context{precision: 34, rounding: :half_even}, fun)

  # Decimal's symmetric parse limit excludes the smallest subnormal values.
  # Check the upper adjusted exponent separately, including coefficient digits.
  def parse(text) do
    case Decimal.parse(text, max_exponent: 6176) do
      {%Decimal{coef: coef, exp: exp} = n, ""} when is_integer(coef) and exp >= -6176 ->
        if exp + byte_size(Integer.to_string(coef)) <= 6145, do: {:ok, n}, else: :error

      _ ->
        :error
    end
  end
end
