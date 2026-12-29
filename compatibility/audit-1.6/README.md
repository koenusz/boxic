# Boxic DMN 1.6 assessment

**2026-12-29 · FEEL 0.4.0 · DMN 0.4.1 · optional [second review](https://github.com/koenusz/boxic/issues/3)**

Keep the claim to selected DMN 1.6 features and measured corpus compatibility.
Withhold Levels 1, 2 and 3. Decision results and error handling already block
Level 1. Unary tests and full FEEL have additional gaps. Mandatory property
creation and display remain unproved. Assess B-FEEL and interchange separately
under the [OMG specification](https://www.omg.org/spec/DMN/1.6/PDF), §§2, 11, 13–14.

The most consequential issue for a workflow using B-FEEL is a valid named
call returning a plausible zero. A warning channel alone would leave the
wrong result in place. Fix the invocation and decision semantics alongside
the mandatory error handling work. Keep workflow routing policy in BPMN.

## Evidence and limits

[Register](register.tsv) · [Specification table index](tables.tsv) ·
[Probe results](probes.tsv) · [Report metadata and hashes](evidence.json) ·
[Upstream errors](upstream-errors.tsv) · [Audit plan](../../DMN_16_COMPLIANCE_PLAN.md)

Every row shares revision `746542050b9cc923a6702ad3a6b280e122e048d0`,
the versions above and reviewer Codex (self-review). The owner column assigns
follow-up by package. Clause references use formal/25-12-02, SHA-256
`995743c39d3efee13375d837f3ddff815b72bba0534343a7c9186fb0298c00d0`.
The table index maps 111 printed table numbers to related reviews for navigation.
Reviews group related rules. A verified row covers the cited witnesses only.
The inventory does not establish exhaustive coverage of every table cell,
signature, metamodel attribute or execution path.

| Owner | Verified | Deviation | Unverified | Interpretation open | Inapplicable |
| --- | ---: | ---: | ---: | ---: | ---: |
| DMN | 14 | 13 | 7 | 2 | 3 |
| FEEL | 17 | 9 | 2 | 7 | 0 |
| TCK | 0 | 1 | 2 | 0 | 0 |
| Total | 31 | 23 | 11 | 9 | 3 |

The 23 deviations include 21 required rows (including overlapping level and
interpretation summaries R01–03 and R06), one recommendation R51 and one
reporting risk R74. Several rows share causes. The three exclusions cover
diagram rendering twice under different clauses and optional external runtimes.
They leave XML fidelity and mandatory display obligations in scope.
Run [verify.py](verify.py) for clause totals and independent consistency checks.
A second review of the readings, exclusions and reproducers is optional.
Open mandatory items block broader claims.

## Results by corpus

Counts use one result node per case file, test ID and decision. The two
strict profiles partition the pin. The other rows are separate runs.

| Input | Selected | Passed | Unsupported | Errors | Failed |
| --- | ---: | ---: | ---: | ---: | ---: |
| [Pinned FEEL](feel.json.gz) | 2,060 | 2,042 | 18 | 0 | 0 |
| [Pinned DMN](dmn.json.gz) | 1,501 | 1,501 | 0 | 0 | 0 |
| [Pinned combined](pinned.json.gz) | 3,561 | 3,543 | 18 | 0 | 0 |
| [Newer upstream](upstream.json.gz) | 3,595 | 3,546 | 18 | 31 | 0 |
| [Local namespace substitution](derived.json.gz) | 3,561 | 3,543 | 18 | 0 | 0 |

- The [pin](https://github.com/dmn-tck/tck/tree/0456e1a2fa5b9c2382cc7380cc6b95f0031e4793)
  has 160 DMN 1.5 models and 155 test documents. It includes 126 Level 2,
  3,385 Level 3 and 50 non-compliant-directory results. All 18 unsupported
  results require Java. No model declares B-FEEL. The report's specification
  field says 1.6. The actual MODEL namespace is 20230324. Counts agree with
  both historical 0.2.0 baselines retained in the parent directory.
- The [comparison revision](https://github.com/dmn-tck/tck/tree/83608b156ec261462f55d9826ea11bc44f3d9c7d)
  has 215 DMN 1.5 models and 176 test documents. Of the 31 errors, 12 affect
  previously passing IDs and 19 affect new IDs. No IDs disappeared. The
  decision-services group has 16 duplicate names, prefix-imports has 10
  duplicates and three cycles, and import-same-name has two duplicates.
  These differences appeared with changed fixtures on the same engine.
  Reconcile the cycles separately before moving the pin.
- The local experiment changed only MODEL and FEEL namespace strings in
  pinned model files. Every status and serialized actual value matched.
  This exercises the 1.6 loader with inherited examples. Native 1.6 and
  B-FEEL evidence comes from ExUnit and [799 probe observations](probes.tsv).
- R74–76 explain why the supported-scope percentage stays at 100% even
  with 31 errors. The newer corpus has 98.64% coverage. In the pin, 204
  expected-error passes record null and no error. Another 80 positive passes
  have unequal serialized actual and expected values. Check coercion of
  numeric and Boolean strings, decimal scale and relative tolerance before
  attributing a defect. The adapter can accept a returned error without
  matching a specific diagnostic. These counts cannot establish error reporting.

## Remediation order and regression checks

### 1. Prevent incorrect decisions and invalid output

- **R37, R55**. Table 76 and §10.3.2.13.5 give the same list argument to
  `sum(list: [10,5])` and `sum([10,5])`. Expect 15 from each. The named form
  gives a FEEL invocation error and B-FEEL zero on source, AST, decision, BKM
  and service paths. Check `count`, `mean`, `min` and `max` too. Bind arguments
  before B-FEEL numeric filtering. Retain mixed-list cases N1, B7 and B8.
- **R14–15**. A decision declared positive validates and returns −1. A
  collection constrained to more than one member returns a singleton.
  Exercise both valid and invalid boundaries at result binding, separating
  collection constraints from per-element allowed values.
- **R23, R25–26, R29**. For RULE ORDER and OUTPUT ORDER with zero matches,
  expect default 2 or null under §10.3.2.10. Both return an empty list.
  Preserve the passing multi-hit order controls. Parse complete unary lists
  and nested commas. With input 1, `not(1,2)` should select fallback 8 and
  `max([1, 0])` should select 7. Both error. Review FIRST evaluation of later
  matching outputs separately.
- **R77**. Probe V upgrades the native decision-table fixture. Validation
  and XSD checks succeed while the sole output retains both `name` and
  `typeRef`, prohibited by §8.3.2 Table 34. Diagnose this before export and
  retain a multi-output control where names are required. The source fixture
  already has the attributes. The writer preserves them during conversion.
- **R07–10**. Native probe I reproduces duplicate names even with distinct
  decision IDs and namespaces. Test qualified resolution and local precedence
  separately. Preserve file confinement when investigating import cycles.

### 2. Make evaluation failures observable

Under §§7.3.8 and 10.3.2.16, check the semantic error result, reporting,
continuation and collection separately (R16–17, R43). The default should
collect and continue. Strict evaluation should halt at the first error.
Probe D found identical outcomes for both exploratory `error_mode` values.
The key is undocumented and ignored. Some errors stop at a single tuple,
while other evaluations return null silently. No supported mode switch was
identified. A structured service response is permitted by §10.4. The
specification leaves the reporting mechanism open.

§11.1 recommends warnings on B-FEEL errors (R51). Every captured Logger field
was empty. This observation covers the tested configuration. It does not show
that every typed default warrants a warning. Preserve these distinctions when
adding tests for diagnostics, evaluation order and isolation.

| Probe | Decision for review |
| --- | --- |
| A01–02, M | Absent and explicit null collapse in bare expressions. A missing required DMN input produces a distinct error. Resolve name scope first. |
| A03–04 | Division returns null or zero. Malformed date returns an error or the epoch. Compare valid epoch input and resolve R63 separately. |
| A05 | B-FEEL positional sum ignores text and yields 15. Filtering alone gives no basis for a warning. |
| A06 | The true branch returns 5. Reversing the condition exposes the division result. Branch visitation still needs instrumentation. |
| A07 | Forward, reordered, shadowed and cyclic contexts differ. Reconcile §§10.3.2.6 and 10.3.2.11.1 before changing scope. |
| A08 | B-FEEL COLLECT SUM yields 0 for text-only hits and 15 for mixed hits. Zero hits use the default or null. |
| P | 100 interleaved calls split evenly between null and zero. Retest diagnostic isolation once observable. |

### 3. Close remaining language and interchange gaps

- R38–39 and R45–46 cover omitted named parameters, multi-binding
  quantifiers and Unicode indexing. Bind an omitted named parameter to null,
  parse multiple quantified bindings, and count code points. A decomposed
  accent has two code points even when displayed as one character.
- Probe F exercises all 86 registered built-in names per dialect. Most use
  null arguments. Add signature-specific valid, invalid and boundary cases
  before expanding R47. Review R31, R33–34, R36, R42, R50 and R63 as
  interpretation questions alongside R10 and R25.
- All eight packaged XSD files match [1.5](https://www.omg.org/spec/DMN/1.5)
  and [1.6](https://www.omg.org/spec/DMN/1.6) sources after line-ending
  normalization. Only DC and DI needed normalization in each family.
  Three native writable examples retain tested decisions. The separate
  [writer run](writer.json.gz) rejected all 74 selected pinned models for
  potential loss, eight with additional reasons. No writer crashes occurred.
  Keep explicit rejection until diagrams, extensions and other omitted
  content can survive round trips.

## Replay

From the repository root, keep this directory accessible and run against a
clean checkout of the recorded revision with dependencies installed. The
snapshot verifier uses Python 3.9+ with assertions enabled and reads the
vendored XML, packaged schemas, built-in inventory and compressed JSON.
It checks observed discrepancies, so a corrected release needs a new snapshot.

```bash
audit="$PWD/compatibility/audit-1.6"
python3 "$audit/verify.py"
git worktree add --detach /tmp/boxic-replay 746542050b9cc923a6702ad3a6b280e122e048d0
cd /tmp/boxic-replay
export MIX_ENV=test ERL_FLAGS='+S 4:4'
mix deps.get
bash scripts/verify_tck_pin.sh
mix test --timeout 240000
mix tck --suite feel --profile implemented --report artifacts/feel --format both
mix tck --suite dmn --profile implemented --report artifacts/dmn --format both
mix tck --all --soft-fail --report artifacts/pinned --format both
mix run scripts/generate_writer_audit.exs artifacts/writer.json
mix run --no-compile "$audit/probes.exs" > artifacts/probes.tsv
diff -u "$audit/probes.tsv" artifacts/probes.tsv
```

Elixir 1.20.0 and OTP 29. The initial default-timeout test run exited 2
at `no_raise_test.exs:184`. The focused retry passed. The full retry passed
713 + 147 + 23 tests (seed 875452). Pin verification, retry, strict suites,
full soft-fail runs, writer generation and probes exited 0. Soft-fail exits
must be read alongside per-case outcomes. Hashes cover decompressed JSON.
Fresh timestamps change report hashes.

For each comparison use a separate archive of the same engine revision.
Replace `vendor/dmn-tck/TestCases` and `PINNED_COMMIT` with the comparison
tree and SHA for upstream. For the derived run start with the pin, replace
`https://www.omg.org/spec/DMN/20230324/` with the 20240513 prefix only for
MODEL/ and FEEL/ in .dmn files (175 and 187 occurrences respectively).
Set the marker to `derived-0456e1a2-dmn16`. Repeat the full soft-fail command.
Both archived runs report unknown source commit because the archive lacks Git
metadata. The derived report still prints the harness's 1.5 namespace labels.
