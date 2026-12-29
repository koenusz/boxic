# DMN 1.6 Level 3 verification

**Goal** — Demonstrate the obligations in [OMG DMN 1.6 §§2.1–2.2](https://www.omg.org/spec/DMN/1.6/PDF)
and clauses 6–8 and 10. The results below cover specific witnesses. Boxic has
no diagram renderer and has yet to demonstrate every mandatory graphical
representation, combination of model properties, and FEEL semantic rule.

## Results on 2026-12-29

The [original assessment](../audit-1.6/README.md) records the release
behavior at `7465420`. The latest reports identify clean source `69c56c5`,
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

Of 1,408 expected-error passes per corpus, 42 yielded an error tuple and
1,362 more reported an error event. Four produced the null specified by
Table 76 for an empty product or a sample standard deviation with fewer
than two values. The regression check limits that exception to the four
identified cases. A diagnostic confirms observation, without proving that
every event has the correct cause or severity.

[Independent comparison](check.py) classifies all 80 passed ordinary
results per corpus with unequal serialized values. There are 43 duration
scale differences, 19 decimal differences within the relative or absolute
tolerance of 1e-12, eight scale or signed-zero differences, ten untyped
booleans in 0015 and one untyped numeric context in 0019. One result has
two classes. The gate checks case identities and allowance categories.
Tolerance remains a comparison convention, separate from decimal128
conformance.

## Native and derived evidence

- The [799 observations](probes.tsv) replay the frozen 1.6 probes. They
  include controls and deliberately invalid inputs. The checker compares
  each observation, with explicit assertions for key corrected behaviors.
  It removes log timestamps and omits the interleaved parallel log, whose
  order and truncation vary. It retains the parallel result counts.
- Substituting the MODEL and FEEL namespaces in the pinned examples yielded
  3,543 passes and the same 18 unsupported results. This is a local
  adaptation. It carries forward the original decisions and test inputs.
- The [property check](../../scripts/check_level3_documents.exs) also reads,
  renders and rereads all 160 adapted models through `Boxic.DMN.Document`.
  All retained trees compare equal after coalescing SAX text fragments.
  DMNDI retains its original namespace. XML comments, processing instructions
  and lexical formatting are outside this comparison.
- The normalized executable writer has a different boundary. Its implemented
  TCK profile rejected 74 of 74 models at serialization preflight. Native
  writer tests exercise writable models and rejection of lossy conversions.

## Follow-up to the [audit register](../audit-1.6/register.tsv)

| Rows | Evidence and remaining work |
| --- | --- |
| R01–06, R13, R19 | The [property editor tests](../../apps/boxic_dmn/test/document_test.exs) exercise authority, knowledge, owner and performance associations. XML access covers creation and inspection. Map the remaining mandatory properties in clauses 6–8 to their required presentations under §2.2.3. Schema validity alone cannot establish that coverage. |
| R07–12 | [Namespace and cycle tests](../../apps/boxic_dmn/test/level_three_test.exs) and the comparison corpus cover local precedence, alias collisions, circular imports, decision cycles, imported type aliases, cyclic type rejection and qualified service outputs. |
| R14–18 | Scalar and collection domains, strict stops across dependencies, lenient continuation, language overrides and redacted events have executable witnesses. |
| R20–29 | Tests cover defaults, FIRST output selection and structured unary lists. [Lexical tests](../../apps/boxic_feel/test/names_test.exs) exercise scope, token boundaries, whitespace and escapes. [S-FEEL tests](../../apps/boxic_feel/test/simple_grammar_test.exs) group witnesses by §9.2 rules 1–38, including all nine interval delimiter pairs and negative fixtures. |
| R30–36 | Arithmetic, projection, conversion and local dependency ordering have controls. Keep time equality and date-time instant comparisons distinct. Bare unbound names and missing required model inputs have different host behavior. Check those boundaries against Tables 50 and 54 and name resolution rules. |
| R37–43 | [FEEL regressions](../../apps/boxic_feel/test/conformance_regression_test.exs) and [diagnostic tests](../../apps/boxic_feel/test/diagnostics_test.exs) cover named binding, quantifiers and language errors. Invalid non-Boolean conditions report an error and yield null in FEEL. |
| R44–50 | XML instance mapping uses explicit type paths. Code-point string operations, [named calls](../../apps/boxic_feel/test/signatures_test.exs), service outputs and nested boxed expressions have examples. The signature matrix compares 100 positional and reordered named calls in each dialect. Check invalid domains, omitted arguments and remaining boxed nesting combinations. Self-referential context entries report a cycle. Recursive BKMs have separate tests. |
| R51–64 | B-FEEL has separate value and warning witnesses, including named list filtering and division by zero. Clause 11 is outside the Level 3 requirement. |
| R65–70, R77 | Property access, native writer profiles and invalid single-output attributes have tests. Incomplete models, diagram interchange, extensions and external languages have separate boundaries. See the [ledger](../../apps/boxic_dmn/CONSTRUCT_CAPABILITY_LEDGER.md). |
| R71–76 | Host registry, XML confinement and concurrent evaluation retain controls. Both result sets now record diagnostics. The checks above guard denominators, error observations and comparator allowances. |

An optional [second review](https://github.com/koenusz/boxic/issues/3)
can challenge these findings independently.

## Reproduce from the umbrella root

Use the repository toolchain with `xmllint` and Python 3.9 or later.

```bash
export MIX_ENV=test
bash scripts/verify_tck_pin.sh
mix test --timeout 240000
mix run scripts/check_level3.exs
mix run --no-compile scripts/check_level3_documents.exs
mix run --no-compile compatibility/audit-1.6/probes.exs > artifacts/native.tsv
python3 compatibility/level3/check.py artifacts/native.tsv artifacts/level3-pinned.json
```

For the additional [comparison checkout](https://github.com/dmn-tck/tck/tree/83608b156ec261462f55d9826ea11bc44f3d9c7d),
pass a clean checkout of that exact revision. Leave the vendor pin intact.

```bash
mix run scripts/check_level3.exs /path/to/comparison
python3 compatibility/level3/check.py artifacts/native.tsv artifacts/level3-pinned.json artifacts/level3-comparison.json
```

With no arguments, the Python checker reads only the archived observations
and reports. Run the commands above to exercise the current source.
