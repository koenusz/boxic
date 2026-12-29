# Changelog

All notable changes to `boxic_feel` will be documented in this file.

The project follows Semantic Versioning. While the package is below version
1.0.0, breaking changes increment the minor version.

## 0.5.1 - 2026-12-29

- Add `references/2`, `references_ast/2` and opt-in missing-input diagnostics.
- Publish the standard function catalog through `functions/0` and add typed
  expression analysis through `analyze/3`.
- Support per-evaluation host types via `Boxic.FEEL.Extension`. Expose
  scalar inference and extension metadata for editors.
- Add `Boxic.FEEL.parse_unary_tests/2` for context-aware validation of complete
  decision-table entries without evaluation.

## 0.5.0 - 2026-12-29

- Apply DMN 1.6 Table 50 to textual conditionals. Only true selects the
  then branch. Preserve context entry order independently of evaluation.
- Correct singleton function arguments, duration components, interval
  iteration, decimal aggregates and numeric separator handling.

- Bind filters before evaluating predicates and apply DMN 1.6 comparison
  rules to Booleans and strings with trailing NUL characters.
- Correct omitted named arguments, higher-order list calls, decimal
  underflow, large remainders, duration division and zoned arithmetic.
- Accept valid timezone suffixes on XML Schema dates and enforce temporal bounds.
- Support conditional range endpoints and grouped membership expressions.
- Align XPath patterns and replacements with the XPath 2.0 comparison suite.
- Separate duration subtypes and preserve decimal seconds in time literals.
  Numeric time components follow the selected DMN version.
- Infer built-in overloads and expression results in structural type checks.
- Support signed and one-sided range strings. An absent endpoint is
  `:unbounded` in the Elixir range struct and projects to null in FEEL.
- Reject invalid number separators and out-of-bounds substring requests.
  Apply XPath 2.0 pattern and replacement checks across matches, split
  and replace. Include Unicode 15.0 block data for character classes.

- Check nested list, range, context and function types structurally.
  An unmappable type in an instance test now yields null and a diagnostic.
  Typed function parameters support singleton and date conversions.

- **Breaking**. Semantic errors now report diagnostics and generally return
  null. Use `error_mode: :strict` to stop on the first semantic error or
  `:lenient` to continue. Supply `:on_diagnostic` to receive events instead
  of logging them. Unknown evaluation options are rejected.
- Evaluate with 34 significant digits and half-even rounding. Include
  decimal128 subnormal values and avoid binary floating-point conversions
  in roots, powers, log, exp and sample standard deviation. Preserve
  the eight-place log and exp results in the 1.5 profile.
- Compare times with explicit offsets by UTC value and preserve fractional
  seconds when comparing times and date-times. Identity remains distinct.
- Resolve names by token sequence and scope, including Unicode whitespace.
  Use `parse/2` when a name could also be an arithmetic expression.
- Resolve local context dependencies, report cycles, preserve three-valued
  quantification and parse lists of unary tests without splitting strings.
- Expand named built-in signatures, including intervals, sort and time.
- Support named list arguments to count, sum, min, max and mean. Apply
  B-FEEL numeric filtering to named aggregate lists.
- Bind omitted named function arguments to null and support multiple
  bindings in some and every expressions.
- Count and slice Unicode code points in string length and substring.

## 0.4.0 - 2026-12-29

DMN 1.6 additions:

- Add the `...` descendant operator, e.g. `{a: {b: {b: 1}}}...b` evaluates to
  `[{b: 1}, 1]`. It collects matching entries of a context, its nested contexts,
  and contexts nested in lists.
- Add the `value` property for dates, times, date and time values, and both
  duration kinds. A date and time without a zone has no position on the timeline,
  so its `value` is `null`.
- Add single-parameter forms of `round up`, `round down`, `round half up`, and
  `round half down`; the scale defaults to 0.
- Add `date and time(date, time, timezone)`, where `timezone` is an offset or an
  IANA identifier.
- Apply the implicit decimal-to-integer conversion: a fractional rounding scale,
  list position or length, or date and time component is truncated instead of
  producing an error. Time zone offsets remain strict.

B-FEEL, the Business Friendly Enough Expression Language of DMN 1.6 clause 11:

- Add a `:dialect` option (`:feel` or `:b_feel`) to `Boxic.FEEL.evaluate/3`,
  `evaluate_ast/3`, and `evaluate_unary_test/4`. B-FEEL shares FEEL's grammar, but
  `null` only means missing data: boolean operators and built-ins always return
  `true` or `false`, numeric built-ins return `0`, string built-ins return `""`,
  temporal built-ins return the epoch, and collection built-ins return `[]`
  wherever FEEL would return `null`. Arithmetic converts mismatched operands
  (`"a" + 1`, `1 + null`, `duration("P1Y") * null`), and list aggregates ignore
  non-numeric elements.
- Add `Boxic.FEEL.put_dialect/2`, `dialect/1`, and `dialect_for_language/1` so a host
  can select the dialect for a whole model.
