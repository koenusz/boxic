# Boxic fork integration plan

Bring the 26 non-merge commits from [jankowski-eng/boxic](https://github.com/jankowski-eng/boxic)
into one integration branch and deliver them through one PR to Boxic's `main`.
Accept breaking changes. Update callers, types, examples and tests directly.
Keep ordinary FEEL as the default and select B-FEEL explicitly or through the model.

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

- [ ] Start from a clean checkout. Use Elixir 1.20.0 and OTP 29.0.1 from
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

- [ ] Review any new upstream changes. Confirm the count is 26. Use the
      pinned commits below even if the fork branches advance.
- [ ] Run `mix deps.get` and `mix cmd mix test` before merging. Repeat after
      each step and resolve failures before proceeding. Keep integration
      fixes in separate commits so reviewers can distinguish them from fork work.

## 1. Input handling and FEEL results

```bash
git merge --no-ff 345d221 -m "Merge Decimal update and Boxic fork PRs 6 through 8"
```

- [ ] Verify the Decimal floor of 3.1.2 and lockfile. Exercise invalid
      literals, malformed ASTs, overflow, external functions and invalid DMN inputs.
- [ ] Adopt tagged results from `Duration.scale/2` and `Duration.add_to_datetime/2`.
      Check all callers and document the new contracts.
- [ ] Verify variadic aggregates, empty aggregates and three-valued unary tests.
      An undecidable test must leave the rule unmatched without raising.

## 2. Equality, ordering and ranges

```bash
git merge --no-ff dd65f51 -m "Merge Boxic fork PR 9 for FEEL comparison semantics"
```

- [ ] Run the equality, ordering, unary-test and Table 78 range suites.
      Include nested values, temporal comparisons and open range endpoints.
- [ ] Run the implemented FEEL and DMN profiles against the original
      `0dbcaf9b` baselines using the commands below. Save the reports before
      changing the corpus. Expect 2,042 FEEL passes, 18 known Java exceptions
      and 1,485 DMN passes.

## 3. DMN 1.6 core and TCK

```bash
git merge --no-ff 84a0524 -m "Merge Boxic fork PR 1 for DMN 1.6 and the updated TCK"
```

- [ ] Check automatic merges in the parser, evaluator and built-ins. Test
      direct business knowledge model calls, singleton conversions and result
      type mismatches returning null alongside the input errors from step 1.
- [ ] Verify the new TCK pin `0456e1a2`, notices, CI and nightly workflows.
      Run the new profiles and inspect case-level changes against step 2.
      Account for the 16 additional DMN cases. Investigate any lost coverage.
- [ ] Correct the hard-coded DMN 1.4 label in
      `apps/boxic_dmn_tck/lib/boxic/dmn/tck/reporter.ex`. Test the target
      version in generated reports. Describe partial DMN 1.6 support accurately
      in the READMEs, including limitations around strict/lenient modes,
      type constraints and unnamed imports.

## 4. B-FEEL and conflict resolution

```bash
git merge --no-ff --no-commit 0331e67
git diff --name-only --diff-filter=U
```

- [ ] In `apps/boxic_dmn/lib/boxic/dmn/evaluator.ex`, keep the argument
      validation and fallback clauses from #8. Pass `model_context(model, %{})`
      to the successful decision-service invocation. Check direct decision,
      service and business knowledge model entry points for dialect propagation.
- [ ] In `apps/boxic_feel/lib/boxic_feel.ex`, keep the options argument and
      dialect helpers from #3. Validate UTF-8 before dispatching unary tests
      with `with_dialect(context, opts)`. Preserve the tagged syntax error.
- [ ] Stage the resolved files, run `git diff --cached --check` and the tests,
      then commit the merge. Add focused regression cases for both resolutions.
- [ ] Pair FEEL and B-FEEL tests for null comparisons, empty aggregates,
      ranges, nested functions and decision tables. Test invalid UTF-8 in
      both dialects and verify one evaluation cannot affect the next.
      The fork's TCK corpus lacks dedicated B-FEEL coverage.

## 5. Finish integration and verify

- [ ] Add decision-table tests for `ANY`, `PRIORITY` and `OUTPUT ORDER`
      with numerically equivalent outputs such as `1` and `1.0`. Use shared
      FEEL equality where native equality misclassifies values. Only an
      explicit true result counts as an equality match.
- [ ] Update both changelogs, package versions and the DMN package's FEEL
      dependency together. Proposed version for both packages is `0.2.0`.
      Document the changed results and API signatures without legacy wrappers.
- [ ] Run the following from the umbrella root. For step 2 use `pin=0dbcaf9b`.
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

- [ ] Require 2,042 FEEL passes with only the 18 known unsupported
      `0076-feel-external-java` cases and 1,501 DMN passes. Require zero
      failures, errors or missing cases in both profiles. Refresh the new
      CSV and JSON reports with correct metadata only after checking results
      against the reviewed baselines.
- [ ] Run the [release checklist](RELEASE_CHECKLIST.md) quality, coverage,
      docs, archive inspection and clean-consumer checks. Verify CI on
      OTP 27.3 and 29.0.1. Attach test summaries and TCK deltas to the PR.
- [ ] Confirm `git merge-base --is-ancestor dd65f51 HEAD` and
      `git merge-base --is-ancestor 0331e67 HEAD` both succeed. Merge the
      integration PR preserving history. Keep Hex publication separate.
