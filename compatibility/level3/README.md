# DMN 1.6 Level 3 verification

**DMN 1.6 Level 3 · project self-assessment** — The
[reassessment of `98a5a7d`](reassessment.md) covers the combined document
editor, generated view, evaluator and FEEL package. The original decision
for `d03588e` remains withdrawn. The [regression record](mandatory.md#review-regressions)
describes the fixes and the [property and presentation map](properties.md)
covers creation and viewing. These results document tested behavior under
[OMG DMN 1.6](https://www.omg.org/spec/DMN/1.6/PDF) §§2.1–2.2 and clauses 6–8
and 10. B-FEEL and full interchange are assessed separately.

## Results on 2026-12-29

The [original assessment](../audit-1.6/README.md) records the release
behavior at `7465420`. The latest reports identify clean source `98a5a7d`,
Elixir 1.20.0 and OTP 29. The package versions in
the metadata still identify the previous releases. Use the source commit
to reproduce these unreleased results.

| Evidence | Results | Passed | Unsupported | Failed | Missing | Errors |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [Pin](pinned.json.gz) · 160 models | 3,561 | 3,543 | 18 | 0 | 0 | 0 |
| [Comparison](comparison.json.gz) · 215 models | 3,595 | 3,577 | 18 | 0 | 0 | 0 |

The two upstream corpora overlap and both use DMN 1.5. Counts refer to
result nodes. All 31 former comparison execution errors now pass. The
18 unsupported results on each revision require Java external functions.
The checks retain every original case identity and the unsupported set.

Of 1,408 expected-error passes per corpus, 28 yielded an error tuple and
1,376 more reported an error event. Four produced the null specified by
Table 76 for an empty product or a sample standard deviation with fewer
than two values. The regression check limits that exception to the four
identified cases. In 0092 case 016 the unary function `sqrt` fails the
two-argument signature check before invocation. A diagnostic confirms observation, without proving that
every event has the correct cause or severity.

[Independent comparison](check.py) classifies all 81 passed ordinary
results per corpus with unequal serialized values. There are 43 duration
scale differences, 24 decimal differences within the relative or absolute
tolerance of 1e-12, four scale or signed-zero differences, ten untyped
booleans in 0015 and one untyped numeric context in 0019. One result has
two classes. The gate checks case identities and allowance categories.
Tolerance remains a comparison convention, separate from decimal128
conformance.

The full umbrella run passed 1,093 checks, including two doctests. The FEEL
package contributed 806, DMN 263 and the TCK runner 24. These counts are
separate from the two result-node counts above.

## Native and derived evidence

- The [22 boundary checks](check_mandatory.exs) now pass, including 14
  counterexamples from the previous source. CI runs them alongside the
  original probes. [XPath tests](../../apps/boxic_feel/test/xpath_regex_test.exs)
  cover escaping, class subtraction, Unicode blocks, XML names and flags.
  [Range tests](../../apps/boxic_feel/test/range_literal_test.exs) cover
  signed endpoints, one-sided bounds, string conversion and membership.
- [Service tests](../../apps/boxic_dmn/test/service_scope_test.exs) verify
  the argument order and scope of imported types, including a local name
  collision. [Instance data tests](../../apps/boxic_dmn/test/xml_data_test.exs)
  pass an XML-derived context to a decision service and distinguish repeated
  XML elements from colliding local names.

- [XPath comparisons](check_xpath.exs) agree with Saxon HE on 7,496 of
  7,496 examples of XPath 2.0 pattern matching and replacement. The same
  inputs yielded 1,319 differences at `3b37611`.
- [Decimal checks](check_decimal.py) verify 272 results across logarithms,
  exponentials, square roots, fractional powers and aggregates. The Python
  Decimal reference includes cancellation and extreme exponents. Separate tests check the half-even tie rule, adjusted
  exponent limits and restoration of the host's Decimal context. These
  samples do not prove correctly rounded results for all possible inputs.
- The [799 observations](probes.tsv) replay the frozen 1.6 probes. They
  include controls and deliberately invalid inputs. The checker compares
  each observation, with explicit assertions for key corrected behaviors.
  For C3 the five FEEL paths return 3 without diagnostics under Table 50.
  For C5 the source and AST paths must both return `[2]` without logging
  a type error for the valid filter. This corrects two saved log expectations.
  It removes log timestamps and omits the interleaved parallel log, whose
  order and truncation vary. It retains the parallel result counts.
- The [local adaptation](../../scripts/check_level3_adaptation.exs) changes
  only MODEL and FEEL namespaces. Against unchanged 1.5 expectations it yields
  3,535 passes, 18 unsupported results and eight differences. In 0007
  `001/Time3`, Table 73 note 2 converts numeric components to integers,
  giving `12:59:01-01:00` instead of `12:59:01.3-01:00`. String literals
  preserve fractional seconds. Five cases
  in groups 0052 and 0053 expect exp and log rounded to eight places.
  The new values agree with independent Python Decimal calculations
  at 34 significant digits. In group 0068,
  `time_005` and `datetime_003_a` expect equality for different fractional
  seconds. Boxic returns false in both cases. The check asserts the original
  and observed values for all eight and fails on any other difference. The 1.5 profile
  preserves the earlier whole-second behavior. For 1.6 we interpret Table 54
  using the decimal seconds of §§10.3.2.3.4–6 and the UTC form when both
  offsets are available. The [equality tests](../../apps/boxic_feel/test/equality_test.exs)
  also distinguish equal instants from identical local representations.
- The [property check](../../scripts/check_level3_documents.exs) also reads,
  renders and rereads all 160 adapted models through `Boxic.DMN.Document`.
  All retained trees compare equal after coalescing SAX text fragments.
  DMNDI retains its original namespace. XML comments, processing instructions
  and lexical formatting are outside this comparison.
- The same script checks completed documents with sibling namespaces.
  It expects 31 diagnostics across eight derived files, grouped by source
  and code. Sixteen item components lack a type alternative in 0031 and
  1120. Thirteen services lack both an encapsulated decision and an input
  decision (§6.3.10). Case 0082 deliberately binds `arg1` instead of `arg`.
  Case 0110 uses compound OUTPUT ORDER, discussed in the [map](properties.md).
  These are findings about the adapted inputs. They do not change the
  original TCK result counts.
- [Type tests](../../apps/boxic_feel/test/types_test.exs) cover Table 62,
  nested structural types, parameter contravariance and result covariance.
  [Function item tests](../../apps/boxic_dmn/test/function_item_test.exs)
  cover signature preservation and invocation. Result inference inspects
  expression syntax without calling functions. The [inference tests](../../apps/boxic_feel/test/type_inference_test.exs)
  cover overloads, projections, iterators and captured values. Arbitrary
  dynamic return types remain unverified. Host callbacks are opaque to
  signature inspection.
- The normalized executable writer has a different boundary. Its implemented
  TCK profile rejected 74 of 74 models at serialization preflight. Native
  writer tests exercise writable models and rejection of lossy conversions.

## Follow-up to the [audit register](../audit-1.6/register.tsv)

| Rows | Evidence and remaining work |
| --- | --- |
| R01–06, R13, R19 | The [property editor tests](../../apps/boxic_dmn/test/document_test.exs) exercise authority, knowledge, owner and performance associations. The [view tests](../../apps/boxic_dmn/test/view_test.exs) exercise symbols, label overrides, service boundaries, annotations and defaults. See the [map](properties.md) for graphical and property coverage. |
| R07–12 | [Namespace and cycle tests](../../apps/boxic_dmn/test/level_three_test.exs) and the comparison corpus cover local precedence, alias collisions, circular imports, decision cycles, imported type aliases, cyclic type rejection and qualified service outputs. |
| R14–18 | Scalar and collection domains, strict stops across dependencies, lenient continuation, language overrides and redacted events have executable witnesses. |
| R20–29 | Tests cover defaults, FIRST selection, structured unary lists, input and output domains, compound priority ties, output names and extrema of date values. [Lexical tests](../../apps/boxic_feel/test/names_test.exs) exercise scope, token boundaries, whitespace and escapes. [S-FEEL tests](../../apps/boxic_feel/test/simple_grammar_test.exs) group witnesses by §9.2 rules 1–38, including all nine interval delimiter pairs and negative fixtures. |
| R30–36 | Arithmetic, projection, conversion and local dependency ordering have controls. A missing required input is a host error. An absent bare identifier resolves to null after scope lookup. Boxed and textual contexts use dependency order and report cycles. Binding a string to a number yields null even through aliases. |
| R37–43 | [FEEL regressions](../../apps/boxic_feel/test/conformance_regression_test.exs) and [diagnostic tests](../../apps/boxic_feel/test/diagnostics_test.exs) cover named binding, quantifiers and language errors. Textual FEEL selects the else branch for any condition other than true. See [R42](reassessment.md#interpretations). |
| R44–50 | XML instance mapping uses explicit type paths. Code-point string operations, [named calls](../../apps/boxic_feel/test/signatures_test.exs), service outputs and nested boxed expressions have examples. The signature matrix checks 100 fixed expected values with positional and reordered named calls in each dialect. The [nesting matrix](../../apps/boxic_dmn/test/boxed_matrix_test.exs) exercises 12 inner expressions in 7 enclosing positions through schema validation, rendering and evaluation. It samples legal positions and does not exhaust arbitrary nesting. Self-referential context entries report a cycle. Recursive BKMs have separate tests. |
| R51–64 | B-FEEL has separate value and warning witnesses, including named list filtering and division by zero. Clause 11 is outside the Level 3 requirement. |
| R65–70, R77 | Property access, native writer profiles and invalid single-output attributes have tests. Incomplete models, diagram interchange, extensions and external languages have separate boundaries. See the [ledger](../../apps/boxic_dmn/CONSTRUCT_CAPABILITY_LEDGER.md). |
| R71–76 | Host registry, XML confinement and concurrent evaluation retain controls. Both result sets now record diagnostics. The checks above guard denominators, error observations and comparator allowances. |

An optional [second review](https://github.com/koenusz/boxic/issues/3)
can challenge these findings independently.

## Reproduce from the umbrella root

Use the repository toolchain and Python 3.9 or later. Reproducing the
historical assessment at `98a5a7d` needs `xmllint`. Current source uses
it only for the separate `mix run scripts/check_dmn_schema.exs` comparison.

```bash
export MIX_ENV=test
bash scripts/verify_tck_pin.sh
mix test --timeout 240000
mix run scripts/check_level3.exs
mix run --no-compile compatibility/level3/check_mandatory.exs
mix run --no-compile compatibility/level3/check_review.exs
mix run --no-compile compatibility/level3/check_xpath.exs
mix run --no-compile scripts/check_level3_documents.exs
mix run --no-compile scripts/check_level3_adaptation.exs
mix run --no-compile compatibility/audit-1.6/probes.exs > artifacts/native.tsv
python3 compatibility/level3/check.py artifacts/native.tsv artifacts/level3-pinned.json
python3 compatibility/level3/check_decimal.py
```

For the additional [comparison checkout](https://github.com/dmn-tck/tck/tree/83608b156ec261462f55d9826ea11bc44f3d9c7d),
pass a clean checkout of that exact revision. Leave the vendor pin intact.

```bash
mix run scripts/check_level3.exs /path/to/comparison
python3 compatibility/level3/check.py artifacts/native.tsv artifacts/level3-pinned.json artifacts/level3-comparison.json
```

With no arguments, the Python checker reads only the archived observations
and reports. Run the commands above to exercise the current source.

### Browser and oracle checks

Run `MIX_ENV=test mix run --no-start scripts/check_level3_views.exs` with
Chrome or Chromium available. Set `CHROME` to its path if needed.

The XPath check reads a frozen fixture. Regenerate it with JDK 17,
[Oracle.java](xpath/Oracle.java) and [Saxon HE 9.9.1-8](https://repo.maven.apache.org/maven2/net/sf/saxon/Saxon-HE/9.9.1-8/Saxon-HE-9.9.1-8.jar)
(SHA-256 `504ad5c71b55a3fd04c5609419b5e51d51b419f26628b4b6254c38766487abdf`).
Only regeneration needs Java.

```bash
java -cp /path/to/Saxon-HE-9.9.1-8.jar compatibility/level3/xpath/Oracle.java | gzip -n -9 > /tmp/boxic-xpath.tsv.gz
cmp /tmp/boxic-xpath.tsv.gz compatibility/level3/xpath/results.tsv.gz
```
