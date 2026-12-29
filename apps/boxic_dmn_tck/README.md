# Boxic DMN TCK

Internal, non-published integration harness for the official DMN Technology
Compatibility Kit.

The upstream repository is vendored at the revision recorded in
`vendor/dmn-tck/PINNED_COMMIT`. The loader reads the official namespaced XML
documents under `vendor/dmn-tck/TestCases`; local replacement fixtures are not
part of the compatibility corpus.

Counts are result nodes. Supported-scope compatibility can reach 100%
even with execution errors. Inspect the error, missing, failed and
unsupported columns separately. An expected-error pass can record a null
without an observed diagnostic. Compare report labels with actual model
namespaces before making version claims. See the
[audit](../../compatibility/audit-1.6/README.md) for measured examples.

Run a focused group from the umbrella root:

```bash
mix tck --group 0001-input-data-string --report artifacts/tck-results.csv
```

The umbrella `mix test` command follows ExUnit with the strict, targeted FEEL
`implemented` profile. The tracked strict baselines currently pass 2,042 FEEL
entries, explicitly report all 18 Java-external-function entries as unsupported
on the Elixir runtime, and pass all 1,501 DMN entries against the pinned corpus.

FEEL and DMN are selected independently:

```bash
mix tck --suite feel --profile implemented
mix tck --suite dmn --profile implemented
mix tck --suite feel --all --soft-fail
mix tck --suite dmn --all --soft-fail
```

Audit the distinct XML-writer profile without evaluating the complete corpus:

```bash
mix tck.writer --profile implemented
```

The writer audit loads each distinct selected DMN model, applies serialization
preflight, writes and reloads supported models, and verifies byte idempotence.
It reports supported, explicitly rejected, and failed counts separately.
The implemented profile selects 74 distinct models at the current pin.
All 74 were rejected at serialization preflight, with zero failed writes.
Native round trips are tested separately.

Run `MIX_ENV=test mix run scripts/check_level3.exs` for the whole pin,
including expected-error diagnostics and case identity checks. See
[Level 3 evidence](../../compatibility/level3/README.md) for the comparison
checkout, native observations and independent comparator checks.

Run a complete, non-blocking compatibility snapshot explicitly:

```bash
mix tck --all --soft-fail --report artifacts/tck-full.csv
```

`--soft-fail` is intended for full-suite visibility while coverage is being
built; direct `mix tck` runs remain strict by default.

Results use the explicit statuses `passed`, `failed`, `unsupported`, `missing`,
and `error`. Unsupported engine behavior must not be counted as passing or
silently skipped.

## Java external functions and the Elixir replacement

The strict FEEL profile includes all 18 entries in the official
`0076-feel-external-java` group and reports each one as `unsupported`. These
cases exercise DMN functions declared with `kind="Java"` or FEEL expressions
such as `function(...) external {java: {...}}`. They require Java class lookup,
Java method-signature resolution, JVM primitive conversions, and reflective
method invocation.

Boxic runs on the BEAM and does not embed a JVM or provide a Java reflection
bridge. Boxic therefore provides an allowlisted Elixir external-function
registry as the platform-native replacement for this integration capability.
It serves the same application-level purpose—calling trusted host-language code
from FEEL and DMN—but it cannot satisfy a test that specifically requires Java
reflection. Boxic consequently keeps the conformance result and the useful
replacement feature separate:

- the 18 entries are selected and visible in strict reports rather than being
  disabled or skipped;
- they do not count as passing or supported coverage;
- they do not reduce compatibility on Boxic's supported scope; and
- incidental parser or expected-error behavior cannot be mistaken for partial
  Java interoperability.

The Elixir replacement supports compile-time registration, typed argument and
return conversion, variadic calls, explicit precedence, structured host errors,
and explicit injection into DMN evaluation. Model text can invoke registered
names but cannot select arbitrary modules or functions. Usage instructions and
complete examples are in the
[Boxic FEEL README](../boxic_feel/README.md#elixir-external-functions).

Supporting the Java group itself in the future would still require an explicit
JVM adapter with a documented trust boundary, class and method allowlisting,
signature and value conversion rules, and deterministic error behavior. Until
such an adapter exists, Java external functions remain intentionally outside
Boxic's supported platform contract.

CI regenerates both strict reports and compares compatibility, suite coverage,
pass counts, and the pinned TCK revision with the tracked baselines. The
scheduled nightly workflow additionally runs the complete corpus in diagnostic
mode and retains CSV/JSON artifacts for 30 days. Release preparation and delta
commands are documented in `RELEASE_CHECKLIST.md` at the repository root.
