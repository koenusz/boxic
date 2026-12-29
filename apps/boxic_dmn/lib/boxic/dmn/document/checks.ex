defmodule Boxic.DMN.Document.Checks do
  @moduledoc false
  alias Boxic.DMN.{Compatibility, Diagnostic, Document, RequirementGraph}
  alias Boxic.DMN.XML.Element
  import Boxic.DMN.XML.Nodes

  @drg ~w(decision inputData businessKnowledgeModel decisionService knowledgeSource)
  @logic ~w(literalExpression invocation functionDefinition decisionTable relation context list conditional filter for some every)
  @targets %{
    "requiredInput" => ~w(inputData),
    "requiredDecision" => ~w(decision),
    "requiredKnowledge" => ~w(businessKnowledgeModel decisionService),
    "requiredAuthority" => ~w(knowledgeSource),
    "outputDecision" => ~w(decision),
    "encapsulatedDecision" => ~w(decision),
    "inputDecision" => ~w(decision),
    "inputData" => ~w(inputData),
    "drgElement" => @drg,
    "decisionMaker" => ~w(organizationUnit),
    "decisionOwner" => ~w(organizationUnit),
    "owner" => ~w(organizationUnit),
    "impactedPerformanceIndicator" => ~w(performanceIndicator),
    "impactingDecision" => ~w(decision),
    "decisionMade" => ~w(decision),
    "decisionOwned" => ~w(decision)
  }

  def validate(doc, []), do: validate(doc, imports: %{})

  def validate(doc, imports: imports) when is_map(imports) do
    with {:ok, root} <- read(doc),
         {:ok, roots} <- read_imports(root, imports) do
      index =
        for {ns, tree} <- roots,
            node <- children(tree),
            id = attr(node, "id"),
            into: %{},
            do: {{ns, id}, node}

      errors =
        Enum.flat_map(Enum.sort(roots), fn {ns, tree} ->
          env = %{
            index: index,
            ns: ns,
            language: attr(tree, "expressionLanguage"),
            imports: MapSet.new(all(tree, "import"), &attr(&1, "namespace")),
            aliases: Map.new(all(tree, "import"), &{attr(&1, "namespace"), name(&1)}),
            bkms: MapSet.new(all(tree, "businessKnowledgeModel"), &name/1),
            owner: nil
          }

          walk(tree, [ns], env)
        end) ++ cycles(index)

      if errors == [], do: :ok, else: {:error, errors}
    end
  end

  def validate(_, _), do: {:error, :invalid_options}

  defp read(%Element{} = tree) do
    with {:ok, _} <- Document.render(tree), do: {:ok, tree}
  end

  defp read(xml) when is_binary(xml), do: Document.read(xml)
  defp read(_), do: {:error, :invalid_document}

  defp read_imports(root, imports) do
    Enum.reduce_while(imports, {:ok, %{attr(root, "namespace") => root}}, fn {ns, doc},
                                                                             {:ok, roots} ->
      with {:ok, tree} <- read(doc),
           true <- attr(tree, "namespace") == ns and not Map.has_key?(roots, ns) do
        {:cont, {:ok, Map.put(roots, ns, tree)}}
      else
        false -> {:halt, {:error, :invalid_import_namespace}}
        error -> {:halt, error}
      end
    end)
  end

  defp walk(node, path, env) do
    tag = kind(node)
    env = if tag in @drg and is_nil(env.owner), do: %{env | owner: node}, else: env
    nested = if tag in ["DMNDI", "extensionElements"], do: [], else: children(node)

    checks(tag, node, path, env) ++
      property_checks(node, path) ++
      reference(node, path, env) ++
      Enum.flat_map(Enum.with_index(nested), fn {child, i} ->
        walk(child, path ++ [kind(child), attr(child, "id") || i], env)
      end)
  end

  defp key(href, ns) do
    case String.split(href || "", "#", parts: 2) do
      ["", id] -> {ns, id}
      [other, id] -> {other, id}
      [id] -> {ns, id}
    end
  end

  defp reference(node, path, env) do
    expected = @targets[kind(node)]
    href = attr(node, "href")

    if expected && href do
      {ns, _} = id = key(href, env.ns)

      cond do
        ns != env.ns and not MapSet.member?(env.imports, ns) ->
          issue(
            path,
            :undeclared_import,
            "6.3.3",
            "Declare the referenced namespace as an import."
          )

        is_nil(env.index[id]) ->
          issue(
            path,
            :unresolved_reference,
            "6.3",
            "Supply the referenced element in this document or its imports."
          )

        kind(env.index[id]) not in expected ->
          issue(
            path,
            :wrong_reference_kind,
            "6.3",
            "Expected " <> Enum.join(expected, " or ") <> "."
          )

        true ->
          []
      end
    else
      []
    end
  end

  defp cycles(index) do
    graph =
      for {{ns, _} = id, node} <- index,
          kind(node) in ~w(decision businessKnowledgeModel decisionService),
          into: %{} do
        links =
          for r <- children(node),
              kind(r) in ~w(informationRequirement knowledgeRequirement),
              ref <- children(r),
              kind(ref) in ~w(requiredDecision requiredKnowledge),
              do: ref

        refs = links ++ all(node, "outputDecision") ++ all(node, "encapsulatedDecision")
        {id, Enum.map(refs, &key(attr(&1, "href"), ns))}
      end

    for {:cyclic_requirement, {ns, id}} <- RequirementGraph.check(graph) do
      diagnostic(
        [ns, kind(index[{ns, id}]), id],
        :cyclic_requirement,
        "6.3",
        "A requirement cannot depend on itself."
      )
    end
  end

  defp checks("definitions", node, path, _) do
    vars = for child <- children(node), kind(child) in @drg, var = one(child, "variable"), do: var
    distinct(vars, path) ++ distinct(all(node, "itemDefinition"), path)
  end

  defp checks("inputData", node, path, _) do
    if attr(node, "href"), do: [], else: variable(node, path)
  end

  defp checks("decision", node, path, _) do
    declared = attr(one(node, "variable"), "typeRef")
    result = attr(logic(node), "typeRef")

    variable(node, path) ++
      require_rule(
        is_nil(result) or is_nil(declared) or declared == result,
        path,
        :decision_type_mismatch,
        "7.3.1",
        "Match the expression and decision output types."
      )
  end

  defp checks("businessKnowledgeModel", node, path, _), do: variable(node, path)

  defp checks("decisionService", node, path, _) do
    variable(node, path) ++
      require_rule(
        one(node, "outputDecision"),
        path,
        :missing_service_output,
        "6.3.10",
        "Specify at least one output decision."
      ) ++
      require_rule(
        one(node, "encapsulatedDecision") || one(node, "inputDecision"),
        path,
        :missing_service_boundary,
        "6.3.10",
        "Specify an encapsulated decision or input decision."
      )
  end

  defp checks("authorityRequirement", node, path, env) do
    require_rule(
      kind(env.owner) == "knowledgeSource" or not is_nil(one(node, "requiredAuthority")),
      path,
      :invalid_authority_source,
      "6.2.3",
      "Only knowledge sources may require authority from decisions or input data."
    )
  end

  defp checks(tag, node, path, _) when tag in ~w(itemDefinition itemComponent) do
    choices = Enum.count(~w(typeRef itemComponent functionItem), &one(node, &1))
    base = String.trim(value(one(node, "typeRef")))

    require_rule(
      choices == 1 and (is_nil(one(node, "typeRef")) or base != ""),
      path,
      :invalid_item_definition,
      "7.3.3",
      "Provide one base type, component group or function signature."
    ) ++
      require_rule(
        not prefixed_builtin?(base),
        path,
        :prefixed_builtin_type,
        "7.3.3",
        "Use the unprefixed FEEL built-in type name."
      ) ++
      distinct(all(node, "itemComponent"), path)
  end

  defp checks(tag, node, path, _)
       when tag in ~w(allowedValues typeConstraint inputValues outputValues inputEntry) do
    require_rule(
      is_nil(attr(node, "typeRef")),
      path,
      :unary_test_type_ref,
      "7.3.2",
      "Remove typeRef from unary tests."
    )
  end

  defp checks("functionItem", node, path, _), do: distinct(all(node, "parameters"), path)

  defp checks(tag, node, path, _) when tag in ~w(functionDefinition encapsulatedLogic),
    do: distinct(all(node, "formalParameter"), path)

  defp checks("context", node, path, _) do
    entries = all(node, "contextEntry")
    vars = Enum.map(entries, &one(&1, "variable"))

    distinct(Enum.reject(vars, &is_nil/1), path) ++
      require_rule(
        Enum.all?(Enum.drop(vars, -1)),
        path,
        :unnamed_context_entry,
        "10.2.1.4",
        "Only the last entry can omit its name."
      )
  end

  defp checks("relation", node, path, _) do
    columns = all(node, "column")

    distinct(columns, path) ++
      require_rule(
        Enum.all?(all(node, "row"), &(length(expressions(&1)) == length(columns))),
        path,
        :relation_width,
        "10.2.1.6",
        "Provide a cell for every column."
      )
  end

  defp checks("invocation", node, path, env), do: invocation(node, path, env)

  defp checks("binding", node, path, _),
    do:
      require_rule(
        logic(node),
        path,
        :missing_binding_formula,
        "7.3.7",
        "Provide a binding formula."
      )

  defp checks("decisionTable", node, path, env), do: table(node, path, env.language)
  defp checks(_, _, _, _), do: []

  defp variable(node, path) do
    var = one(node, "variable")

    require_rule(var, path, :missing_variable, "6.3", "Declare the information item.") ++
      require_rule(
        is_nil(var) or kind(node) not in ~w(decisionService businessKnowledgeModel) or
          name(var) == name(node),
        path,
        :invocable_name_mismatch,
        "6.3",
        "Match the variable and invocable names."
      )
  end

  defp property_checks(node, path) do
    for {field, v} <- node.attrs,
        field in ["expressionLanguage", "typeLanguage", "locationURI"],
        {field, v} != {"locationURI", ""},
        not valid_uri?(v) do
      diagnostic(
        path ++ [field],
        :invalid_uri,
        "6.3",
        "Specify a URI without whitespace or invalid percent escapes."
      )
    end
  end

  defp valid_uri?(value) do
    value != "" and not Regex.match?(~r/\s|%(?![0-9a-fA-F]{2})/u, value) and
      match?({:ok, _}, URI.new(value))
  end

  defp prefixed_builtin?(base) do
    case String.split(base, ":", parts: 2) do
      [_, t] ->
        t in (~w(number string boolean date time Any) ++
                ["date and time", "days and time duration", "years and months duration"])

      _ ->
        false
    end
  end

  defp expressions(node), do: Enum.filter(children(node), &(kind(&1) in @logic))
  defp logic(node), do: List.first(expressions(node))

  defp invocation(node, path, env) do
    callee = logic(node)
    params = Enum.map(all(node, "binding"), &one(&1, "parameter"))

    distinct(params, path) ++
      require_rule(callee, path, :missing_callee, "7.3.6", "Specify the called function.") ++
      bindings(callee, params, path, env)
  end

  defp bindings(callee, params, path, env) do
    called = String.trim(text(callee))

    required =
      for link <- all(env.owner, "knowledgeRequirement"),
          ref = one(link, "requiredKnowledge"),
          {ns, _} = id = key(attr(ref, "href"), env.ns),
          target = env.index[id],
          kind(target) == "businessKnowledgeModel",
          qualified_name(env, ns, target) == called,
          do: target

    case required do
      [bkm] ->
        expected = MapSet.new(all(one(bkm, "encapsulatedLogic"), "formalParameter"), &name/1)

        require_rule(
          expected == MapSet.new(params, &name/1),
          path,
          :binding_mismatch,
          "7.3.6",
          "Bind each declared BKM parameter exactly once."
        )

      _ ->
        require_rule(
          not MapSet.member?(env.bkms, called),
          path,
          :missing_knowledge_requirement,
          "7.3.6",
          "Declare a knowledge requirement for the invoked business knowledge model."
        )
    end
  end

  defp qualified_name(env, ns, target) do
    case env.aliases[ns] do
      prefix when is_binary(prefix) and prefix != "" -> prefix <> "." <> name(target)
      _ -> name(target)
    end
  end

  defp table(node, path, language) do
    outputs = all(node, "output")
    rules = all(node, "rule")
    hit = attr(node, "hitPolicy") || "UNIQUE"

    output_checks(outputs, path) ++
      require_rule(rules != [], path, :missing_rules, "10.3.2.10", "Provide at least one rule.") ++
      require_rule(
        is_nil(attr(node, "aggregation")) or (hit == "COLLECT" and length(outputs) == 1),
        path,
        :invalid_aggregation,
        "10.3.2.10",
        "Use aggregation only for single-output COLLECT."
      ) ++
      require_rule(
        hit != "OUTPUT ORDER" or length(outputs) == 1,
        path,
        :compound_output_order,
        "10.3.2.10",
        "OUTPUT ORDER requires one output in the execution profile."
      ) ++
      require_rule(
        hit not in ["PRIORITY", "OUTPUT ORDER"] or Enum.any?(outputs, &one(&1, "outputValues")),
        path,
        :missing_output_priorities,
        "8.2.11",
        "Declare output priorities."
      ) ++
      rule_widths(node, rules, path) ++
      coverage_checks(all(node, "input"), outputs, rules, hit, language, path)
  end

  # Table 46 makes a dash cover the declared domain. Without a domain,
  # null can still take the default. Never execute user logic during validation.
  defp coverage_checks(inputs, outputs, rules, hit, language, path) do
    width = length(inputs)

    universal =
      Enum.count(rules, fn rule ->
        entries = all(rule, "inputEntry")

        length(entries) == width and
          Enum.all?(entries, &(String.trim(text(&1)) == "-" and feel?(&1, language)))
      end)

    {complete, overlap} =
      if universal > 0 and Enum.all?(inputs, &covered_input?(&1, language)) do
        {true, universal > 1}
      else
        {false, false}
      end

    default = Enum.any?(outputs, &one(&1, "defaultOutputEntry"))

    {finite_complete, finite_overlap} =
      if (default and not complete) or (hit == "UNIQUE" and not overlap and length(rules) > 1) do
        finite_coverage(inputs, rules, language)
      else
        {false, false}
      end

    require_rule(
      not (default and (complete or finite_complete)),
      path,
      :default_on_complete_table,
      "10.3.2.10",
      "Remove the default output from a complete decision table."
    ) ++
      require_rule(
        hit != "UNIQUE" or not (overlap or finite_overlap),
        path,
        :overlapping_unique_rules,
        "8.2.11",
        "Remove overlapping rules from the UNIQUE table."
      )
  end

  # Bound the Cartesian product. Unsupported rows cannot contribute to a
  # proof of coverage, but other rows may still prove overlap or completeness.
  defp finite_coverage(inputs, rules, language) do
    domains = Enum.map(inputs, &literal_values(one(&1, "inputValues"), language))

    size =
      Enum.reduce_while(domains, 1, fn domain, n ->
        if domain == [] or n * length(domain) > 1024,
          do: {:halt, 0},
          else: {:cont, n * length(domain)}
      end)

    if size == 0 do
      {false, false}
    else
      rows =
        for rule <- rules,
            entries = all(rule, "inputEntry"),
            length(entries) == length(inputs) do
          Enum.map(entries, fn entry ->
            if String.trim(text(entry)) == "-" and feel?(entry, language),
              do: :any,
              else: literal_values(entry, language)
          end)
        end

      coverage(domains, rows)
    end
  end

  defp coverage([], rows), do: {rows != [], length(rows) > 1}

  defp coverage([domain | rest], rows) do
    Enum.reduce(domain, {true, false}, fn value, {complete, overlap} ->
      hits =
        for [entry | tail] <- rows,
            entry == :any or Enum.any?(entry, &Boxic.FEEL.Semantics.equal?(&1, value)),
            do: tail

      {covered, multiple} = coverage(rest, hits)
      {complete and covered, overlap or multiple}
    end)
  end

  defp literal_values(nil, _), do: []

  defp literal_values(node, language) do
    with true <- feel?(node, language),
         {:ok, {:list, values}} <- Boxic.FEEL.parse("[" <> text(node) <> "]") do
      Enum.reduce_while(values, [], fn
        {:literal, value}, acc -> {:cont, [value | acc]}
        {:unary, :negate, {:literal, %Decimal{} = n}}, acc -> {:cont, [Decimal.negate(n) | acc]}
        _, _ -> {:halt, []}
      end)
    else
      _ -> []
    end
  end

  defp covered_input?(input, language) do
    case one(input, "inputValues") do
      nil ->
        expr = one(input, "inputExpression")

        feel?(expr, language) and
          match?({:ok, {:literal, value}} when not is_nil(value), Boxic.FEEL.parse(text(expr)))

      domain ->
        feel?(domain, language) and String.trim(text(domain)) != ""
    end
  end

  defp feel?(node, language) do
    match?(
      {:ok, _},
      Compatibility.expression_language(:dmn_1_6, language, attr(node, "expressionLanguage"))
    )
  end

  defp rule_widths(node, rules, path) do
    inputs = length(all(node, "input"))
    outputs = length(all(node, "output"))
    annotations = length(all(node, "annotation"))

    Enum.flat_map(Enum.with_index(rules), fn {rule, i} ->
      ok =
        length(all(rule, "inputEntry")) == inputs and length(all(rule, "outputEntry")) == outputs and
          length(all(rule, "annotationEntry")) <= annotations

      require_rule(
        ok,
        path ++ ["rule", i],
        :rule_width,
        "8.3.3",
        "Align rule entries with the declared clauses."
      )
    end)
  end

  defp output_checks([out], path) do
    for field <- ["name", "typeRef"], attr(out, field) do
      diagnostic(
        path ++ ["output", 0, field],
        :single_output_attribute,
        "8.3.2",
        "Omit #{field} on a single output."
      )
    end
  end

  defp output_checks(outputs, path), do: distinct(outputs, path)

  defp distinct(nodes, path) do
    names = Enum.map(nodes, &String.trim(name(&1)))

    require_rule(
      "" not in names and Enum.uniq(names) == names,
      path,
      :invalid_local_names,
      "7.3.4",
      "Supply distinct nonempty names in this scope."
    )
  end

  defp require_rule(ok, path, code, clause, message),
    do: if(ok, do: [], else: issue(path, code, clause, message))

  defp issue(path, code, clause, message), do: [diagnostic(path, code, clause, message)]

  defp diagnostic(path, code, clause, message) do
    %Diagnostic{
      category: :dmn_model,
      source_profile: :dmn_1_6,
      specification: "DMN 1.6",
      clause: clause,
      path: path,
      code: code,
      message: message
    }
  end
end
