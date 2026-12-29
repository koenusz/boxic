# DMN 1.6 Level 3 mandatory requirements

**Level 3 · project self-assessment · 2026-12-29** — See the
[reassessment of `98a5a7d`](reassessment.md). The earlier assessment of
`d03588e` remains withdrawn following review of `ea75037`.

## Review regressions

The [targeted review](check_review.exs) found 35 failed checks in 43 examples including controls.
All 43 passed on `64d8fc6`. Several share a cause. The count includes
validator behavior and a separate B-FEEL check. The following tests preserve
the cases and expand their coverage.

| Finding | Fix and evidence |
| --- | --- |
| D1 and host input | [Decision binding](../../apps/boxic_dmn/test/decision_binding_test.exs) separates scoped decision results from XML IDs and caller fields. [Services](../../apps/boxic_dmn/test/service_scope_test.exs) seed declared input decisions. Only the 1.5 profile accepts a precomputed imported decision under its namespace, as exercised by 1162. Missing required host components yield null with or without a type ID. |
| D2, D3 and B1 | [Boxed scope](../../apps/boxic_dmn/test/boxed_scope_test.exs) checks row dependencies in both directions, cycles, field shadowing, null predicates and per-cell language overrides through editing and serialization. |
| F1–4 | [Filter and arithmetic tests](../../apps/boxic_feel/test/filter_and_arithmetic_test.exs) count predicate calls, check strict diagnostics, divide duration magnitudes directly and exercise fractional seconds across daylight saving time, year limits and timezone bounds. |
| F5–9 | [FEEL regression tests](../../apps/boxic_feel/test/level_three_regression_test.exs) exercise Tables 55, 60, 64, 76 and 77. They cover Boolean ordering, NUL padding, missing named parameters, higher-order calls, underflow and large remainders. |
| X1 | [Date strings](../../apps/boxic_feel/test/date_string_test.exs) and [XML data](../../apps/boxic_dmn/test/xml_data_test.exs) share calendar parsing for extended years and valid XML Schema timezone suffixes. |
| V1–3 | [Completed documents](../../apps/boxic_dmn/test/document_validation_test.exs) check annotations, references and type names. [Views](../../apps/boxic_dmn/test/view_test.exs) accept legal XML prefixes. The [browser check](../../scripts/check_level3_views.exs) compares displayed whitespace in the input heading and rules. |

## Scope and evidence

