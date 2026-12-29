defmodule Boxic.Money do
  @moduledoc """
  Optional FEEL extension backed by `ex_money`. Enable with
  `extensions: [Boxic.Money]` when evaluating FEEL or DMN.

  The `money(currency, amount)` constructor accepts a currency code and a
  FEEL number or decimal string. `money(context)` accepts the portable form
  produced by `dump/1`. Amounts retain decimal precision with no implicit
  minor-unit rounding or currency conversion.
  """
  @behaviour Boxic.FEEL.Extension

  @impl true
  def definition do
    %{
      name: "money",
      struct: Money,
      properties: %{"currency" => "string", "amount" => "number"},
      signatures: [["string", "number"], ["string", "string"], ["context"]],
      operators: [
        {:plus, "money", "money"},
        {:minus, "money", "money"},
        {:mul, "money", "number"},
        {:mul, "number", "money"},
        {:div, "money", "number"}
      ]
    }
  end

  @doc "Validates an ex_money struct or converts a portable money context."
  @spec cast(term()) :: {:ok, Money.t()} | {:error, atom()}
  def cast(%Money{currency: currency, amount: amount} = value) when is_atom(currency) do
    with {:ok, _} <- new(Atom.to_string(currency), amount), do: {:ok, value}
  end

  def cast(%{"currency" => code, "amount" => amount} = value) when map_size(value) == 2,
    do: new(code, amount)

  def cast(_), do: {:error, :invalid_money}

  @doc "Converts money into a string-keyed FEEL context with a plain decimal string."
  @spec dump(term()) :: {:ok, %{String.t() => String.t()}} | {:error, atom()}
  def dump(value) do
    with {:ok, money} <- cast(value) do
      {:ok,
       %{
         "currency" => Atom.to_string(money.currency),
         "amount" => Decimal.to_string(money.amount, :normal)
       }}
    end
  end

  @impl true
  def construct([value]), do: cast(value)
  def construct([code, amount]), do: new(code, amount)
  def construct(_), do: {:error, :arity_error}

  defp new(code, text) when is_binary(text) do
    with true <- Regex.match?(~r/\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?\z/, text),
         {%Decimal{} = amount, ""} <- Decimal.parse(text) do
      new(code, amount)
    else
      _ -> {:error, :invalid_amount}
    end
  end

  defp new(code, %Decimal{coef: coef, exp: exp} = amount)
       when is_integer(coef) and exp in -6176..6144 do
    with true <- is_binary(code) and Regex.match?(~r/\A[A-Z]{3}\z/, code),
         %Money{currency: currency} = money when is_atom(currency) <- Money.new(code, amount) do
      {:ok, money}
    else
      _ -> {:error, :invalid_currency}
    end
  end

  defp new(_, _), do: {:error, :invalid_amount}

  @impl true
  def property(money, "currency"), do: Atom.to_string(money.currency)
  def property(money, "amount"), do: money.amount
  def property(_, _), do: nil

  @impl true
  def compare(%Money{currency: c} = a, %Money{currency: c} = b), do: Money.compare(a, b)
  def compare(_, _), do: :not_comparable

  @impl true
  def arithmetic(op, left, right) do
    case operate(op, left, right) do
      {:ok, %Money{} = money} -> cast(money)
      error -> error
    end
  rescue
    Decimal.Error -> {:error, :invalid_amount}
  end

  defp operate(:negate, %Money{} = a, nil), do: Money.negate(a)
  defp operate(:plus, %Money{currency: c} = a, %Money{currency: c} = b), do: Money.add(a, b)
  defp operate(:minus, %Money{currency: c} = a, %Money{currency: c} = b), do: Money.sub(a, b)

  defp operate(op, %Money{}, %Money{}) when op in [:plus, :minus],
    do: {:error, :currency_mismatch}

  defp operate(:mul, %Money{} = a, %Decimal{} = b), do: Money.mult(a, b)
  defp operate(:mul, %Decimal{} = a, %Money{} = b), do: Money.mult(b, a)
  defp operate(:div, %Money{}, %Decimal{coef: 0}), do: {:error, :division_by_zero}
  defp operate(:div, %Money{} = a, %Decimal{} = b), do: Money.div(a, b)
  defp operate(_, _, _), do: {:error, :type_error}
end
