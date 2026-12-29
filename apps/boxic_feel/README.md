# Boxic FEEL

Boxic FEEL is a native Elixir parser and evaluator for the Friendly Enough
Expression Language defined by DMN. It can be used independently of
`boxic_dmn`.

## Installation

Add `boxic_feel` to `mix.exs`:

```elixir
def deps do
  [
    {:boxic_feel, "~> 0.5.0"}
  ]
end
```

## Quick start

```elixir
context = %{
  "price" => Decimal.new("12.50"),
  "quantity" => Decimal.new("2")
}

{:ok, total} = Boxic.FEEL.evaluate("price * quantity", context)
```

`Boxic.FEEL.parse/1` returns the public AST without evaluating it.
`Boxic.FEEL.evaluate_ast/2` evaluates a previously parsed AST, and
`Boxic.FEEL.evaluate_unary_test/3` evaluates a DMN unary test against a value.
These parsing and evaluation functions return `{:ok, value}` or
`{:error, %Boxic.FEEL.Error{}}`.

Use `Boxic.FEEL.parse_unary_tests(source, context)` to validate an entire
decision-table input cell without calling functions. The optional context
supplies in-scope names. Successful results contain `:wildcard` for `-`,
`{:positive, tests}` for a list of alternatives, or `{:negative, tests}`
for `not(...)`. Each test is an AST. Commas inside strings and function
calls stay inside the test.

## Editor APIs (unreleased)

Use `Boxic.FEEL.analyze/3` when bindings are type declarations. For example,
the following expression projects a numeric field across a list.

```elixir
{:ok, analysis} =
  Boxic.FEEL.analyze("sum(orders.total)", %{"orders" => "list<context<total: number>>"},
    dialect: :b_feel
  )

%{type: "number", diagnostics: [], references: refs} = analysis
[["orders", "total"]] = refs.inputs
[["sum"]] = refs.functions
```

Type declarations use FEEL syntax. The result uses scalar names such as
`"number"`, `"date_time"`, `"day_time"` and `"year_month"`, and structural
tuples such as `{:list, "number"}` and `{:context, fields}`. An unresolved
type is `:unknown`. The analyzer inspects declarations, overloads and
expression structure without running registered functions or reading the
clock. Pass a prebuilt `Boxic.FEEL.ExternalFunctions` registry for host
signatures. Syntax failures and invalid declarations return error tuples.
Static diagnostics carry a code and subject. They are advisory and cannot
predict value-dependent failures such as division by zero.

`Boxic.FEEL.functions/0` lists the standard functions in display order.
Use `name` for FEEL source and `id` to match parsed identifiers. Each
overload has `parameters` with name, type, optional and variadic flags,
and a `result` type. Optional tails also appear as shorter overloads.
The number constructor accepts either one argument or all three.

`Boxic.FEEL.references/2` and `references_ast/2` work with sample contexts.
They group distinct paths by inputs, function calls, locally bound names
and unresolved filter fields. For example, in `orders[paid].total`, an
undeclared `paid` may come from the row. The filter produces a computed
value, so the input path ends at `orders`. A row can also shadow a known
outer name. Static references include branches that may never run.

To detect missing inputs at runtime, pass `missing_input: :report` and an
`on_diagnostic:` callback. Only evaluated missing names emit the redacted
`:missing_input` event. Explicit null values and skipped branches do not.
The default is `:ignore`. Strict mode stops on the first error.

### Transforming a context

DMN 1.6 section 10.3.2.11.1 puts all sibling entries in scope, including
later declarations. In `{currency: amount.currency, amount: ...}`, the
currency reads the local result. Boxic allows the initializer of `amount`
to read an outer binding of its own name. To keep the input available to
both entries, capture it under a distinct parameter.

```feel
(function(source) {
  currency: source.currency,
  amount: string(number(source.amount) * 2)
})(amount)
```

With the optional Money extension, `money(amount) * 2` returns the native
value and `Boxic.Money.dump/1` converts it back to a portable context.

## Optional host types

Use `extensions: [MyExtension]` to enable a trusted `Boxic.FEEL.Extension`
module for one evaluation. Editors can use `Boxic.FEEL.infer_scalar/3` with
a sample context and `Boxic.FEEL.Extension.catalog/1` to suggest properties.
The separate `boxic_money` package adds native `ex_money` values.

## 0.5.0 evaluation changes

When a variable name could be an expression, `parse(source, context)`
uses the longest name in scope. For example, with `"a-b"` in scope,
`a - b` reads that variable. Write `(a)-(b)` to request subtraction.
Reuse the resulting AST only with compatible names.

Semantic errors now produce a diagnostic and null in FEEL. Lenient mode
continues evaluation. Strict mode stops at the first semantic error.
Syntax and host integration errors retain error tuples. B-FEEL recovery
can emit a warning and continue in either mode.

```elixir
Boxic.FEEL.evaluate("[1 / 0, 3]", %{},
  error_mode: :strict,
  on_diagnostic: fn event -> IO.inspect(event) end
)
# Returns {:ok, nil} after reporting division by zero.
```

Without a callback, events go to Logger. Version 0.5.0 also corrects named list calls.

A one-sided range string uses an open delimiter at its missing end.
The Elixir struct stores that bound as `:unbounded`. Reading the missing
bound in FEEL returns null.

