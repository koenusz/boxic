defmodule Boxic.DMN.Document.Checks do
  @moduledoc false
  alias Boxic.DMN.{Compatibility, Diagnostic, Document, RequirementGraph}
  alias Boxic.DMN.XML.Element
  alias Boxic.FEEL.Names
  import Boxic.DMN.XML.Nodes

  @drg ~w(decision inputData businessKnowledgeModel decisionService knowledgeSource)
  @logic ~w(literalExpression invocation functionDefinition decisionTable relation context list conditional filter for some every)
  @targets %{
    "sourceRef" => :any,
    "targetRef" => :any,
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
            node <- elements(tree),
            id = attr(node, "id"),
            into: %{},
            do: {{ns, id}, node}

      errors =
        Enum.flat_map(Enum.sort(roots), fn {ns, tree} ->
          env = %{
            index: index,
            ns: ns,
            language: attr(tree, "expressionLanguage"),
            type_language: attr(tree, "typeLanguage"),
            types: type_scope(tree, roots),
            imports: MapSet.new(all(tree, "import"), &attr(&1, "namespace")),
            aliases: Map.new(all(tree, "import"), &{attr(&1, "namespace"), name(&1)}),
            bkms: bkm_names(tree, roots),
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

  def read_imports(root, imports) do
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

  # Associations may target nested DMNElements, including requirements.
  # Geometry and extension IDs do not identify elements in the semantic model.
  defp elements(root) do
    Stream.unfold([root], fn
      [] -> nil
      [node | rest] -> {node, nested(node) ++ rest}
    end)
  end

  defp nested(node) do
    if kind(node) in ["DMNDI", "extensionElements"], do: [], else: children(node)
  end

  defp walk(node, path, env) do
    tag = kind(node)
    env = if tag in @drg and is_nil(env.owner), do: %{env | owner: node}, else: env
    env = %{env | type_language: attr(node, "typeLanguage") || env.type_language}

    checks(tag, node, path, env) ++
      property_checks(node, path) ++
      type_checks(node, path, env) ++
      reference(node, path, env) ++
      Enum.flat_map(Enum.with_index(nested(node)), fn {child, i} ->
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

        expected != :any and kind(env.index[id]) not in expected ->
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
    aliases = for item <- all(node, "import"), name(item) != "", do: Names.key(name(item))

    names =
      for child <- children(node),
          kind(child) in ~w(itemDefinition decision inputData businessKnowledgeModel decisionService),
          do: Names.key(name(child))

    distinct(vars, path) ++
      distinct(all(node, "itemDefinition"), path) ++
      require_rule(
        Enum.uniq(aliases) == aliases and MapSet.disjoint?(MapSet.new(names), MapSet.new(aliases)),
        path,
        :import_name_collision,
        "6.3.3",
        "Use an import name distinct from local declarations and other named imports."
      )
  end

  defp checks("inputData", node, path, env) do
    if attr(node, "href"), do: [], else: feel_variable(node, path, env)
  end

  defp checks("textAnnotation", node, path, _) do
    require_rule(
      media_type?(attr(node, "textFormat") || "text/plain"),
      path,
      :invalid_text_format,
      "6.3.6.3",
      "Specify a MIME type for the text annotation."
    )
  end

  defp checks("decision", node, path, env) do
    declared = attr(one(node, "variable"), "typeRef")
    result = attr(logic(node), "typeRef")

    feel_variable(node, path, env) ++
      require_rule(
        is_nil(result) or is_nil(declared) or Names.key(declared) == Names.key(result),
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

  defp checks("annotation", node, path, _) do
    require_rule(
      String.trim(name(node)) != "",
      path,
      :missing_annotation_name,
      "8.3.2",
      "Name each rule annotation clause."
    )
  end

  defp checks("decisionTable", node, path, env), do: table(node, path, env.language)
  defp checks(_, _, _, _), do: []

  # MIME tokens exclude control characters, whitespace and tspecials.
  # Quoted parameter values may include semicolons and escaped quotes.
  @token ~S|[^\x00-\x20\x7f-\xff()<>@,;:\\"/\[\]?=]+|
  @parameter ~S/"(?:[^"\\\r\n]|\\[^\r\n])*"/
  @media_type ~r/\A#{@token}\/#{@token}(?:[ \t]*;[ \t]*#{@token}=(?:#{@token}|#{@parameter}))*\z/
  defp media_type?(format), do: Regex.match?(@media_type, String.trim(format))

  defp feel_variable(node, path, env) do
    local = attr(logic(node), "expressionLanguage")
    feel = match?({:ok, _}, Compatibility.expression_language(:dmn_1_6, env.language, local))
    var = one(node, "variable")

    variable(node, path) ++
      require_rule(
        not feel or is_nil(var) or Names.key(name(var)) == Names.key(name(node)),
        path,
        :variable_name_mismatch,
        "7.1",
        "Match the FEEL variable to its decision or input data name."
      )
  end

  defp variable(node, path) do
    var = one(node, "variable")

    require_rule(var, path, :missing_variable, "6.3", "Declare the information item.") ++
      require_rule(
        is_nil(var) or kind(node) not in ~w(decisionService businessKnowledgeModel) or
          Names.key(name(var)) == Names.key(name(node)),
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

  @feel_types MapSet.new(
                ~w(number string boolean date time Any Null dateTime dayTimeDuration yearMonthDuration duration) ++
                  ["date and time", "days and time duration", "years and months duration"],
                &Names.key/1
              )

  # A non-DMN import (for example an XML Schema) declares a namespace.
  # Its foreign type system cannot be inspected as a DMN document.
  defp type_scope(tree, roots) do
    local = MapSet.new(all(tree, "itemDefinition"), &Names.key(name(&1)))

    Enum.reduce(all(tree, "import"), {local, MapSet.new()}, fn item, {types, external} ->
      imported = roots[attr(item, "namespace")]

      if attr(item, "importType") == Compatibility.model_namespace(:dmn_1_6) do
        names = MapSet.new(all(imported, "itemDefinition"), &qualified_name(name(item), &1))
        {MapSet.union(types, names), external}
      else
        {types, MapSet.put(external, Names.key(name(item)))}
      end
    end)
  end

  defp type_checks(node, path, env) do
    type =
      if kind(node) == "typeRef",
        do: value(node),
        else: attr(node, "typeRef") || attr(node, "outputTypeRef")

    if type && env.type_language in [nil, "https://www.omg.org/spec/DMN/20240513/FEEL/"] do
      check_type(String.trim(type), path, env.types)
    else
      []
    end
  end

  defp external_type?(type, external) do
    case String.split(type, [".", ":"], parts: 2) do
      [prefix, local] when prefix != "" and local != "" ->
        MapSet.member?(external, Names.key(prefix))

      [local] when local != "" ->
        MapSet.member?(external, [])

      _ ->
        false
    end
  end

  defp check_type(type, path, {declared, external}) do
    key = Names.key(type)

    cond do
      MapSet.member?(@feel_types, key) or MapSet.member?(declared, key) ->
        []

      external_type?(type, external) ->
        []

      MapSet.member?(@feel_types, Names.key(List.last(String.split(type, ":", parts: 2)))) ->
        issue(
          path,
          :prefixed_builtin_type,
          "7.3.3",
          "Use the unprefixed FEEL built-in type name."
        )

      true ->
        issue(
          path,
          :unresolved_type,
          "7.3.3",
          "Use a built-in type or declare the local or imported type."
        )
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

  defp bkm_names(tree, roots) do
    own = MapSet.new(all(tree, "businessKnowledgeModel"), &Names.key(name(&1)))

    for item <- all(tree, "import"),
        document = roots[attr(item, "namespace")],
        bkm <- all(document, "businessKnowledgeModel"),
        into: own,
        do: qualified_name(name(item), bkm)
  end

  defp bindings(callee, params, path, env) do
    called = Names.key(text(callee))

    required =
      for link <- all(env.owner, "knowledgeRequirement"),
          ref = one(link, "requiredKnowledge"),
          {ns, _} = id = key(attr(ref, "href"), env.ns),
          target = env.index[id],
          kind(target) == "businessKnowledgeModel",
          qualified_name(env.aliases[ns], target) == called,
          do: target

    case required do
      [bkm] ->
        expected =
          MapSet.new(all(one(bkm, "encapsulatedLogic"), "formalParameter"), &Names.key(name(&1)))

        require_rule(
          expected == MapSet.new(params, &Names.key(name(&1))),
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

  defp qualified_name(prefix, target) when prefix in [nil, ""], do: Names.key(name(target))
  defp qualified_name(prefix, target), do: Names.key(prefix <> "." <> name(target))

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

  defp coverage_checks(inputs, outputs, rules, hit, language, path) do
    default = Enum.any?(outputs, &one(&1, "defaultOutputEntry"))
    unique = hit == "UNIQUE" and length(rules) > 1

    {complete, overlap} =
      if default or unique,
        do: Document.TableCoverage.analyze(inputs, rules, language),
        else: {false, false}

    require_rule(
      not (default and complete),
      path,
      :default_on_complete_table,
      "10.3.2.10",
      "Remove the default output from a complete decision table."
    ) ++
      require_rule(
        not (unique and overlap),
        path,
        :overlapping_unique_rules,
        "8.2.11",
        "Remove overlapping rules from the UNIQUE table."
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
    names = Enum.map(nodes, &Names.key(name(&1)))

    require_rule(
      [] not in names and "" not in names and Enum.uniq(names) == names,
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
