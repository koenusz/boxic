# Boxic fork integration plan

Bring the 26 non-merge commits from [jankowski-eng/boxic](https://github.com/jankowski-eng/boxic)
into one integration branch and deliver them through one PR to Boxic's `main`.
Accept breaking changes. Update callers, types, examples and tests directly.
Keep ordinary FEEL as the default and select B-FEEL explicitly or through the model.

## Integration results

All 26 fork commits are present. The integration also fixes duration conversion,
uses FEEL equality in decision tables, validates direct business knowledge model
arguments and requires Decimal 3.2.1 to address the 3.2.0 parsing advisory.

Both Elixir 1.20.0 configurations (OTP 27.3 and 29.0.1) passed 712 FEEL,
100 DMN and 22 TCK harness tests. The original harness timed out after 15
minutes loading DMN documents. It now reuses a parsed model for adjacent
cases with the same path and evaluates each case independently. The final
reports match every status in the reviewed fork baseline.

| Profile | Previous passes | Current passes | Unsupported | Failed, missing or errored |
| --- | ---: | ---: | ---: | ---: |
| FEEL | 2,042 | 2,042 | 18 Java cases | 0 |
| DMN | 1,485 | 1,501 | 0 | 0 |

The new corpus adds 12 implicit conversion cases and four multiple import
cases. No cases were removed. Both packages passed coverage, documentation,
archive inspection and clean-consumer checks. Publication remains separate.

## Reviewed history

The reviewed Boxic base is `0eaeb0c3e16fa0e85533f063a0198ad7daf71683`.
Each row counts only the commits newly introduced at that step.

| Step | Source | Reviewed tip | Commits |
| --- | --- | --- | ---: |
| 1 | Decimal update and [#6](https://github.com/jankowski-eng/boxic/pull/6), [#7](https://github.com/jankowski-eng/boxic/pull/7), [#8](https://github.com/jankowski-eng/boxic/pull/8) | `345d221bd5cca898e9ab1d8af5156e9974b3f521` | 12 |
| 2 | [#9](https://github.com/jankowski-eng/boxic/pull/9) | `dd65f5183333ba17eb5c355b58beca73fe8d2449` | 8 |
| 3 | [#1](https://github.com/jankowski-eng/boxic/pull/1) | `84a0524c293ae26bd22ac935e9a8c22fa85104c7` | 5 |
| 4 | [#3](https://github.com/jankowski-eng/boxic/pull/3) | `0331e670514b77bac0251c5d5daa32003048a5fb` | 1 |

Skip #2, #4 and #5. Their changes are already in #6 and #7. The DMN 1.6
branch splits off after #7. Merge the tips in order to preserve authorship
and shared history. A trial merge found conflicts only in step 4.

## Prepare

- [x] Start from a clean checkout. Use Elixir 1.20.0 and OTP 29.0.1 from
      `.tool-versions`. Fetch the reviewed branches and create a local branch.

```bash
git fetch origin main
git fetch https://github.com/jankowski-eng/boxic.git \
  refs/pull/9/head:refs/remotes/jankowski-review/pr-9 \
  refs/pull/3/head:refs/remotes/jankowski-review/pr-3
git switch -c integration/dmn-16 origin/main
git log --oneline 0eaeb0c..HEAD
git rev-list --count --no-merges dd65f51 0331e67 ^0eaeb0c
```

- [x] Review any new upstream changes. Confirm the count is 26. Use the
      pinned commits below even if the fork branches advance.
- [x] Run the package tests before and after each merge and the complete
      umbrella suite on the combined branch. Keep integration fixes separate.

## 1. Input handling and FEEL results

```bash
git merge --no-ff 345d221 -m "Merge Decimal update and Boxic fork PRs 6 through 8"
```

- [x] Verify the updated Decimal floor of 3.2.1 and lockfile. Exercise invalid
      literals, malformed ASTs, overflow, external functions and invalid DMN inputs.
- [x] Adopt tagged results from `Duration.scale/2` and `Duration.add_to_datetime/2`.
      Check all callers and document the new contracts.
- [x] Verify variadic aggregates, empty aggregates and three-valued unary tests.
      An undecidable test must leave the rule unmatched without raising.

## 2. Equality, ordering and ranges

```bash
git merge --no-ff dd65f51 -m "Merge Boxic fork PR 9 for FEEL comparison semantics"
```

- [x] Run the equality, ordering, unary-test and Table 78 range suites.
      Include nested values, temporal comparisons and open range endpoints.
- [x] Run the implemented FEEL and DMN profiles against the original
      `0dbcaf9b` baselines using the commands below. Save the reports before
      changing the corpus. Expect 2,042 FEEL passes, 18 known Java exceptions
      and 1,485 DMN passes.

## 3. DMN 1.6 core and TCK

```bash
git merge --no-ff 84a0524 -m "Merge Boxic fork PR 1 for DMN 1.6 and the updated TCK"
```

- [x] Check automatic merges in the parser, evaluator and built-ins. Test
      direct business knowledge model calls, singleton conversions and result
      type mismatches returning null alongside the input errors from step 1.
- [x] Verify the new TCK pin `0456e1a2`, notices, CI and nightly workflows.
      Run the new profiles and inspect case-level changes against step 2.
      Account for the 16 additional DMN cases. Investigate any lost coverage.
- [x] Correct the hard-coded DMN 1.4 label in
      `apps/boxic_dmn_tck/lib/boxic/dmn/tck/reporter.ex`. Test the target
      version in generated reports. Describe partial DMN 1.6 support accurately
      in the READMEs, including limitations around strict/lenient modes,
      type constraints and unnamed imports.

## 4. B-FEEL and conflict resolution

```bash
git merge --no-ff --no-commit 0331e67
git diff --name-only --diff-filter=U
```

- [x] In `apps/boxic_dmn/lib/boxic/dmn/evaluator.ex`, keep the argument
      validation and fallback clauses from #8. Pass `model_context(model, %{})`
      to the successful decision-service invocation. Check direct decision,
      service and business knowledge model entry points for dialect propagation.
- [x] In `apps/boxic_feel/lib/boxic_feel.ex`, keep the options argument and
      dialect helpers from #3. Validate UTF-8 before dispatching unary tests
      with `with_dialect(context, opts)`. Preserve the tagged syntax error.
- [x] Stage the resolved files, run `git diff --cached --check` and the tests,
      then commit the merge. Add focused regression cases for both resolutions.
- [x] Pair FEEL and B-FEEL tests for null comparisons, empty aggregates,
      ranges, nested functions and decision tables. Test invalid UTF-8 in
      both dialects and verify one evaluation cannot affect the next.
      The fork's TCK corpus lacks dedicated B-FEEL coverage.

## 5. Finish integration and verify

- [x] Add decision-table tests for `ANY`, `PRIORITY` and `OUTPUT ORDER`
      with numerically equivalent outputs such as `1` and `1.0`. Use shared
      FEEL equality where native equality misclassifies values. Only an
      explicit true result counts as an equality match.
- [x] Update both changelogs, package versions and the DMN package's FEEL
      dependency together. Proposed version for both packages is `0.2.0`.
      Document the changed results and API signatures without legacy wrappers.
- [x] Run the following from the umbrella root. For step 2 use `pin=0dbcaf9b`.
      For step 3 and the final check use `pin=0456e1a2`.

```bash
pin=0456e1a2
bash scripts/verify_tck_pin.sh
mkdir -p "artifacts/$pin"
for suite in feel dmn; do
  report="artifacts/$pin/$suite-implemented"
  mix tck --suite "$suite" --profile implemented --report "$report" --format both || exit 1
  mix run scripts/check_tck_regression.exs "compatibility/$suite-implemented-$pin.json" "$report.json" || exit 1
done
```

- [x] Require 2,042 FEEL passes with only the 18 known unsupported
      `0076-feel-external-java` cases and 1,501 DMN passes. Require zero
      failures, errors or missing cases in both profiles. Refresh the new
      CSV and JSON reports with correct metadata only after checking results
      against the reviewed baselines.
- [x] Run the [release checklist](RELEASE_CHECKLIST.md) quality, coverage,
      docs, archive inspection and clean-consumer checks. Check OTP 27.3 and 29.0.1 locally.
- [x] Confirm `git merge-base --is-ancestor dd65f51 HEAD` and
      `git merge-base --is-ancestor 0331e67 HEAD` both succeed.

Merge the integration PR with a merge commit once CI passes. Keep Hex
publication separate.