```elixir
{:ok, true} = Boxic.FEEL.evaluate(~s|2 in range("[2..)")|)
{:ok, nil} = Boxic.FEEL.evaluate(~s|range("[2..)").end|)
```

Type tests inspect the signatures of built-ins and infer results from
function bodies without running those bodies. Results that depend on
runtime values or opaque host callbacks may be unknown during inspection.

## Compatibility

Against the vendored official DMN Technology Compatibility Kit revision
`0456e1a2fa5b9c2382cc7380cc6b95f0031e4793`, Boxic passes 2,042 of the 2,060
selected FEEL cases. The remaining 18 are Java external-function integration
cases and are reported explicitly as unsupported. Compatibility on the
supported scope is 100%.

The pin uses DMN 1.5 models and contains no B-FEEL declarations.
Both `sum(list: [10,5])` and `sum([10,5])` return 15 in FEEL and B-FEEL.

## Elixir external functions

Trusted application code can expose an allowlisted set of Elixir functions to
FEEL. Model text receives callable names only: it cannot construct module names,
atoms, or arbitrary MFA tuples.

This is Boxic's platform-native replacement for DMN Java external functions.
Both mechanisms let decisions call trusted host-language code, but the Elixir
registry targets the BEAM rather than JVM classes and reflection. The official
Java-specific TCK group remains unsupported because an Elixir call is not Java
interoperability.

### Define host functions

External functions are ordinary public Elixir functions. For example:

```elixir
defmodule MyApp.Pricing do
  def maximum(left, right), do: max(left, right)

  # A variadic FEEL tail arrives as a list in the final Elixir argument.
  def join(first, rest), do: Enum.join([first | rest], " ")
end
```

### Create an allowlisted registry

Define a registry with the compile-time DSL:

```elixir
defmodule MyApp.DecisionFunctions do
  use Boxic.FEEL.ExternalFunctions

  external "maximum", {MyApp.Pricing, :maximum},
    parameters: [:integer, :integer],
    returns: :number

  external "joinWords", {MyApp.Pricing, :join},
    parameters: [:string, {:varargs, :string}],
    returns: :string
end
```

Only functions present in this registry are exposed. The DMN model never
receives `{module, function}` values and cannot turn strings into modules or
atoms.

### Boundary types

The `parameters` and `returns` options control conversion at the trusted host
boundary:

| Type | FEEL side | Elixir side |
| ---- | --------- | ----------- |
| `:feel` | Any supported FEEL value | Unchanged Boxic value |
| `:number` | Number | `Decimal` |
| `:integer` | Integral number | Integer; returned integers become `Decimal` |
| `:float` | Number | Float; returned floats become `Decimal` |
| `:string` | String | UTF-8 binary |
| `:char` | One-codepoint string | Unicode codepoint integer |
| `:boolean` | Boolean | Boolean |

An empty `parameters` list performs no argument conversion or arity check. A
final `{:varargs, type}` accepts any additional FEEL arguments, converts them,
and passes them as a list in the final Elixir argument.

### Call from FEEL

Supply the registry through the evaluator environment:

```elixir
opts = [external_functions: MyApp.DecisionFunctions]

{:ok, maximum} = Boxic.FEEL.evaluate("maximum(123, 456)", %{}, opts)
{:ok, "foo bar baz"} =
  Boxic.FEEL.evaluate(~S|joinWords("foo", "bar", "baz")|, %{}, opts)
```

The registry is not merged into ordinary FEEL input data. Built-ins take
precedence by default. Applications that deliberately replace a built-in for a
particular trusted evaluation must pass
`external_function_precedence: :registered`.

### Call from DMN

The DMN literal expression calls the registered name normally:

```xml
<decision id="price" name="Price">
  <literalExpression>
    <text>maximum(requested price, price ceiling)</text>
  </literalExpression>
</decision>
```

Supply the registry separately when evaluating the trusted model. The registry
is host configuration and is not encoded in DMN XML:

```elixir
Boxic.DMN.evaluate(model, "Price", inputs,
  external_functions: MyApp.DecisionFunctions
)

Boxic.DMN.evaluate_service(model, "Pricing Service", arguments,
  external_functions: MyApp.DecisionFunctions
)
```

The registry module or an `Boxic.FEEL.ExternalFunctions` registry value may be
passed through `:external_functions`.

### Errors and trust boundary

Invalid arity, argument conversion failures, invalid return values, and
exceptions raised by host code become structured `Boxic.FEEL.Error` values.
External functions execute in the evaluator process, so application code should
keep them deterministic and fast and should add its own timeout or isolation
when calling remote services.

Do not construct registry entries from model content or untrusted strings. The
registry must remain trusted application configuration; this is what prevents
the feature from becoming arbitrary BEAM code execution.

This replacement is a Boxic Elixir extension, not an implementation of
DMN's Java external-function binding. The official Java-specific TCK group is
therefore still selected and explicitly reported as unsupported.

## B-FEEL

Pass `dialect: :b_feel` to select the DMN 1.6 business-friendly dialect for
a single evaluation. For example, `Boxic.FEEL.evaluate("sum([])", %{}, dialect: :b_feel)`
returns a decimal zero. The default dialect returns `nil` for this expression.

## License

Boxic FEEL is licensed under Apache-2.0. The official TCK corpus and local
compatibility artifacts are not included in the Hex package.
