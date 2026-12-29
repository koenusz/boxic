# Boxic Money

An optional Boxic extension for native `%Money{}` values from `ex_money`.
The core FEEL and DMN packages have no dependency on this package.
Add `{:boxic_money, "~> 0.1.0"}` to your dependencies. This installs
`boxic_feel ~> 0.5.1` and `ex_money ~> 6.3`. For decision tables, also
add `{:boxic_dmn, "~> 0.6.1"}`.

## Evaluation

Enable Money for each call that uses it. You can combine this option with
`external_functions:`, diagnostics and either dialect.

```elixir
opts = [extensions: [Boxic.Money]]
invoice = %{"total" => Money.new(:USD, "63.20")}
context = %{"invoice" => invoice}

{:ok, total} = Boxic.FEEL.evaluate("invoice.total * 1.21", context, opts)
{:ok, %{"currency" => "USD", "amount" => "76.4720"}} = Boxic.Money.dump(total)

{:ok, true} = Boxic.FEEL.evaluate_unary_test(~S|> money("USD", 50)|, total, %{}, opts)
```

For DMN, pass the same options to `Boxic.DMN.evaluate(model, "Result", context, opts)`.
Use an untyped input or output for a native value. DMN selects its dialect
from the model. The extension adds no portable XML type. Other engines
need equivalent host support to execute expressions using this extension.

| FEEL | Result |
| --- | --- |
| `money("USD", 12.30)` | Native Money value |
| `money("USD", "12.30")` | Same value from a decimal string |
| `money({currency: "USD", amount: "12.30"})` | Same value from a context |
| `total.amount` and `total.currency` | Number and uppercase currency code |
| `total instance of money` | Boolean |
| `total + tax`, `total - discount`, `-total` | Same-currency arithmetic |
| `total * 2`, `2 * total`, `total / 2` | Money scaled by a number |
| `total >= limit`, `total = limit` | Decimal comparisons within one currency |

Boxic uses FEEL's 34-digit decimal arithmetic. Choose currency rounding
explicitly in the host when required. Mixed currencies are incomparable.
Invalid arithmetic, including a currency mismatch or division by zero,
reports a diagnostic and yields null in both dialects. Use `error_mode: :strict`
to stop evaluation at the first error. No currency conversion is performed.
For applications that do not use exchange rates, `ex_money` 6.3 allows
`config :ex_money, auto_start_exchange_rate_service: false`.

## Portable values and editor integration

Use `Boxic.Money.cast/1` on input and `Boxic.Money.dump/1` on output.
Portable values use exactly two string keys, an uppercase three-letter
currency code and a plain decimal amount string. Cast also accepts a Decimal
amount. Ordinary contexts retain their usual FEEL semantics. For a portable
input called `amount`, write `money(amount) * 2` to preserve the currency.

Editors can infer the receiver type and offer its properties without
evaluating the expression.

```elixir
{:ok, type} = Boxic.FEEL.infer_scalar("invoice.total * 2", context, opts)
{:ok, ["currency"]} = Boxic.FEEL.Extension.completions([Boxic.Money], type, "cu")
{:ok, catalog} = Boxic.FEEL.Extension.catalog([Boxic.Money])
%{"amount" => "number", "currency" => "string"} = catalog[type].properties
```

The catalog also supplies constructor signatures and binary arithmetic
operand types. Only enable modules supplied by trusted application code.
