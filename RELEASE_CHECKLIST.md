# Release checklist

Use this checklist for `boxic_feel`, `boxic_dmn` and `boxic_money` releases.
Track the broader publication-readiness work in
[`HEX_RELEASE_READINESS_PLAN.md`](HEX_RELEASE_READINESS_PLAN.md).

## DMN schema validation

- [ ] Compare the native validator with `xmllint` using
      `mix run scripts/check_dmn_schema.exs`. Review any disagreement
      against the bundled XSDs. Only this development check needs
      `libxml2-utils` on Debian or Ubuntu.
- [ ] Exercise the staged DMN package with an empty runtime PATH in
      the clean-consumer smoke test. Verify the published FEEL dependency.
- [ ] Run the [Level 3 checks](compatibility/level3/README.md) and review any
      changed native values, diagnostics or comparator allowances.

## Quality gates

- [ ] Record clean source SHA, package versions, toolchain and verified TCK pin.
- [ ] Check model namespaces and dialects independently of report version fields.
      Separate pinned, comparison, derived and native evidence.
- [ ] Require zero failed, missing and error outcomes for the strict release
      profiles. Review unsupported cases, expected-error diagnostics and
      normalization changes separately from supported-scope percentages.
- [ ] Recheck affected [audit findings](compatibility/audit-1.6/README.md)
      and verify the applicable mandatory rules before expanding claims.

Run the static checks from the umbrella root:

```bash
mix quality
mix hex.audit
```

Run coverage and documentation independently for each publishable package:

```bash
(cd apps/boxic_feel && mix test --cover && mix docs --warnings-as-errors)
(cd apps/boxic_dmn && mix test --cover && mix docs --warnings-as-errors)
(cd apps/boxic_money && mix test --cover && mix docs --warnings-as-errors)
```

The initial measured coverage floors are 40% for `boxic_feel` and 50% for
`boxic_dmn`. Raise them as focused tests improve; do not lower them to
accommodate a regression.

Build and inspect all three staged archives. Publish FEEL first when a
dependent package requires a new FEEL version.

```bash
mix run scripts/build_hex_package.exs boxic_feel /tmp/boxic_feel.tar
mix run scripts/build_hex_package.exs boxic_dmn /tmp/boxic_dmn.tar
mix run scripts/build_hex_package.exs boxic_money /tmp/boxic_money.tar
mix run scripts/inspect_hex_package.exs boxic_feel /tmp/boxic_feel.tar
mix run scripts/inspect_hex_package.exs boxic_dmn /tmp/boxic_dmn.tar
mix run scripts/inspect_hex_package.exs boxic_money /tmp/boxic_money.tar
mix run scripts/smoke_test_hex_packages.exs \
  /tmp/boxic_feel.tar /tmp/boxic_dmn.tar /tmp/boxic_money.tar
```

All three packages support Elixir 1.20.x. CI tests the lower supported OTP boundary
on Elixir 1.20.0 / OTP 27.3 and the project toolchain on Elixir 1.20.0 /
OTP 29.0.1.

## Release checks

- [x] `mix format --check-formatted`, `mix compile --warnings-as-errors`, and `mix test` pass.
- [x] Staged Hex package builds succeed:

      mix run scripts/build_hex_package.exs boxic_feel /tmp/boxic_feel.tar
      mix run scripts/build_hex_package.exs boxic_dmn /tmp/boxic_dmn.tar
      mix run scripts/build_hex_package.exs boxic_money /tmp/boxic_money.tar

- [x] All three staged packages pass the clean-consumer smoke test.
- [x] `bash scripts/verify_tck_pin.sh` confirms the vendored corpus and pinned commit.
- [x] Both implemented profiles pass without failed, errored, or missing entries.
- [x] The FEEL profile reports exactly the 18 known unsupported cases from
      `0076-feel-external-java`; the DMN profile reports zero unsupported cases.
- [x] `scripts/check_tck_regression.exs` passes against the tracked FEEL and DMN baselines.
- [x] Fresh CSV and JSON reports are retained with the release artifacts.
- [x] Release notes identify the DMN TCK commit and DMN specification version.
- [x] Release notes list newly supported groups and known unsupported groups.
- [x] Compatibility delta reports are generated for both suites, for example:

      mix run scripts/tck_compatibility_delta.exs previous-feel.json current-feel.json --output feel-delta.md
      mix run scripts/tck_compatibility_delta.exs previous-dmn.json current-dmn.json --output dmn-delta.md

- [x] Package versions and `boxic_dmn`'s compatible `boxic_feel` dependency range are correct.
- [x] Any semantic breaking changes are called out explicitly.
