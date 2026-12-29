# Boxic DMN

Boxic DMN is a native Elixir loader, validator, and evaluator for Decision
Model and Notation (DMN) 1.5 and 1.6 models. It uses `boxic_feel` for expression
evaluation and does not require a JVM.

## Installation

Use Elixir 1.20.x. Boxic DMN 0.6.0 includes `boxic_feel ~> 0.5.0` as a
dependency and uses OTP's `xmerl` SAX parser. Schema rules compile from the
packaged DMN 1.5 and 1.6 XSDs. No system XML executable is required.

The XML writer supports both versions. DMN 1.6 models can use B-FEEL and direct
business knowledge model evaluation through `Boxic.DMN.evaluate_bkm/3`.

Add `boxic_dmn` to `mix.exs`:

```elixir
def deps do
  [
    {:boxic_dmn, "~> 0.6.0"}
  ]
end
```

## Inspecting expression languages (unreleased)

Use `Boxic.DMN.expression_languages/1` to check a normalized model before
editing or publishing it. The result includes the definitions default and
effective dialect at each expression location. Imported nodes use their
declaring document's default. The keys follow the normalized model and use
zero-based indexes.

```elixir
{:ok, languages} = Boxic.DMN.expression_languages(model)
default = Map.fetch!(languages, :definitions)
overrides = Enum.reject(languages, fn {_location, dialect} -> dialect == default end)
```

For a top-level decision table with ID `"d"` on the decision, the first
rule's first output is keyed by
`{{:decision, "d", :expression}, :rules, 0, :output_entries, 0}`.
A default output uses `{{:decision, "d", :expression}, :outputs, 0, :default_output}`.
Nested locations wrap their parent path. A BKM starts with `{:bkm, id, :expression}`.
The inventory includes normalized type constraints and allowed values.
Unsupported language declarations return errors with their locations.

## Optional host types

With the development version of `boxic_feel`, evaluation accepts
`extensions: [Boxic.Money]` when the separate `boxic_money` package is installed.
The extension applies to expressions and decision-table tests for that call.
The model still determines the dialect. Native values can pass through
untyped variables. Models that use these operations depend on host support.

## Quick start

Load XML explicitly, validate its normalized model, and evaluate a decision:

```elixir
xml = """
<definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/"
  id="example" name="Example" namespace="https://example.com/boxic">
  <inputData id="person" name="name">
    <variable name="name" typeRef="string"/>
  </inputData>
  <decision id="greeting" name="Greeting">
    <informationRequirement><requiredInput href="#person"/></informationRequirement>
    <literalExpression>
      <text>"Hello " + name</text>
    </literalExpression>
  </decision>
</definitions>
"""

with {:ok, model} <- Boxic.DMN.load_xml(xml),
     :ok <- Boxic.DMN.validate(model, for: :evaluation),
     {:ok, greeting} <- Boxic.DMN.evaluate(model, "Greeting", %{"name" => "Ada"}) do
  greeting
end
```

Use `Boxic.DMN.load_file/1` for a filesystem path. It resolves only declared
relative `locationURI` imports below the root model directory. In-memory XML
has no ambient authority; pass an `imports:` map or `resolver:` to
`load_xml/2`. The compatibility `Boxic.DMN.load/1` function accepts either
XML-looking input or a path, but new code should use the explicit functions.

Loading returns `{:ok, %Boxic.DMN.Model{}}` or a documented load error.
Capability validation returns `:ok` or stable `Boxic.DMN.Diagnostic` values:

```elixir
Boxic.DMN.validate(model, for: :evaluation)
Boxic.DMN.validate(model, for: :serialization)
Boxic.DMN.validate(model, for: :authoring)
```

Use `inspect_xml/1` for a best-effort view of older or unsupported documents;
inspection does not grant executable or writable status.

## Edit and export decision tables

In the normalized model, cells with an explicit `expressionLanguage` are
`Boxic.DMN.Model.TableCell` structs carrying `text` and `expression_language`.
Cells that inherit the language remain strings. Editing a cell's text
preserves the declaration through XML export.

