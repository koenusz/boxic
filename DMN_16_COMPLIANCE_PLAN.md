# Boxic DMN 1.6 compliance audit

**Assessment recorded · 2026-12-29 · Baseline `7465420` · FEEL 0.4.0 · DMN 0.4.1**

See the [assessment and evidence](compatibility/audit-1.6/README.md).
The register records the assessment of the selected obligations. The optional
[second review](https://github.com/koenusz/boxic/issues/3) can proceed separately.

## Goal

Demonstrate DMN 1.6 Level 3 conformance under §§2.1–2.2, including clauses
6–8 and 10. Keep mandatory gaps and unresolved scope visible until backed
by evidence. Track B-FEEL and interchange separately. Preserve the 1.5 pin.

## Current verification

**Reopened after review.** We withdrew the assessment at `d03588e`.
The follow-up review identified errors in decision binding, expression
evaluation, data conversion and presentation. The
[regression record](compatibility/level3/mandatory.md#review-regressions)
links each group to the checks added for `64d8fc6`. The current evidence
supports those corrections. A new Level 3 claim needs reassessment across
all applicable provisions.

See the [Level 3 results and limits](compatibility/level3/README.md)
for the current source, including the native probes, both TCK runs and the
limitations of this evidence. The release assessment stays frozen at its
original commit. The tests now check diagnostic events as well as values.
The [mandatory requirement index](compatibility/level3/mandatory.md) links audit rows to tests, counterexamples and their resolutions.
The [presentation map](compatibility/level3/properties.md) connects the metamodel to the editor and renderer.
The optional second review can run in parallel with further implementation.

## Original audit brief and historical observations

Which DMN 1.6 requirements can Boxic demonstrate today, which behaviors
need corrections, and what can we accurately claim for each package?
Complete the audit before choosing a diagnostic API or changing evaluation.
Keep DMN 1.5 regression coverage throughout. The earlier
[1.5 reconciliation plan](DMN_FEEL_SPECIFICATION_RECONCILIATION_PLAN.md)
is useful history, including its separation of loading, execution and writing.

Start with [OMG DMN 1.6](https://www.omg.org/spec/DMN/1.6), including the
[normative PDF](https://www.omg.org/spec/DMN/1.6/PDF) (formal/25-12-02),
its machine-readable files and published corrections. The PDF reviewed for
this plan has SHA-256
`995743c39d3efee13375d837f3ddff815b72bba0534343a7c9186fb0298c00d0`.
Record the source version and digest for every additional artifact.

Use §2.1 to assess Levels 1–3 separately. Level 3 covers clauses 6–8 and
10, including FEEL. Every level also requires §2.2. Review mandatory attribute
creation and display explicitly, including what the library can demonstrate
without a diagram editor. Assess B-FEEL (clause 11) and interchange
(clauses 13–14) independently. Java, PMML and ONNX function kinds are optional
for Level 3. Track the Elixir registry as a Boxic extension.

## Evidence already checked

- `bash scripts/verify_tck_pin.sh` verified the vendored corpus against
  `0456e1a2fa5b9c2382cc7380cc6b95f0031e4793`. All 160 model roots in
  `vendor/dmn-tck/TestCases` use the 20230324 MODEL namespace. None of the
  model files declares B-FEEL. This corpus alone cannot establish 1.6 coverage.
- The committed [FEEL](compatibility/feel-implemented-0456e1a2.json) and
  [DMN](compatibility/dmn-implemented-0456e1a2.json) reports record 2,042 and
  1,501 passes respectively, with 18 unsupported Java cases. Both identify
  the two packages as 0.2.0 and the specification as 1.6. Retain these as
  historical measurements. Verify report provenance before using any counts
  to describe a new release.
- Start from the existing [B-FEEL examples](apps/boxic_feel/test/b_feel_test.exs),
  [FEEL additions](apps/boxic_feel/test/dmn_16_test.exs) and
  [DMN integration tests](apps/boxic_dmn/test/dmn_16_test.exs). Count a test
  only for the assertions it actually makes. A value assertion alone leaves
  warning delivery unassessed.

## First audit cases

Local probes used `Boxic.FEEL.evaluate/3` on the baseline with an empty
context unless specified. These are observations. Each row needs a separate
decision on result, type, diagnostic and continuation behavior.

| ID | Input | FEEL observed | B-FEEL observed | Review question |
| --- | --- | --- | --- | --- |
| A01 | `missing + 1` with absent key and again with explicit null | null for both | 1 for both | §§10.3.2.11, 10.3.2.15, 11.9. When is a name unresolved, and when is its value missing? |
| A02 | `missing > 0` | null | false | §11.2. Which comparisons trigger a warning? Include an explicitly null control. |
| A03 | `1 / 0` | null | 0 | §§7.3.8, 10.3.2.16, 11.1, 11.10. Capture diagnostics separately from the value. |
| A04 | `date("bad")` | evaluation error | 1970-01-01 | §11.5. Compare a malformed date with valid epoch input, including nested DMN calls. |
| A05 | `sum([10,"bad",5])` | type error | 15 | §11.3. Ignoring nonnumbers is specified. Check whether each omission constitutes an error before expecting a warning. |
| A06 | `if true then 5 else 1 / 0` | 5 | 5 | §10.3.2.15. Check for spurious runtime warnings from inactive branches. Reverse the condition. |
| A07 | `{a: b + 1, b: 2}.a` | null | 1 | Reconcile previous entries in §10.3.2.6, scope in §10.3.2.11.1 and rule 57 in §10.3.2.15. Test reordered entries, outer shadowing and cycles. Keep interpretation open. |

Add A08 for DMN COLLECT SUM with no matches, a default, only nonnumeric
matches and mixed matches. Compare clause 8 and §11.3 before applying list
function expectations to decision tables.

### Diagnostics decision

§7.3.8 requires semantic errors to be reported or logged and defines
lenient (default) and strict evaluation. §10.3.2.16 connects FEEL errors
to this rule. §11.1 changes specific results and recommends warnings.
§10.4 permits additional decision-service information. Evaluate each
obligation separately. An optional structured return channel is one design
choice. Its absence alone cannot establish a reporting violation.

For A01–A08, capture return values, errors, logs and any callbacks under the
default configuration and every supported error mode. Exercise source,
parsed AST, unary tests where applicable, decision, BKM and service calls.
Use two independent failures to check accumulation versus stopping, and a
dependent decision to check propagation. Test parallel evaluations for
cross-talk. Distinguish parse errors, semantic errors, specified conversions,
explicit null and unbound names. Record whether the evaluator actually
visited each failing expression. Do not prescribe warnings for every default.
Keep workflow rejection and routing policy in BPMN.

## Work sequence and acceptance

| Stage | Owner | Work and completion evidence |
| --- | --- | --- |
| 0. Freeze evidence | TCK maintainer | Reproduce both package versions, test pin and environment. Save complete case IDs, raw and normalized outcomes, exclusions and generated report metadata. Compare with the checked-in baselines without overwriting them. |
| 1. Inventory obligations | Specification reviewer | Enumerate normative rules and semantic tables in clauses 2, 6–11 and 13–14. Track applicable cross-references, 1.5 differences, optional capabilities and unresolved readings. Review the inventory independently of existing tests. |
| 2. Trace evaluation | FEEL and DMN maintainers | Resolve A01–A08 first. Map every defaulting path to an applicable clause and a focused test. Record error-mode and warning gaps before proposing implementation. |
| 3. Audit remaining surfaces | Package owners | Complete the coverage matrix below. Attach positive, negative and boundary witnesses or a documented reason for each missing witness. Reproduce suspected defects on the pinned release. |
| 4. Review and prioritize | Maintainers | Check expected outcomes against the specification, replay failures and challenge exclusions. Publish the evidence matrix, findings, unresolved interpretations and a prioritized remediation backlog. |
| 5. Decide release scope | Maintainers | Reconcile README, package docs, compatibility metadata and release checklist with demonstrated capabilities. Approve fixes separately. Recheck changed cases and regression gates before raising claims. |

Stages 2 and 3 can proceed independently after the inventory. A second
reviewer can challenge the evidence at any point. This is optional.

### Coverage matrix for stage 3

| Area | Required comparisons |
| --- | --- |
| FEEL and S-FEEL, §§9–10 | Grammar and scope, names with spaces, precedence, typed nulls, numeric precision, equality and ordering, ranges, temporal offsets, duration boundaries, filters, quantifiers, closures, recursion and named arguments. Compare source, AST and unary-test paths. |
| B-FEEL, §§11.1–11.11 | Enumerate each operator and built-in family by result type. Pair valid results equal to defaults with genuine errors. Check nulls, invalid arguments, empty/mixed lists, ranges, temporal values and arithmetic. Use ordinary FEEL as a control. |
| Decision requirements and logic, §§6–7, 10 | Imports, namespace collisions, cycles, information requirements, type constraints versus allowed values, multiplicity, boxed expressions, BKM closures, services and effective language inheritance or overrides. Compare nested and direct execution. |
| Tables, §8 | Exercise every hit policy, order, overlapping and unmatched rules, missing defaults, multiple outputs, equality and aggregation. Check validation independently of execution. |
| Interchange, §§13–14 | Compare both packaged schema families with OMG sources. Check strict loading, inspection, model validation, writability and reloading separately. Cover incomplete models, diagrams, extensions, imports, version preservation and explicit 1.5 to 1.6 export. Compare model identity and decisions after round trips. |
| Evidence and extensions | Inspect the TCK adapter for normalization that hides null, error, type, precision or ordering differences. Check unsupported accounting. Keep host functions, safe XML parsing, import confinement and diagnostic redaction in separate product checks. |

## Evidence and release rules

Create a versioned register under `compatibility/` with one row per obligation
and execution surface. Each row needs a stable ID, clause or table row,
normative strength, applicability, package and dialect, expected behavior,
fixture and test ID, observed result and diagnostic, revision, status,
reviewer and follow-up. Link every finding to the affected rows.

- Use **verified**, **deviation**, **unverified**, **interpretation open**
  or **inapplicable**. Give a reviewed rationale for every exclusion.
  Unsupported mandatory features remain deviations. Report SHOULD departures
  separately from mandatory failures.
- Prioritize wrong decisions, silent data loss and mandatory reporting
  failures first. Record advisory findings and optional extensions separately.
  For each defect retain a minimal reproducer and an independently derived
  expected result. A test copied from current behavior cannot settle a dispute.
- Report totals by clause, version and capability. Keep official TCK measures
  separate from supplemental tests. Check for a newer official corpus in a
  separate comparison before changing the pin. Preserve prior baselines.
- The audit is complete when every inventoried obligation has a reviewed
  disposition and every unresolved item has an owner and next action.
  A conformance claim requires verified evidence for every applicable
  mandatory rule in its scope. Any open mandatory item blocks that claim.

### Reproduction starting point

Run from the repository root in an isolated checkout of the recorded revision.
Retain the commit, tool versions, package versions, commands, exit codes and
report hashes with the results. Inspect every failure in the soft-fail report.

```bash
bash scripts/verify_tck_pin.sh
mix test
mix tck --suite feel --profile implemented --report artifacts/audit-feel --format both
mix tck --suite dmn --profile implemented --report artifacts/audit-dmn --format both
mix tck --all --soft-fail --report artifacts/audit-full --format both
```
