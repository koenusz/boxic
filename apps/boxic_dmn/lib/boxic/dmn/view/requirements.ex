defmodule Boxic.DMN.View.Requirements do
  @moduledoc false
  import Boxic.DMN.XML.Nodes
  import Boxic.DMN.View.Markup

  @nodes ~w(decision inputData businessKnowledgeModel knowledgeSource decisionService textAnnotation group)
  @links %{
    "informationRequirement" => "Information",
    "knowledgeRequirement" => "Knowledge",
    "authorityRequirement" => "Authority"
  }

  # Each figure is a partial DRD under §6.2.4. A service is expanded in its
  # own figure and shown collapsed when invoked by another element.
  def render(root, anchors, documents) do
    nodes = Enum.filter(children(root), &(kind(&1) in @nodes))
    ns = attr(root, "namespace")
    allowed = [ns | Enum.map(all(root, "import"), &attr(&1, "namespace"))]

    index =
      for {namespace, document} <- Map.take(documents, allowed),
          node <- children(document),
          kind(node) in @nodes,
          id = attr(node, "id"),
          into: %{},
          do: {{namespace, id}, node}

    env = %{
      index: index,
      namespace: ns,
      labels: labels(root),
      anchors: anchors
    }

    used =
      for node <- nodes,
          edge <- links(node),
          {^ns, id} <- [key(href(edge), ns)],
          into: MapSet.new(),
          do: id

    visible =
      Enum.reject(
        nodes,
        &(MapSet.member?(used, attr(&1, "id")) and links(&1) == [] and
            kind(&1) != "decisionService")
      )

    figures =
      Enum.flat_map(visible, &figures(&1, env)) ++
        Enum.map(all(root, "association"), &association(&1, env))

    if figures == [], do: [], else: ["<h2>Decision requirements</h2>", figures]
  end

  defp labels(root) do
    di = one(root, "DMNDI")
    diagram = one(di, "DMNDiagram")

    for item <- children(diagram),
        kind(item) in ["DMNShape", "DMNEdge"],
        label = one(one(item, "DMNLabel"), "Text"),
        id = label_key(item, diagram, di, root),
        into: %{},
        do: {id, value(label)}
  end

  # A foreign QName can share the local id of an unrelated element.
  defp label_key(item, diagram, di, root) do
    case String.split(String.trim(attr(item, "dmnElementRef")), ":", parts: 2) do
      [id] ->
        {attr(root, "namespace"), id}

      [prefix, id] ->
        ns = Enum.find_value([item, diagram, di, root], &attr(&1, "xmlns:" <> prefix))
        if ns, do: {ns, id}
    end
  end

  defp edge_label(node, env) do
    case Map.fetch(env.labels, {env.namespace, attr(node, "id")}) do
      {:ok, text} -> ["<figcaption>", escape(text), "</figcaption>"]
      :error -> []
    end
  end

  defp label(node, env),
    do: escape(Map.get(env.labels, {env.namespace, attr(node, "id")}, name(node)))

  defp links(node), do: Enum.filter(children(node), &Map.has_key?(@links, kind(&1)))

  defp figures(node, env) do
    case {kind(node), links(node)} do
      {"decisionService", _} -> [expanded(node, env)]
      {_, []} -> [["<figure class=single>", shape(node, env, false), "</figure>"]]
      {_, edges} -> Enum.map(edges, &edge(&1, node, length(edges) > 1, env))
    end
  end

  defp key(href, ns) do
    case String.split(href, "#", parts: 2) do
      ["", id] -> {ns, id}
      [namespace, id] -> {namespace, id}
      [id] -> {ns, id}
    end
  end

  # Logic links belong to the displayed document. A foreign decision
  # must never link to an identical local subtree.
  defp lookup({ns, _id} = key, env) do
    case env.index[key] do
      nil -> nil
      node when ns == env.namespace -> {node, env}
      node -> {node, %{env | namespace: ns, anchors: %{}}}
    end
  end

  defp href(edge) do
    ref = Enum.find(children(edge), &String.starts_with?(kind(&1), "required"))
    attr(ref, "href") || ""
  end

  defp association(node, env) do
    direction = attr(node, "associationDirection") || "None"
    from = attr(one(node, "sourceRef"), "href") || ""
    to = attr(one(node, "targetRef"), "href") || ""

    [
      "<figure class=edge>",
      edge_label(node, env),
      endpoint(from, env),
      ~s|<svg class=arrow role=img aria-label="Association #{escape(direction)}" viewBox="0 0 100 40"><path d="M1 20 H99" stroke="currentColor" stroke-dasharray="2 4"/>|,
      if(direction == "Both",
        do: ~s|<path d="M10 13 L1 20 L10 27" fill="none" stroke="currentColor"/>|,
        else: []
      ),
      if(direction in ["Both", "One"],
        do: ~s|<path d="M90 13 L99 20 L90 27" fill="none" stroke="currentColor"/>|,
        else: []
      ),
      "</svg>",
      endpoint(to, env),
      "</figure>"
    ]
  end

  defp endpoint(ref, env) do
    case lookup(key(ref, env.namespace), env) do
      nil -> ["<code>", escape(ref), "</code>"]
      {node, scope} -> shape(node, scope, links(node) != [])
    end
  end

  defp edge(edge, target, partial, env) do
    kind = @links[kind(edge)]
    href = href(edge)

    case lookup(key(href, env.namespace), env) do
      nil ->
        [
          "<figure class=single>",
          edge_label(edge, env),
          shape(target, env, true),
          "</figure><p>Unresolved ",
          kind,
          " requirement <code>",
          escape(href),
          "</code> for ",
          label(target, env),
          "</p>"
        ]

      {source, scope} ->
        [
          "<figure class=edge>",
          edge_label(edge, env),
          shape(source, scope, links(source) != []),
          arrow(kind),
          shape(target, env, partial),
          "</figure>"
        ]
    end
  end

  defp arrow(kind) do
    head =
      case kind do
        "Information" ->
          ~s(<path d="M88 14 L100 20 L88 26Z"/>)

        "Knowledge" ->
          ~s(<path d="M90 13 L99 20 L90 27" fill="none" stroke="currentColor" stroke-width="2"/>)

        "Authority" ->
          ~s(<circle cx="95" cy="20" r="5"/>)
      end

    dash = if kind == "Information", do: "", else: ~s( stroke-dasharray="6 4")

    [
      "<svg class=arrow role=img aria-label=\"",
      kind,
      " requirement\" viewBox=\"0 0 100 40\">",
      "<path d=\"M0 20 H98\" stroke=\"currentColor\" stroke-width=\"1.7\"",
      dash,
      "/>",
      head,
      "</svg>"
    ]
  end

  defp shape(node, env, partial) do
    type = kind(node)

    [
      "<div class=\"shape ",
      type,
      "\">",
      outline(type),
      "<span>",
      shape_text(node, env),
      "</span>",
      if(partial, do: "<b aria-label=\"Other requirements hidden\">…</b>", else: []),
      if(type == "decisionService", do: "<i>+</i>", else: []),
      "</div>"
    ]
  end

  defp shape_text(node, env) do
    case {kind(node), Map.get(env.anchors, node)} do
      {"textAnnotation", _} -> escape(text(node))
      {_, nil} -> label(node, env)
      {_, anchor} -> ["<a href=#", anchor, ">", label(node, env), "</a>"]
    end
  end

  defp outline("businessKnowledgeModel"), do: svg("M8 0 H100 V78 L92 100 H0 V22Z")
  defp outline("knowledgeSource"), do: svg("M0 0 H100 V88 Q75 68 50 88 T0 88Z")
  defp outline(_), do: []

  defp svg(path),
    do: [
      "<svg aria-hidden=true viewBox=\"0 0 100 100\" preserveAspectRatio=none><path vector-effect=non-scaling-stroke d=\"",
      path,
      "\"/></svg>"
    ]

  defp expanded(node, env) do
    output = references(node, "outputDecision", env)
    inside = references(node, "encapsulatedDecision", env) -- output

    [
      "<figure class=service><strong>",
      label(node, env),
      "</strong>",
      members(output, env),
      if(inside == [], do: [], else: ["<hr>", members(inside, env)]),
      "</figure>"
    ]
  end

  defp references(node, tag, env) do
    for member <- all(node, tag), uniq: true, do: key(attr(member, "href") || "", env.namespace)
  end

  defp members(refs, env) do
    nodes =
      for {ns, id} = ref <- refs do
        case lookup(ref, env) do
          nil ->
            prefix = if ns == env.namespace, do: "", else: ns
            ["<small>Unresolved decision ", escape(prefix <> "#" <> id), "</small>"]

          {decision, scope} ->
            if kind(decision) == "decision",
              do: shape(decision, scope, links(decision) != []),
              else: "<small>Invalid decision reference</small>"
        end
      end

    ["<div class=members>", nodes, "</div>"]
  end
end