`Boxic.DMN.Authoring.DecisionTable` provides immutable, ID-based operations for
the structural edits a decision-table UI commonly performs. For example:

```elixir
alias Boxic.DMN.Authoring.DecisionTable, as: Authoring

with {:ok, model} <- Boxic.DMN.load_xml(xml),
     {:ok, model} <-
       Authoring.put_input_entry(model,
         decision_id: "eligibility",
         rule_id: "adult",
         input_id: "customer_age",
         text: ">= 18"
       ),
     :ok <- Boxic.DMN.validate(model),
     {:ok, written_xml} <- Boxic.DMN.encode_xml(model) do
  written_xml
end
```

Adding, removing, or moving an input or output clause updates the corresponding
entry position in every rule. The caller provides stable IDs; Boxic does not
generate random identifiers. UI-only draft, selection, undo, and persistence
state remains an application concern.

`encode_xml/2` emits deterministic XML in the model’s original DMN version.
To export a standalone 1.5 model as DMN 1.6, use the same target for preflight
and encoding.

```elixir
opts = [target_version: "1.6"]
:ok = Boxic.DMN.validate_serializable(model, opts)
{:ok, xml} = Boxic.DMN.encode_xml(model, opts)
:ok = Boxic.DMN.validate_xml_schema(xml)
```

The optional `target_version` accepts `"1.5"` or `"1.6"`. Downgrades and
version changes on models with imports return `:dmn_version_mismatch`.
Formatting options are shown below.

```elixir
[format: :pretty | :compact, xml_declaration: true | false]
```

The defaults are pretty two-space output with an XML declaration, LF line
endings, and one final newline. `Boxic.DMN.validate_serializable/2` performs the
same preflight checks without producing XML.

The writer preserves model semantics. It rejects older source versions and
models with content the loader could not retain, such as unsupported extensions
or DMNDI. This prevents an edit/export
workflow from silently discarding authored content.

Focused writer performance can be measured without adding work to the ordinary
test suite:

```console
mix run bench/xml_writer_bench.exs
```

The benchmark covers 100, 1,000, and 10,000-rule tables and reports elapsed
time, output size, and process memory.

Maintainers building or publishing this umbrella child as a Hex package must
select the published `boxic_feel` dependency rather than the local sibling:

```console
BOXIC_DMN_HEX_BUILD=true mix hex.build
BOXIC_DMN_HEX_BUILD=true mix hex.publish
```

## Upgrading from 0.5.0

1. Change the DMN version constraint to `~> 0.6.0` and run
   `mix deps.update boxic_dmn`. Keep any direct FEEL dependency at `~> 0.5.0`.
2. Run `Boxic.DMN.validate_xml_schema/1` on your models. Move any
   `itemDefinition` elements after imports and before the first decision
   or input. Some older system validators accepted them out of order.
3. Match schema errors on `:xml_schema_invalid`. Use `details.reason`
   for a short atom such as `:missing_attribute`. Replace consumers of
   `details.validator_output` and remove handling for `:schema_validator_unavailable`.
4. After upgrading all Boxic DMN deployments, remove `xmllint` from
   runtime images if no other software uses it. Boxic 0.5.0 still needs it.

For OTP 27 deployments we recommend a current 27.3 patch. The DMN suite
passed repeatedly on 27.3.4.21. We observed intermittent VM crashes on
the original 27.3 during testing and have not confirmed the cause.

## Evaluation and editing

Use `error_mode: :strict` on `evaluate/4`, `evaluate_bkm/4` or
`evaluate_service/4` to stop on the first semantic error and return
`{:ok, nil}`. The default `:lenient` mode reports errors and continues
with null. Supply `on_diagnostic: fn event -> ... end` to collect
severity, code and operation. The default destination is Logger.
Structural errors such as missing required input still return errors.