- B-FEEL does not emit the warnings the specification suggests, and operations
  that clause 11 does not cover keep their FEEL behavior.

Not yet supported: the strict error-handling mode.

Validation:

- Validate against DMN TCK revision `0456e1a2fa5b9c2382cc7380cc6b95f0031e4793`.
  The FEEL profile is unchanged at 2,042 passing cases, with the same 18
  intentionally unsupported Java cases.

Fixes:

- Return an `:invalid_syntax` error for numeric literals that exceed Decimal128
  limits (more than 34 significant digits, or an exponent beyond +-6144, such as
  `1e-6176`) instead of raising `Decimal.Error`.
- Return `nil` from a unary test whose value is null, instead of raising
  `ArgumentError` when the test is negated (`not([1..10])`). `evaluate_unary_test/3`
  is specified as returning a boolean or `nil`.
- Decide a range test for a value that cannot be compared with the bounds as `null`,
  not by Erlang's term order: `"a" in [1..100]` and `1 in ["a".."z"]` returned
  `false`. Bounds are only compared when both are numbers, strings, booleans, or the
  same kind of temporal value, and the two bound tests combine with three-valued `and`.
- Return an `:invalid_syntax` error for a temporal at-literal with an impossible date or a
  malformed duration (`@"2020-02-30"`, `@"2020-13-45"`, `@"P"`, `@"PT1"`, `@"P1.5D"`),
  instead of raising `CaseClauseError`. `Boxic.FEEL.DateTime.parse/1` returns `:error` for an
  impossible date, as its spec says, rather than `{:error, :invalid_date}`.
- Return an `:invalid_syntax` error for a surrogate in a `\U` escape (`"\U00D800"`), a signed
  `\u` or `\U` escape (`"\u-123"`; `"\u+123"` was accepted), and expression text that is not
  valid UTF-8, instead of raising `ArgumentError` or `FunctionClauseError`.
- Return an `:invalid_ast` error from `evaluate_ast/2` for a context entry, function
  parameter, or `for` binding that is not a pair, for an improper list, and for a named
  argument outside a call, instead of raising `FunctionClauseError`.
- Parse the type after `instance of` as a single type expression. `1 instance of number and
  true`, `[1 instance of number, 2]`, `if 1 instance of number then 1 else 2`, and
  `1 instance of number = true` no longer raise `ArgumentError`, `(1 instance of number)` no
  longer fails to parse, and `1 instance of number and x` no longer reads `number and x` as the
  type.
- Return `null` for an exponentiation without a real result, instead of raising
  `ArithmeticError` or `Decimal.Error`: a negative base with a fractional exponent
  (`(-8) ** (1/3)`), zero to a negative fractional power, and a base, exponent, or result
  that a float cannot hold (`10 ** 308.5`, `1e400 ** 0.5`, `1 ** 1e-400`).
- Return `null` instead of an infinity when arithmetic overflows (`1e6144 * 10`, `10 ** 6145`,
  `2 ** 1000000`, `sum([9e6144, 9e6144])`), and instead of raising `Decimal.Error` when an
  infinity would be subtracted, divided, or multiplied by zero. `number("NaN")` and
  `number("Infinity")` are `null` rather than a `Decimal` that is not a number, and comparing a
  `NaN` that the host supplied is `null` rather than raising.
- Return `null` when a duration is scaled to more than 34 digits (`duration("P1M") * 1e34`,
  `duration("P1D") * 1e300`), or by a factor that is not a number, instead of raising
  `Decimal.Error`. `Boxic.FEEL.Duration.scale/2` now returns `{:ok, duration}` or `:error`.
  The `days`, `hours`, `minutes`, and `seconds` of a very long duration, its text, and its sum
  with a date or time no longer raise either.
- Add a duration to an Elixir `DateTime` in a zone other than UTC with the `Tz` time zone
  database instead of raising `MatchError`. The result is `null` when the shifted wall-clock
  time does not exist or the zone is unknown. `Boxic.FEEL.Duration.add_to_datetime/2` now
  returns `{:ok, datetime}` or `:error`.
