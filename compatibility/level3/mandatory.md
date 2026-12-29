# DMN 1.6 Level 3 mandatory requirements

**Decision as of 2026-12-29** — Hold a Level 3 claim. The audit found
counterexamples in the FEEL implementation at `33d70d0`. Use the checks
below on any candidate revision. Correcting those examples leaves the
broader verification work identified at the end of this document.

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
| R04–05, R13 | §§2.2.1, 2.2.3, 6.2–6.3, Tables 1–24 | [Property map](properties.md), [document creation](../../apps/boxic_dmn/test/document_test.exs#L8) and [view tests](../../apps/boxic_dmn/test/view_test.exs) cover names, business associations, arrows, membership and labels. Check rendered geometry separately from XML access. |
| R06–12 | §§2.2.2, 6.3.3, 6.3.7–13, requirements and scope | [Namespace and cycle tests](../../apps/boxic_dmn/test/level_three_test.exs#L243) distinguish local and named imports, preserve empty-prefix precedence, and reject cyclic decision, service and BKM requirements. A cycle of imports alone need not create a requirement cycle. |
| R13, R19 | §§6.3, 7.3.1–7, completed models | [Completed document tests](../../apps/boxic_dmn/test/document_validation_test.exs) check authority targets, missing variables, type alternatives, declared BKM requirements and exact boxed binding sets. [Function items](../../apps/boxic_dmn/test/function_item_test.exs) preserve structured parameter declarations. |
| R14–15 | §§7.3.3–4, 10.3.2.9.4 | [Constraint tests](../../apps/boxic_dmn/test/level_three_test.exs#L224) distinguish whole-list constraints and element domains. [Binding tests](../../apps/boxic_dmn/test/dmn_16_test.exs#L540) cover singleton conversion, UTC midnight and null on incompatible results. |
| R16–18, R43 | §§7.3.5, 7.3.8, 10.3.2.16 | [Language overrides](../../apps/boxic_dmn/test/dmn_16_test.exs#L227), [dependency errors](../../apps/boxic_dmn/test/level_three_test.exs#L106) and [FEEL diagnostics](../../apps/boxic_feel/test/diagnostics_test.exs#L8) check inherited language, lenient continuation, strict termination and diagnostics. |
| R19, R49 | §§7.2, 10.2.1, 10.5, boxed logic | [Nesting matrix](../../apps/boxic_dmn/test/boxed_matrix_test.exs) exercises 12 expressions in seven enclosing positions, including a function-valued callee. Check the [logic renderer](../../apps/boxic_dmn/lib/boxic/dmn/view/logic.ex) against the diagrams as well as the returned values. |
| R20–22, R25 | §§8.2.11, 10.3.2.10, matching and selection | [Policy tests](../../apps/boxic_dmn/test/hit_policy_equality_test.exs), [FIRST](../../apps/boxic_dmn/test/level_three_test.exs#L127), [UNIQUE and extrema](../../apps/boxic_dmn/test/dmn_16_test.exs#L92) and probes H cover conflict, priority, order and aggregation. FIRST selects the earliest hit before evaluating its output. |
| R23–24, R77 | §§8.2.4–6, 8.2.12, 8.3.2–3, 10.3.2.10 | [Defaults and domains](../../apps/boxic_dmn/test/dmn_16_test.exs#L9), [single-output attributes](../../apps/boxic_dmn/test/level_three_test.exs#L85) and probes A08 cover the no-hit result, single and compound clauses. A no-hit fixture cannot test completeness. |
| R26–29 | §§8.3.3, 10.3.1.2 rules 7–15, 10.3.2.10 | [Compound unary tests](../../apps/boxic_feel/test/unary_tests_test.exs#L12), [table comparisons](../../apps/boxic_dmn/test/comparison_entries_test.exs) and UT probes distinguish a negated list from separate negations and preserve commas inside calls. |
| R44, R48 | §§10.3.2.12, 10.3.3 Tables 71–72, 10.4 | [Instance data](../../apps/boxic_dmn/test/document_test.exs#L55) checks typed lists, attributes, empty elements and temporal values. Probes A03–A06 cover a single service output. [Service scope](../../apps/boxic_dmn/test/service_scope_test.exs#L36) checks input data before input decisions and qualified multiple outputs. |

## Full FEEL

| Audit rows | Obligation | Concrete witness and limit |
| --- | --- | --- |
| R30–31 | §§10.2.2, 10.3.2.1–4, Tables 50, 54 | [Decimal oracle](check_decimal.py), [equality tests](../../apps/boxic_feel/test/equality_test.exs) and [temporal values](../../apps/boxic_feel/test/dmn_16_test.exs#L68) distinguish fractional seconds, UTC equivalence and local identity. The seven adaptation differences are explained in the [run record](README.md). |
| R32–36, R50 | §§10.3.1.4–6, 10.3.2.5–11, 10.3.2.13 | [Name lookup](../../apps/boxic_feel/test/names_test.exs), [context ordering](../../apps/boxic_feel/test/conformance_regression_test.exs#L56), [descendants](../../apps/boxic_feel/test/dmn_16_test.exs#L144) and C5, A07, M, C20–21 cover filters, local scope, absent names and cycles. [BKM recursion](../../apps/boxic_dmn/test/boxic_dmn_test.exs#L406) uses a named callable outside a cyclic context. |
| R35, R37–38 | §§10.3.2.9, 10.3.2.13.5, Tables 62, 64 | [Type tests](../../apps/boxic_feel/test/types_test.exs), [omitted arguments](../../apps/boxic_feel/test/conformance_regression_test.exs#L28) and [named calls](../../apps/boxic_feel/test/signatures_test.exs#L110) check variance, conversions, null shadowing and reordered arguments. |
| R39–42 | §§10.3.2.14–15, Table 50 | [Quantifier tests](../../apps/boxic_feel/test/conformance_regression_test.exs#L40) and Q1–Q4, A06, A06b and C3 check cross products, partial results, inactive branches and invalid predicate diagnostics. |
| R45–47 | §§10.3.4.1–3, Tables 73–75 | [Unicode tests](../../apps/boxic_feel/test/conformance_regression_test.exs#L72) count code points. [Boundary checks](check_mandatory.exs) cover separate argument and pattern domains below. |
| R47 | §§10.3.4.4–11, Tables 76–83 | [Signature matrix](../../apps/boxic_feel/test/signatures_test.exs), [min/max](../../apps/boxic_feel/test/min_max_test.exs), [range relations](../../apps/boxic_feel/test/range_relations_test.exs), [rounding](../../apps/boxic_feel/test/dmn_16_test.exs#L14) and probes F and L supply valid and invalid examples. Agreement of positional and named calls alone cannot establish a correct result. |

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

## Remaining verification before a claim

1. **Decision-table validity.** At `33d70d0`, `Document.validate/2` returned
   `:ok` for one input with expression `1`, one unnamed output and a
   wildcard rule returning `1` with a default of `2`. The table is complete
   (§8.2.4) and cannot declare a default (§10.3.2.10). Two copies of that
   rule without a default also passed validation under UNIQUE (§8.2.11).
   [Coverage tests](../../apps/boxic_dmn/test/document_table_coverage_test.exs)
   now check both cases, disjoint rows and finite domains. Static checks
   recognize unconditional rows and all-dash rows over declared domains or
   non-null literal inputs. Without a domain, a dash can miss null. For
   explicitly enumerated literal domains the validator checks up to 1,024
   combinations, using literal rows and dashes. Dynamic rows, arbitrary
   predicates and larger products still require separate evidence. A runtime
   conflict check only observes the inputs actually evaluated. The standard
   constrains models without prescribing a general static decision procedure.
2. **Property representation.** The [property map](properties.md) and
   [view tests](../../apps/boxic_dmn/test/view_test.exs) cover domains,
   edge labels and navigation. A Chrome review at 860px and 390px found
   clipping in the smaller view. The corrected sample showed complete
   arrows and readable labels. Verify more combinations of service
   partitions, imported references and nested boxes against the figures.
3. **Language coverage.** For §§10.3.1–2, cross reference grammar alternatives
   and semantic table rows to positive and negative witnesses. Include
   higher-order return types, overloaded built-ins, date boundaries and
   rounding near decimal128 limits. For §10.3.4 exercise each overload against
   an independent oracle. The pattern checks above sample XPath semantics
   and do not exhaust escaping, Unicode categories, flags or replacements.
4. **XML instance and model boundaries.** For §10.3.3 reconcile the prose
   distinguishing prefixes with Table 71's local-name example. The current
   [mapper](../../apps/boxic_dmn/lib/boxic/dmn/xml_data.ex) uses local names
   with [lexical prefixes for collisions](../../apps/boxic_dmn/test/xml_data_test.exs)
   and caller-supplied type paths. The tests include a typed context
   supplied to a §10.4 service. Prefix retention only on collisions is
   Boxic’s interpretation of the example. For §7.3.5 distinguish XML access to optional
   `importedValues` from execution of a selector in an external language.
   Record any unsupported selector separately from the optional function kinds.
