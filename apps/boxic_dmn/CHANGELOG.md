# Changelog

All notable changes to `boxic_dmn` will be documented in this file.

The project follows Semantic Versioning. While the package is below version
1.0.0, breaking changes increment the minor version.

## 0.6.1 - 2026-12-29

- Add `Boxic.DMN.expression_languages/1` to inspect effective dialects by
  location, including nested expressions, imports and individual table cells.

## 0.6.0 - 2026-12-29

- Validate DMN 1.5 and 1.6 XML on the BEAM using OTP's SAX parser and
  rules compiled from the bundled schemas. Loading, editing and export
  no longer require `xmllint` or temporary XML files.
- **Breaking change**. For `:xml_schema_invalid`, read `details.reason`
  instead of `details.validator_output`. The external validator error
  `:schema_validator_unavailable` no longer occurs.
- Place `itemDefinition` elements before decisions in both XML versions.
  Earlier releases could accept the reverse order on some libxml2 versions.
- Continue to use `boxic_feel ~> 0.5.0`.

## 0.5.0 - 2026-12-29

- Resolve qualified types and named bindings across imports by FEEL token
  sequence. Check boxed, BKM and service function signatures in scope.
- Preserve declared context and output order and check COLLECT SUM overflow.
- Display supplied imported elements, labels and service partitions in the
  generated view. Validate imported knowledge and XML list whitespace.

- Separate decision evaluation from caller fields and XML IDs. Preserve
  declared service inputs and explicit namespace inputs for imported
  decisions in the DMN 1.5 profile.
- Evaluate relation and compound output rows in dependency order. Honor
  context fields and null predicates in boxed filters.
- Preserve table cell language overrides in evaluation, editing and export.
  Cells declaring a language now use `Boxic.DMN.Model.TableCell`. Cells
  inheriting their language remain strings.
- Validate annotation names, association targets and type references.
  Preserve significant spaces in rendered table headings.
- Preserve XML instance prefixes with `XMLData.qualified_context/2` and
  bind externally selected text with `Document.bind_imported_values/2`.
- Check decision table coverage across supported input partitions and
  render generated diagrams and boxed expressions at narrow widths.
- Check service arguments against the types in their declaring documents.
  Preserve XML prefixes when local names collide in instance data.
- Detect overlapping UNIQUE rules and defaults on complete tables when
  unconditional rules or enumerated input domains establish coverage.
  Limit enumeration to 1,024 combinations.
- Show aligned table domains, diagram labels and links to boxed logic.
  Fit generated diagrams and tables to narrower screens.

- Check completed 1.6 documents with `Document.validate/2`. Diagnose
  invalid requirements, service boundaries, bindings and table structure.
  Loading an executable service without an output now fails.
- Preserve function item signatures including parameter order and result
  types. Resolve qualified FEEL types in their declaring namespace.
  Emit BKM logic before knowledge requirements in schema order.

- **Breaking**. Semantic errors now report diagnostics and generally return
  null. Use `error_mode: :strict` to stop on the first semantic error or
  `:lenient` to continue. Supply `:on_diagnostic` to receive events instead
  of logging them. Unknown evaluation options are rejected.
- Scope imports and memoization by namespace, reject unresolved foreign
  references, and distinguish import cycles from decision cycles.
- Enforce result constraints. Evaluate nested boxed expressions and limit
  FIRST output evaluation to the selected rule.
- Render DMN 1.6 documents as standalone HTML with partial diagrams,
  and boxed logic. Inspect the property tree separately through Document.
- Validate requirements across services and BKMs. Preserve annotations,
  order boxed context dependencies and rank compound priority outputs.
- Validate compound output names, check explicit input domains once per
  column and use FEEL ordering for COLLECT MIN and MAX.
- Check table domains and apply result conversions to evaluated values.
  Use precise temporal equality in 1.6 and retain 1.5 compatibility.
- Reject prohibited single-output attributes when exporting DMN 1.6.
- Add a schema-checked DMN 1.6 property tree and XML instance data mapping.
- Return the declared default or null when no rules match a RULE ORDER
  or OUTPUT ORDER decision table.

## 0.4.1 - 2026-12-29

- Export DMN 1.6 XML without changing the model namespace or B-FEEL declarations.
- Preserve the source version by default. Pass `target_version: "1.6"` to
  `encode_xml/2` or `validate_serializable/2` to upgrade a standalone 1.5 model.
  Downgrades and cross-version imports are rejected.
- Preserve `typeConstraint` text on item definitions and nested components.

## 0.4.0 - 2026-12-29

- Use FEEL equality for `ANY`, `PRIORITY` and `OUTPUT ORDER`. Numeric outputs
  with different decimal scales now match the same priority.

- Validate DMN 1.6 input with the packaged OMG schema. Strict loading requires
  `xmllint`. XML serialization remains limited to DMN 1.5.

DMN 1.6 additions:

- Accept the FEEL language URIs of DMN 1.4 (`20211108`) and DMN 1.6 (`20240513`).
  The B-FEEL URI (`.../20240513/B-FEEL/`) is accepted as well: set it as the
  `expressionLanguage` of the definitions to evaluate the whole model under
  B-FEEL, or on a single literal expression to override the model's language. Under
  B-FEEL the `C+` collect policy sums only numeric outputs and the sum of nothing
  is 0.
- `LiteralExpression.expression_language` is `nil` when the model does not declare
  one, so that the expression inherits the language of the definitions. It used to
  be `"feel"`.
- Implicitly convert a single value used as the `in` expression of a boxed
  filter, `for`, `some`, or `every` into a singleton list. `null` is still a type
  error.