- Return a `:type_error` from an external function whose `:float` parameter receives a number
  beyond the range of a float, or that returns a `:char` that is not a Unicode scalar value or a
  `:number` that is not finite, instead of raising `Decimal.Error` or `ArgumentError`. An
  `:integer` parameter takes an integer of any size. A call with named arguments is an
  `:arity_error`, so the host function never receives the evaluator's `{:named_arg, name,
  value}` tuple; this holds for a plain Elixir function in the context as well.

Fixes, so that results match the specification:

- Support the variadic forms `sum(n1, ..., nN)` and `min(c1, ..., cN)`, and accept a
  single non-list argument for `max(c1, ..., cN)`, as the specification defines.
- Return `null` for `sum([])`, `mean([])`, and the standard deviation of fewer than two
  numbers (these returned `0` or an error), and for a range function (`before`, `after`,
  `includes`, ...) with a `null` argument (it returned `false`).
- Compare values with one FEEL equality (Tables 52 and 53) in `=`, `!=`, `in`, the unary tests
  `=` and `!=`, `list contains`, `index of`, `distinct values`, `union`, and `coincides`. A
  date, a duration, a range, or a function in a list or context made the built-ins fail with
  `built-in invocation failed`: `list contains([date("2020-01-01")], date("2020-01-02"))`,
  `list contains([duration("P1D")], duration("PT24H"))`,
  `distinct values([duration("P1D"), duration("PT24H")])`,
  `union([[1..5]], [[1..5]])`, and `coincides(date("2020-01-31"), date("2020-01-31"))`. Lists
  and contexts are compared deeply, numbers by value, and two functions are equal when they are
  the same function. The unary tests `= {a: 1.0}` and `= [1.0, 2]` were false for the numbers
  1 and 2. A time is equal to another time by `=` (same zone, fractional seconds ignored), also
  in the list built-ins. `= 5` and `!= 5` on a string are `null`, as `"a" = 5` is.
- Print a date, time, date and time, duration, or range inside a list or context in `string()`
  (`string([date("2020-01-31")])` is `[@"2020-01-31"]`), instead of failing.
- Order values in one place for `<`, `between`, `in`, the unary tests, the range functions,
  `min`, and `max` (Table 54). A time or date and time without an offset takes the offset of
  the value it is compared with, so `time("10:00:00") < time("11:00:00Z")` is `true` instead of
  `null`; `=` is unchanged. Durations of different kinds, and times in different named zones,
  have no order and give `null` in `in` and the unary tests, where they gave `false`
  (`@"PT1H" in [@"PT0H"..@"P1Y"]`).
- Follow Table 78 in the range functions. `starts([1..10], [1..5])` and
  `started by([1..5], [1..10])` were `true` (the end was not checked), `finishes([1..10],
  [5..10])` and `finished by([5..10], [1..10])` were `true` (the start was not checked),
  `overlaps before([0..5], (0..5))` and `overlaps after((0..5), [0..5])` were `true` (equal
  ends ignored their inclusion), and `overlaps([1..5], [1..5])` was `false`. Date and time
  values, times with an offset, and durations were ordered by Erlang term order: `before(date and
  time("2020-02-01T00:00:00Z"), date and time("2020-01-31T00:00:00Z"))` was `true`,
  `before(@"PT1.5S", @"PT10S")` was `false`, and `includes([@"PT0.5S"..@"PT10S"], @"PT5S")` was
  `false`.
- Return `null` from a range function for operands that have no order (`before(1, "a")`,
  `before([1..2], "a")`, `before({a: 1}, {a: 2})`, `before(date("2020-01-01"), time("10:00:00Z"))`,
  `before(@"P1Y", @"PT2H")`; these were `true` or `false`), and for a range with a `null`
  endpoint (`before([1..null), 100)` was `true`, `includes([1..null), 100)` was `false`),
  as `in` does.
- Let `min` and `max` take strings, dates, times, date and time values, and durations of one
  kind, as Table 75 says ("comparable items"); they accepted numbers only. Items that cannot
  be compared with each other give `null`.
- Decide a comparison unary test as the operator would: `< 5`, `<= 5`, `> 5`, and `>= 5` with a
  `null` input are `null` and not `false`, so `not(< 5)` is `null` and a decision table does
  not match it. `= null` with a `null` input, `!= null` with 5, and `!= 3` with a `null`
  input are `true`; they were `false`. An input that cannot be compared with the bound
  (`< 5` with `"abc"`, `<= 5` with a date) is `null` instead of a `:type_error`. Booleans are
  ordered by the unary tests as by `<`, so `< true` with `false` is `true`.
- `1 in []` is `false`, not `null`.

Security:

- Require `decimal` 3.2.1 or later for fixes to `Decimal.round/3` and
  `Decimal.parse/1` (CVE-2026-97853 and CVE-2026-137152).

## 0.2.0 - 2026-07-24

- Add options-aware expression, AST, and unary-test evaluation with a private
  trusted external-function environment.
- Keep built-ins ahead of registered functions by default, allow explicit host
  opt-in to registered precedence, and redact host exceptions.
- Validate against DMN TCK revision
  `a162739daee85fb28e9d3bec2f306505992dae0f`: 2,042 cases pass and the 18
  Java-specific external-function cases remain explicitly unsupported.

The project follows Semantic Versioning. While the package is below version
1.0.0, breaking changes increment the minor version.

## 0.1.0 - 2026-07-18

- Initial public release.
- Parse and evaluate FEEL expressions with decimal number semantics.
- Support FEEL collections, contexts, ranges, functions, temporal values, and
  Level 3 built-ins.
- Provide an allowlisted Elixir external-function boundary.
- Target DMN 1.4 and use the IANA timezone database through `tz`.
- Validate against DMN TCK revision
  `0dbcaf9b98bc3af4e36d44a7aed95e9e85703a13`.
- Pass 2,042 cases in the pinned FEEL TCK profile, with the 18 Java-specific
  external-function cases reported as intentionally unsupported.
