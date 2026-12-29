# DMN 1.6 creation and presentation map

[DMN 1.6 §2.2](https://www.omg.org/spec/DMN/1.6/PDF) applies to every
level. This map separates property access, presentation and execution.

## How to create and inspect values

Use [Document.element/3](../../apps/boxic_dmn/lib/boxic/dmn/document.ex)
for elements, ordered attributes and text children. For associations, add
the reference child with its href. Use the same structure at each nesting
level. Read existing values through the public tree fields, change the
tree and call Document.render/1 to validate and serialize the result.
[Document tests](../../apps/boxic_dmn/test/document_test.exs) build a model
with business context and authority associations this way.

[View.html/1](../../apps/boxic_dmn/lib/boxic/dmn/view.ex) accepts the same
tree or XML and displays diagrams and boxed logic. In the map below,
properties refer to the separate Document tree. Use Document.render/1 to
display the complete serialized XML, including non-graphical attributes.
Schema defaults omitted in the XML stay implicit. The editor checks the
packaged 1.6 schema. Semantic validation of the executable subset is a
separate operation.

## Completed documents

[Document.validate/2](../../apps/boxic_dmn/lib/boxic/dmn/document/checks.ex)
accepts XML or trees with explicit namespace-keyed imports. The
[validation tests](../../apps/boxic_dmn/test/document_validation_test.exs)
exercise local and foreign references, target kinds, requirement cycles,
service outputs and boundaries, variable names, type alternatives, BKM
bindings, contexts, relations and table rules. The same document can be
displayed before these checks succeed. The checks skip extension contents
and diagram geometry. They do not prove every expression is well typed.

## Property and presentation coverage

| Specification | Values and associations | Presentation |
| --- | --- | --- |
| Tables 1–2 and §§6.2.1–6 | Decisions, inputs, knowledge, requirements, artifacts and services | [Requirements](../../apps/boxic_dmn/lib/boxic/dmn/view/requirements.ex) generates partial diagrams, requirement arrows and service views. The optional collection marker is omitted throughout. |
| Tables 3–7 | Identifiers, names, descriptions, definitions, language and namespace declarations, imports and element collections | Property tree and document heading. Names appear in shapes unless a diagram label overrides them. |
| Tables 8–10 | Association endpoints, direction, group name, annotation content and format | Directional association, dashed group and text annotation. The tree exposes format and references. |
| Tables 11–14 | Decision variable, logic, requirements, question, answers, owners, organizational units and performance indicators | Decision shape, incoming requirements and named logic box. Business context and references appear in properties. |
| Tables 15–19 | Invocables, parameters, body, service membership, input variables, source and owner | Invocable shapes, boxed function, expanded service with separate output and internal decisions, collapsed references, input and knowledge source shapes. |
| Tables 20–22 | Required decisions, inputs, knowledge and authority | Solid filled, dashed open and dashed circular arrowheads respectively. Direct imports supplied to the view can resolve foreign targets. Missing targets retain the reference. |
| Tables 23–24 | Extensions and extension attributes | Properties where admitted by the schema and XML parser. No vendor semantics are inferred. |
| Tables 25–28 | Unary tests, item definitions, components, collections, constraints, function signatures and information items | Properties, expression cells, parameter names and table domains. |
| Tables 29–31 | Literal text and language, callee, parameter and binding expression | [Logic](../../apps/boxic_dmn/lib/boxic/dmn/view/logic.ex) displays literal cells and invocation grids. Language and type references are in properties. |
| Tables 32–37 | Policy, aggregation, clauses, allowed values, defaults, rules and annotations | Horizontal table with inputs first, output components, annotations, numbered rows, policy symbol, aggregation marker and underlined defaults. |
| §§10.2 and 10.5 | Nested expressions, context variables and result, relations, lists, functions, conditional branches, filters, iterators and quantified expressions | Recursive grids with a name box for the top-level logic. |

## Graphical conventions

- §§6.2.1–6.2.6 and 14.4.7. Each figure is a partial view. A requirement
  whose source cannot be resolved still displays its local target, with an
  ellipsis for hidden requirements. The first diagram’s explicit label text
  overrides local shape names and captions requirement and association edges.
  Prefixed references resolve against namespace declarations in scope.
  Equivalent local references identify one service member.
- §§8.2.1–8.2.2 and 8.2.11–8.2.12. The horizontal grid follows Figure 8-5.
  Allowed values occupy a separate aligned row when present. Double lines
  divide input, output and annotation areas and separate headers from rules.
  The upper-left cell shows the hit policy and optional collect operator.
  Rule numbers start at one. Defaults are underlined.
- §10.2.1. A decision or business knowledge model with logic links from its
  shape to the adjoining name box and expression. A diagram override changes
  the shape label while the logic box retains the artifact name.

## Figure comparisons

Run `MIX_ENV=test mix run --no-start scripts/check_level3_views.exs` from the
repository root with Google Chrome or Chromium installed. Set `CHROME` to
the executable path if needed. The [browser check](../../scripts/check_level3_views.exs)
uses a temporary local test harness. The generated view remains script-free.

| DMN 1.6 figures | Comparison and findings |
| --- | --- |
| 6-6 and 6-7 | Two expanded services show the divider only when an internal decision exists. The invoked service appears separately with its plus marker. The check measures the output and internal shapes on either side of the divider. |
| 8-5 and 8-6 | A horizontal table places the hit indicator above rule numbers. Its domain row aligns with inputs and compound outputs. The browser checks the double separators, annotation boundary and underlined default. |
| 10-1, 10-4, 10-6, 10-16 and 10-17 | A decision links to its adjoining name box. A context result contains a conditional with a nested table as its predicate and a named invocation as its consequent. |
| 10-12, 10-15 and 10-18–19 | Figure comparison identified and corrected the single list dividers, full function kind names and inline filter brackets. Vertical list entries now have double dividers. Function headings show F, J, P or O beside the parameters. The filter places the collection above three cells containing the opening bracket, predicate and closing bracket. |

The browser check passed at 390, 768 and 1280 CSS pixels. It also checks
arrow endpoints, label selection across two diagrams and an import whose
decision ID collides with a local one. A missing import leaves the reference unresolved.
A second, supplied import renders the external decision in its own service
partition with its own label. These checks cover generated layouts.
They do not load remote documents, execute the fixture or compare pixel images.

## Checks and boundaries

[View tests](../../apps/boxic_dmn/test/view_test.exs) check labels, escaping,
connections, membership, table headings, domains, collect symbols, defaults,
logic links and annotations. The
[composition matrix](../../apps/boxic_dmn/test/boxed_matrix_test.exs)
checks 84 nested combinations. The [document check](../../scripts/check_level3_documents.exs)
compares all 160 converted property trees and exercises HTML generation.

Layout is generated using the first diagram's label overrides. Original
geometry and reproduction of multiple authored layouts are
outside this view. The renderer uses the permitted horizontal layout for
all tables, including ones with a different preferred orientation (§8.3.1).
The checks exercise examples of each mechanism. They
do not establish that every valid attribute combination has a correct
visual representation. The mapping is independent of the normalized
[executable writer's limits](../../apps/boxic_dmn/CONSTRUCT_CAPABILITY_LEDGER.md).

## Interpretation of overlapping provisions

- Boxed and textual contexts follow the acyclic dependency order in
  §10.3.2.11.1. A local cycle produces a diagnostic. Recursion through
  the name of a BKM is a separate function call.
- §8.2.11 describes compound output ordering while §10.3.2.10 limits
  OUTPUT ORDER to single outputs. Boxic supports the single-output case
  and treats compound OUTPUT ORDER as an extension. Compound PRIORITY
  compares ranked columns from left to right.
- The [results](README.md) identify two inherited 1.5 time expectations
  that differ under the 1.6 decimal-seconds interpretation.