- Evaluate the new FEEL features of `boxic_feel`.
- Apply the DMN 1.6 implicit type conversions to results and context entries:
  a single value converts to a singleton list, a singleton list converts to its
  element (for built-in scalar types and named non-collection types), and a date
  converts to a date and time at UTC midnight. Context entries are converted to
  the type declared on their variable.
- Add `Boxic.DMN.evaluate_bkm/3` to invoke a business knowledge model directly,
  mirroring `evaluate_service/3`.
- Validate against DMN TCK revision `0456e1a2fa5b9c2382cc7380cc6b95f0031e4793`,
  adding the `1157-implicit-conversions` and `1160-multiple-imports` groups. The
  DMN profile passes all 1,501 cases.

Behavior changes:

- A decision, business knowledge model, decision service, or context entry whose
  result cannot be converted to its declared type now evaluates to `nil` instead
  of returning `{:error, {:type_error, type}}`, as DMN 1.6 section 10.3.2.9.4
  specifies. Input data and invocation arguments that do not match their declared
  type are still rejected.
- Function definitions and business knowledge model logic whose `kind` is not
  `FEEL` (Java, PMML, and since DMN 1.6 ONNX) are now reported as
  `:unsupported_expression` instead of having their mapping context evaluated as
  FEEL.

Fixes:

- A decision table input entry that cannot be decided for the input, such as a range
  entry with a null input, no longer raises `CaseClauseError`. The rule does not match.
- A comparison input entry is decided like the operator, so `not(< 5)` no longer matches a
  null input (it is `null`, and the rule does not match), `= null` matches a null input,
  `!= null` matches a number, and `!= 3` matches a null input. An input that cannot be compared
  with the bound (`< 5` with `"abc"`) does not match the rule, where it aborted the whole
  decision with a `:type_error`.
- Report a decision table input expression, input entry, or output entry with an empty or
  missing `<text>` as `{:missing_entry_text, rule_id, :input_entries | :output_entries, index}`
  from `validate/1`, and return an error from `evaluate/3` instead of raising
  `FunctionClauseError`. A table in a business knowledge model is checked when it is invoked.
- Return `{:error, {:unresolved_reference, kind, nil}}` for an information requirement without
  an `href`, instead of raising `FunctionClauseError`.
- Return `{:error, {:type_error, "date and time"}}` for a `date and time` input that is not a
  real date (`"2020-02-30T10:00:00"`), instead of raising `CaseClauseError`.
- Reject `NaN` and the infinities (`"NaN"`, `"Infinity"`, `"inf"`) for a `number` input with
  `{:error, {:type_error, "number"}}`. `Decimal.parse/1` accepts them, and `In > 1` then raised
  `Decimal.Error`.
- Return `{:error, {:invalid_model, model}}`, `{:invalid_decision_name, name}`,
  `{:invalid_context, context}`, `{:invalid_options, options}`, or
  `{:invalid_external_functions, registry}` from `evaluate/3,4`, and `{:invalid_model, model}`,
  `{:invalid_service_name, name}`, or `{:invalid_arguments, arguments}` from
  `evaluate_service/3`, for arguments of the wrong type such as a `nil` model or a context
  that is not a map, instead of raising `FunctionClauseError`.
- Return `null` from a decision that raises a negative number to a fractional power
  (`In ** 0.5` with `In` of `-4`) or overflows, with the corresponding `boxic_feel` fixes,
  instead of raising `ArithmeticError`.

## 0.3.0 - 2026-07-24

- **Breaking:** accept DMN 1.5 (`20230324`) as the sole executable and emitted
  profile; older documents remain available only through best-effort
  inspection.
- Add strict schema/profile/model loading, packaged normative schemas, bounded
  secure XML handling, and stable public diagnostics.
- Replace sibling scanning with declared, confined file imports and explicit
  in-memory import maps/resolvers.
- Centralize definitions/local FEEL language inheritance and preserve omitted
  declarations in the normalized model.
- Add capability-specific validation and decision-service evaluator options.
- Isolate trusted external functions from model input, define built-in
  precedence, and redact host failures.
- Publish the conformance contract and construct capability ledger.
- Validate all 1,485 selected DMN cases against TCK revision
  `a162739daee85fb28e9d3bec2f306505992dae0f` without failures, errors,
  missing cases, or unsupported cases.

## 0.2.0 - 2026-07-19

- Add deterministic DMN 1.4 XML encoding through Boxic.DMN.encode_xml/2.
- Add structured serialization preflight errors and explicit rejection of
  version-mismatched or lossy loaded models.
- Retain the source DMN profile, import declarations, and serialization
  fidelity on normalized models.
- Preserve semantically significant FEEL text whitespace during loading.
- Add immutable, ID-based decision-table authoring operations for cells, rules,
  inputs, outputs, ordering, and hit policies.
- Validate focused generated-document fixtures against the vendored official
  DMN 1.4 schema.
- Add generated-model, injection, XML-code-point, bounded-error, atom-safety,
  deep-recursion, and standalone large-table performance coverage.
- Audit all 69 distinct models in the implemented TCK writer profile: all 69
  are explicitly rejected for their newer DMN namespace, with zero writer
  failures or implicit version conversions.

## 0.1.0 - 2026-07-18

- Initial public release.
- Load and normalize DMN 1.4 XML models.
- Validate model structure, types, and references.
- Evaluate decisions, decision tables, boxed expressions, business knowledge
  models, imports, and decision services.
- Validate against DMN TCK revision
  `0dbcaf9b98bc3af4e36d44a7aed95e9e85703a13`.
- Pass all 1,485 cases in the pinned DMN TCK profile.
