# DMN 1.6 Level 3 reassessment · 2026-12-29

**Project decision — Level 3 for Boxic at `98a5a7dc58e3b489db72d886bda5be66242e4505`.**
This self-assessment covers the combined DMN 1.6 document editor, generated
view, evaluator and FEEL implementation. It applies to the unreleased source.
The withdrawn assessment of `d03588e` stays withdrawn. No external certification
is implied.

We applied [OMG DMN 1.6](https://www.omg.org/spec/DMN/1.6/PDF) §§2.1–2.2
to each area below. The [requirement index](mandatory.md) traces the original
findings to tests. The [run record](README.md) includes the archived reports,
comparison allowances and reproduction commands. After correcting the additional
findings below, we found no outstanding mandatory counterexample in this review.
A reproducible conflict with a mandatory provision reopens the decision.

## Basis for the decision

| Provision | Review and evidence |
| --- | --- |
| §§2.2.1, 2.2.3 and 6 | The [property map](properties.md) traces creation and display through Document and View. Browser checks at 390, 768 and 1280 pixels cover symbols, connections, boxed logic and service partitions. [View tests](../../apps/boxic_dmn/test/view_test.exs) distinguish supplied and missing imports, including colliding IDs. |
| §§2.2.2, 6 and 7 | [Completed model checks](../../apps/boxic_dmn/test/document_validation_test.exs) cover declared requirements, bindings and imported knowledge. [Type lookup](../../apps/boxic_dmn/test/type_reference_scope_test.exs) checks direct versus transitive precedence and whitespace. R06–19 cover cycles, domains, language selection and error handling. |
| §8 and §10.3.2.10 | R20–29 and R77 cover hit selection, priorities, defaults and compound results. [Boxed tests](../../apps/boxic_dmn/test/boxed_conformance_test.exs) also check finite COLLECT SUM results and declared output order. Static table analysis is bounded. Dynamic conflicts require runtime checks. |
| §§10.2 and 10.5 | The [composition matrix](../../apps/boxic_dmn/test/boxed_matrix_test.exs) covers 84 combinations across schema, rendering and execution. All 160 derived property trees survived reading, rendering and rereading. The 31 expected completed-model diagnostics are accounted for in the run record. |
| §10.3.1 | The [grammar suite](../../apps/boxic_feel/test/full_grammar_test.exs) groups productions 1–68. Rules 1–18 cover expressions and tests, 19–37 arithmetic, names and literals, 38–52 calls, paths, control flow and types, 53–59 boxed values and 60–68 temporal syntax, whitespace, iteration, escapes, ranges and descendants. Scope tests also exercise named calls across imported models. |
| §10.3.2 | For Tables 49–70 see R30–43, R50 and the [semantic tests](../../apps/boxic_feel/test/semantic_mapping_test.exs). Corrections include conditional selection, duration decomposition, interval iteration, null filters and context order. Boxed function tests check arity, contravariant parameters and covariant results. |
| §10.3.3 | [XML data tests](../../apps/boxic_dmn/test/xml_data_test.exs) exercise Tables 71–72, including local and qualified names, typed whitespace lists and service inputs. |
| §10.3.4 | R45–47, the [signature matrix](../../apps/boxic_feel/test/signatures_test.exs) and [boundary cases](../../apps/boxic_feel/test/builtin_conformance_test.exs) cover Tables 73–83. Independent comparisons agreed on 272 decimal results and 7,496 XPath examples. |
| §10.4 | [Service scope](../../apps/boxic_dmn/test/service_scope_test.exs) and the boxed tests exercise argument order, imported types, single and compound outputs and passing a service to a typed BKM. |

## Interpretations

- **R42**. Table 50 selects the consequent only for true. Textual FEEL
  `if 1 then 2 else 3` yields 3 without a diagnostic. The five C3 paths
  exercise source, AST, decision, service and BKM evaluation. A boxed
  conditional has a separate Boolean requirement in §10.2.1.8.
- Function calls apply §10.3.2.9.4 conversions, so `not([false])` is true.
  The arithmetic operand tables still exclude `[1] + 1`.
- Context entries retain declared order through FEEL operations even when
  dependencies change evaluation order. Replacing an entry keeps its position.
  Plain Elixir maps carry no declaration order. Boxic uses deterministic key
  order on input and strips internal order metadata on return to the host.
- Signature inspection uses declarations and inferred bodies without executing
  callbacks. Runtime-dependent results can prevent precise static inference.
  Typed host registrations supply information unavailable from opaque callbacks.
- The eight [converted-corpus differences](README.md#native-and-derived-evidence)
  follow the recorded interpretations of fractional seconds and decimal precision.
  The two unmodified upstream corpora test DMN 1.5 compatibility. Neither is
  a DMN 1.6 certification suite.

Section 2.1 makes Java, PMML and ONNX optional. B-FEEL (§11), full XML and
diagram interchange (§§13–14), and reproduction of authored layouts are
separate concerns. The normalized executable writer has a narrower scope
than Document. The [independent review](https://github.com/koenusz/boxic/issues/3)
remains open for additional scrutiny.