Use `Boxic.DMN.Document.read/1` and `render/1` to inspect and edit ordered
DMN 1.6 properties, including metadata outside the executable model.
`Boxic.DMN.XMLData.context/2` converts XML instance data into a FEEL
context using caller-supplied types. Use `Boxic.DMN.XMLData.qualified_context/2`
to keep namespace prefixes even when local names are unique.
`Boxic.DMN.Document.bind_imported_values/2` accepts selected text keyed by
namespace, location, import type, selector language and selector. The
caller resolves external selectors. These APIs do not fetch remote resources.

Call `Boxic.DMN.Document.validate/1` when the model is ready for checks
beyond the schema. Pass related documents explicitly by namespace. Each
value can be a tree or an XML binary. Boxic checks all supplied documents,
including cross-document requirements, without fetching imports.

```elixir
Boxic.DMN.Document.validate(document, imports: %{"urn:rates" => rates_xml})
```

For UNIQUE tables, validation can detect overlaps among unconditional
rows, enumerated values (including Booleans) and supported numeric, date
and string partitions. It also checks for defaults on tables known to cover the full domain. Enumeration stops
at 1,024 combinations or 32,768 work units. Dynamic tests still need execution against actual
inputs.

A successful check returns `:ok`. For semantic errors the result is
`{:error, diagnostics}`. Each diagnostic includes a code, clause and path
starting with the document namespace. Use `load_xml/2` separately to
check whether the executable model can be loaded.

Pass a 1.6 XML binary or edited tree to `Boxic.DMN.View.html/1` for a
standalone page with partial decision requirements diagrams and boxed logic.
Inspect the property tree separately with `Document.read/1`.
Layout is generated. The first diagram
supplies label overrides. To display directly imported elements, pass
`imports: %{"urn:prices" => prices_xml}` to `Boxic.DMN.View.html/2`. Values
can be XML binaries or document trees. The view leaves missing imports
unresolved and never fetches them.

```elixir
{:ok, document} = Boxic.DMN.Document.read(File.read!("decision.dmn"))
{:ok, html} = Boxic.DMN.View.html(document)
File.write!("decision.html", html)
```

## Compatibility

Boxic combines the document editor, view, evaluator and FEEL for
[DMN 1.6 Level 3](CONFORMANCE.md) under the project self-assessment.
Against the vendored official DMN Technology
Compatibility Kit revision `0456e1a2fa5b9c2382cc7380cc6b95f0031e4793`, the
DMN suite passes all 1,501 selected cases. This result covers the DMN suite;
the separate FEEL suite is reported by `boxic_feel`.

The pinned models use DMN 1.5. This count gives no direct evidence for
B-FEEL or 1.6 export. The capability contract explains the scope of each API.

Evaluator results, strict schema loading, imports, and native writer round
trips are recorded as independent evidence. TCK models containing unmodeled
extensions or DMNDI remain explicitly non-writable; they are never silently
converted or presented as complete interchange coverage.

See [CONFORMANCE.md](CONFORMANCE.md) for the public boundary and
[CONSTRUCT_CAPABILITY_LEDGER.md](CONSTRUCT_CAPABILITY_LEDGER.md) for the exact
modeled, executable, writable, and blocked construct surface.

Java external-function integration is intentionally not implemented because
Boxic runs on the BEAM rather than the JVM. Trusted host functions can instead
be exposed through `Boxic.FEEL.ExternalFunctions`.

## External functions and trust

Pass an allowlisted external-function registry when evaluating:

```elixir
Boxic.DMN.evaluate(model, "Price", inputs,
  external_functions: MyApp.DecisionFunctions
)

Boxic.DMN.evaluate_service(model, "Pricing Service", arguments,
  external_functions: MyApp.DecisionFunctions
)
```

Registry entries execute application code in the evaluator process. Construct
registries only from trusted application configuration, never from model
content or untrusted strings. The registry is kept outside ordinary FEEL
context data. Built-ins win collisions unless the host explicitly passes
`external_function_precedence: :registered`. Applications should isolate or
time-limit functions that perform remote or long-running work.

## License

Boxic DMN is licensed under Apache-2.0. The official TCK corpus and local
compatibility artifacts are not included in the Hex package.