[OMG DMN 1.6 §§2.1–2.2, pp. 1–2](https://www.omg.org/spec/DMN/1.6/PDF)
requires **all applicable provisions of §§6, 7, 8 and 10**, including
semantic rules expressed by tables and grammar productions. A search
for SHALL alone misses rules. The PDF used here has SHA-256
`995743c39d3efee13375d837f3ddff815b72bba0534343a7c9186fb0298c00d0`.

Each row points from the [release audit](../audit-1.6/register.tsv) to a
specific test or [archived probe](probes.tsv) in the Level 3 work. A test
demonstrates the indicated behavior for its inputs. This is a review
index, not a normative test count. The [run record](README.md) identifies
the revisions tested, derived 1.6 inputs and comparison allowances.
Use the FEEL rows of the probe archive for Level 3.

- §9 is a subset of FEEL. [S-FEEL grammar tests](../../apps/boxic_feel/test/simple_grammar_test.exs)
  cover rules 1–38 as additional controls for R26–28.
- R51–64 concern §11 B-FEEL. Java, PMML and ONNX function kinds (R70)
  are optional under §2.1. Their 18 unsupported Java results in each
  upstream report are outside the mandatory FEEL function set.
- R65–69 cover interchange and diagram interchange. Preserving authored
  geometry belongs to a different claim. The package now generates diagrams,
  so **§2.2.1 applies** even though R05 originally marked it inapplicable.
- R71–76 concern host extensions and evidence integrity. A TCK result,
  including an expected-error pass, does not certify the cause of the
  diagnostic or the full semantics of a construct.

## Model, notation and evaluation

| Audit rows | Obligation | Concrete witness and limit |
| --- | --- | --- |
| R01–03 | §2.1, all applicable points | Assess the union of the rows below. No aggregate pass threshold appears in §2.1. |
| R04–05, R13 | §§2.2.1, 2.2.3, 6.2–6.3, Tables 1–24 | [Property map](properties.md), [document creation](../../apps/boxic_dmn/test/document_test.exs) and [view tests](../../apps/boxic_dmn/test/view_test.exs) cover names, business associations, arrows, membership and labels. Check rendered geometry separately from XML access. |
| R06–12 | §§2.2.2, 6.3.3, 6.3.7–13, requirements and scope | [Namespace and cycle tests](../../apps/boxic_dmn/test/level_three_test.exs) distinguish local and named imports, preserve empty-prefix precedence, and reject cyclic decision, service and BKM requirements. A cycle of imports alone need not create a requirement cycle. |
| R13, R19 | §§6.3, 7.3.1–7, completed models | [Completed document tests](../../apps/boxic_dmn/test/document_validation_test.exs) check authority targets, missing variables, type alternatives, declared BKM requirements and exact boxed binding sets. [Function items](../../apps/boxic_dmn/test/function_item_test.exs) preserve structured parameter declarations. |
| R14–15 | §§7.3.3–4, 10.3.2.9.4 | [Constraint tests](../../apps/boxic_dmn/test/level_three_test.exs) distinguish whole-list constraints and element domains. [Binding tests](../../apps/boxic_dmn/test/dmn_16_test.exs) cover singleton conversion, UTC midnight and null on incompatible results. |
| R16–18, R43 | §§7.3.5, 7.3.8, 10.3.2.16 | [Language overrides](../../apps/boxic_dmn/test/dmn_16_test.exs), [dependency errors](../../apps/boxic_dmn/test/level_three_test.exs) and [FEEL diagnostics](../../apps/boxic_feel/test/diagnostics_test.exs) check inherited language, lenient continuation, strict termination and diagnostics. |
| R19, R49 | §§7.2, 10.2.1, 10.5, boxed logic | [Nesting matrix](../../apps/boxic_dmn/test/boxed_matrix_test.exs) exercises 12 expressions in seven enclosing positions, including a function-valued callee. Check the [logic renderer](../../apps/boxic_dmn/lib/boxic/dmn/view/logic.ex) against the diagrams as well as the returned values. |
| R20–22, R25 | §§8.2.11, 10.3.2.10, matching and selection | [Policy tests](../../apps/boxic_dmn/test/hit_policy_equality_test.exs), [FIRST](../../apps/boxic_dmn/test/level_three_test.exs), [UNIQUE and extrema](../../apps/boxic_dmn/test/dmn_16_test.exs) and probes H cover conflict, priority, order and aggregation. FIRST selects the earliest hit before evaluating its output. |
| R23–24, R77 | §§8.2.4–6, 8.2.12, 8.3.2–3, 10.3.2.10 | [Defaults and domains](../../apps/boxic_dmn/test/dmn_16_test.exs), [single-output attributes](../../apps/boxic_dmn/test/level_three_test.exs) and probes A08 cover the no-hit result, single and compound clauses. A no-hit fixture cannot test completeness. |
| R26–29 | §§8.3.3, 10.3.1.2 rules 7–15, 10.3.2.10 | [Compound unary tests](../../apps/boxic_feel/test/unary_tests_test.exs), [table comparisons](../../apps/boxic_dmn/test/comparison_entries_test.exs) and UT probes distinguish a negated list from separate negations and preserve commas inside calls. |
| R44, R48 | §§10.3.2.12, 10.3.3 Tables 71–72, 10.4 | [Instance data](../../apps/boxic_dmn/test/document_test.exs) checks typed lists, attributes, empty elements and temporal values. Probes A03–A06 cover a single service output. [Service scope](../../apps/boxic_dmn/test/service_scope_test.exs) checks input data before input decisions and qualified multiple outputs. |

## Full FEEL

| Audit rows | Obligation | Concrete witness and limit |
| --- | --- | --- |
| R30–31 | §§10.2.2, 10.3.2.1–4, Tables 50, 54 | [Decimal oracle](check_decimal.py), [equality tests](../../apps/boxic_feel/test/equality_test.exs) and [temporal values](../../apps/boxic_feel/test/dmn_16_test.exs) distinguish fractional seconds, UTC equivalence and local identity. The eight adaptation differences are explained in the [run record](README.md). |
| R32–36, R50 | §§10.3.1.4–6, 10.3.2.5–11, 10.3.2.13 | [Name lookup](../../apps/boxic_feel/test/names_test.exs), [context ordering](../../apps/boxic_feel/test/conformance_regression_test.exs), [descendants](../../apps/boxic_feel/test/dmn_16_test.exs) and C5, A07, M, C20–21 cover filters, local scope, absent names and cycles. [BKM recursion](../../apps/boxic_dmn/test/boxic_dmn_test.exs) uses a named callable outside a cyclic context. |
| R35, R37–38 | §§10.3.2.9, 10.3.2.13.5, Tables 62, 64 | [Type tests](../../apps/boxic_feel/test/types_test.exs), [omitted arguments](../../apps/boxic_feel/test/conformance_regression_test.exs) and [named calls](../../apps/boxic_feel/test/signatures_test.exs) check variance, conversions, null shadowing and reordered arguments. |
| R39–42 | §§10.3.2.14–15, Table 50 | [Quantifier tests](../../apps/boxic_feel/test/conformance_regression_test.exs) and Q1–Q4, A06, A06b and C3 check cross products, partial results, inactive branches and the textual fallback for non-Boolean predicates. See [R42](reassessment.md#interpretations) for the boxed distinction. |
| R45–47 | §§10.3.4.1–3, Tables 73–75 | [Unicode tests](../../apps/boxic_feel/test/conformance_regression_test.exs) count code points. [Boundary checks](check_mandatory.exs) cover separate argument and pattern domains below. |
| R47 | §§10.3.4.4–11, Tables 76–83 | [Signature matrix](../../apps/boxic_feel/test/signatures_test.exs), [min/max](../../apps/boxic_feel/test/min_max_test.exs), [range relations](../../apps/boxic_feel/test/range_relations_test.exs), [rounding](../../apps/boxic_feel/test/dmn_16_test.exs) and probes F and L supply valid and invalid examples. Agreement of positional and named calls alone cannot establish a correct result. |

## Reproduce the additional findings

From the umbrella root run the following against the candidate source.

```bash
MIX_ENV=test mix run compatibility/level3/check_mandatory.exs
```

The check compares 22 independent expressions with fixed expectations.
Invalid arguments require a null result and an error diagnostic under §7.3.8.
A syntax error, exception or silent null fails that check. At `33d70d0`
eight passed and fourteen disagreed. After the corrections in `d90217b`,
all 22 passed.

| Source | Baseline disagreement | Expected behavior |
| --- | --- | --- |
| Table 73 note 1 | `number("1_000", "_", ".")` returned 1000 and a colon was accepted as a decimal separator | Accept only comma, period, space or null for grouping. Exclude space for decimal. Require distinct separators unless both are null. |
| Table 75 note 1 | Six invalid substrings returned clipped or empty strings | Apply §10.3.2.9.4 integer conversion first. Require a nonzero start within the string and a positive length no greater than the remaining code points. |
| Table 75 note 2 | Six pattern cases disagreed, including character-class subtraction, lookahead, the later `q` flag, malformed substitution and zero-length delimiters | Apply [XQuery 1.0 and XPath 2.0 Functions and Operators §7.6](https://www.w3.org/TR/2010/REC-xpath-functions-20101214/#string.match). Use null for XPath errors. |

## Follow-up to the boundary checks

- [Table 73 and rules 66–67](../../apps/boxic_feel/test/range_literal_test.exs)
  now include the one-sided examples `range("[2..)")` and `range("(..2)")`.
  Only an open delimiter permits omission. Explicit null remains distinct.
- [FEEL function tests](../../apps/boxic_feel/test/type_inference_test.exs)
  exercise overloaded signatures, named calls and nested scopes without
  invoking registered callbacks. A runtime-dependent result such as the
  duration subtype of a string argument can still resist static inference.
- [Pattern tests](../../apps/boxic_feel/test/xpath_regex_test.exs) exercise
  nested subtraction, non-ASCII classes, replacement references and
  [XML name productions](https://www.w3.org/TR/REC-xml/#NT-NameStartChar).
  The implementation translates to the host regex engine. These examples
  do not prove equivalence across the entire XPath expression grammar.

## Resolution of the four verification questions

1. **Decision tables.** At `33d70d0` the validator accepted a complete
   wildcard table with a default and a UNIQUE table with duplicate wildcard
   rows. Both now fail [validation](../../apps/boxic_dmn/test/document_table_coverage_test.exs).
   The analysis recognizes universal rows, literal domains, negation and
   enumerated Booleans and partitions of numeric, date and string domains. It stops at
   1,024 combinations or 32,768 work units. §§8.2.4, 8.2.11 and 10.3.2.10
   constrain valid tables and their evaluation. They do not require a
   complete static decision procedure. Dynamic predicates can still require
   runtime checks. A successful static check alone cannot establish that
   every possible input is conflict-free.
2. **Presentation.** The [figure review](properties.md) covers service
   partitions, foreign references, labels and nested logic. Browser checks
   passed at widths of 390, 768 and 1,280 pixels after correcting clipping.
   Boxic generates layouts using first-diagram label overrides and horizontal
   tables. Reproducing original geometry and multiple authored layouts falls
   under diagram interchange.
3. **Language.** The [grammar tests](../../apps/boxic_feel/test/full_grammar_test.exs)
   group examples by all 68 productions and include rejection cases.
   The signature matrix checks 100 fixed expected values with positional
   and reordered named arguments in both dialects. The inference tests
   cover lexical closures, captured values, structural results, conversions
   and typed host registrations. A runtime string passed to `duration` can
   select either duration subtype. Static inference stays conservative
   where a specific result type depends on the value. The [run record](README.md)
   details the separate decimal and XPath comparisons. The
   [temporal tests](../../apps/boxic_feel/test/temporal_lexical_test.exs)
   enforce disjoint duration subtypes and decimal time literals.
4. **XML data and imports.** The [instance tests](../../apps/boxic_dmn/test/xml_data_test.exs)
   exercise both §10.3.3 representations. `XMLData.context/2` follows
   Table 71's local names and preserves prefixes on collisions.
   `XMLData.qualified_context/2` preserves explicit prefixes throughout,
   so `Context.tns$Employee.tns$salary` yields 13000 in the example.
   For §7.3.5, [imported values](../../apps/boxic_dmn/test/imported_values_test.exs)
   are bound by source and selector identity before execution. The caller
   supplies the selected text and executes any external selector language.
   Boxic does not fetch the resource.
