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

  # Guard digits keep range reduction and cancellation around log(1)
  # separate from the final decimal128 rounding.
  @ln10 Decimal.new(
          "2.302585092994045684017991454684364207601101488628772976033327900967572609677",
          max_digits: 76
        )
  @working %Decimal.Context{precision: 76, rounding: :half_even, emax: 20_000, emin: -20_000}

  def log(value), do: rounded(fn -> logarithm(value) end)
  def exp(value), do: rounded(fn -> exponential(value) end)

  def fractional_power(%Decimal{coef: 0}, %Decimal{sign: 1}), do: Decimal.new(0)
  def fractional_power(%Decimal{coef: 0}, _), do: nil
  def fractional_power(%Decimal{sign: -1}, _), do: nil

  def fractional_power(base, exponent) do
    rounded(fn -> base |> logarithm() |> Decimal.mult(exponent) |> exponential() end)
  end

  # Table 76. The sum of finite decimal128 inputs spans at most 12,321
  # decimal places plus carry digits for the number of terms. Retain them
  # until after cancellation and any averaging.
  defp exact_sum(values) do
    Decimal.Context.with(%{@working | precision: 12_350}, fn ->
      Enum.reduce(values, &Decimal.add/2)
    end)
  end

  def sum(values), do: rounded(fn -> exact_sum(values) end)
  def mean(values), do: rounded(fn -> Decimal.div(exact_sum(values), length(values)) end)

  def product(values) do
    # A large positive exponent may cancel an equally large negative one.
    rounded(
      fn -> Enum.reduce(values, &Decimal.mult/2) end,
      %{@working | emin: :infinity, emax: :infinity}
    )
  end

  def stddev(values) do
    rounded(fn ->
      count = length(values)
      mean = Decimal.div(exact_sum(values), count)

      values
      |> Enum.reduce(Decimal.new(0), fn value, total ->
        difference = Decimal.sub(value, mean)
        Decimal.add(total, Decimal.mult(difference, difference))
      end)
      |> Decimal.div(count - 1)
      |> Decimal.sqrt()
    end)
  end

  def rounded(fun), do: rounded(fun, @working)

  defp rounded(fun, context) do
    case Decimal.Context.with(context, fun) do
      nil ->
        nil

      number ->
        case Decimal.apply_context(number) do
          %Decimal{coef: 0} when number.coef != 0 -> nil
          %Decimal{coef: n} = result when is_integer(n) -> result
          _ -> nil
        end
    end
  end

  # Write x = m * 10^k with 1 <= m < 10. Five square roots bring
  # z = (root - 1)/(root + 1) below 0.036. log(m) = 64 * atanh(z).
  defp logarithm(%Decimal{coef: coef, exp: exp} = value) do
    k = exp + byte_size(Integer.to_string(coef)) - 1
    root = Enum.reduce(1..5, %{value | exp: exp - k}, fn _, x -> Decimal.sqrt(x) end)
    z = Decimal.div(Decimal.sub(root, 1), Decimal.add(root, 1))
    square = Decimal.mult(z, z)

    sum =
      Enum.reduce(28..0//-1, Decimal.new(0), fn i, acc ->
        Decimal.add(Decimal.div(1, 2 * i + 1), Decimal.mult(square, acc))
      end)

    Decimal.add(Decimal.mult(k, @ln10), Decimal.mult(64, Decimal.mult(z, sum)))
  end

  # exp(x) = 10^k * exp((x - k * log(10))/64)^64.
  # The residual has magnitude below 0.019. Evaluate the Taylor polynomial
  # from its highest term, then restore the scale by repeated squaring.
  defp exponential(x) do
    if Decimal.compare(Decimal.abs(x), 15_000) != :gt do
      k = x |> Decimal.div(@ln10) |> Decimal.round(0, :half_even) |> Decimal.to_integer()
      r = Decimal.div(Decimal.sub(x, Decimal.mult(k, @ln10)), 64)

      reduced =
        Enum.reduce(34..1//-1, Decimal.new(1), fn i, acc ->
          Decimal.add(1, Decimal.div(Decimal.mult(acc, r), i))
        end)

      result = Enum.reduce(1..6, reduced, fn _, n -> Decimal.mult(n, n) end)
      %{result | exp: result.exp + k}
    end
  end
end
