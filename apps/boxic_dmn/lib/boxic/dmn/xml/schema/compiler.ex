defmodule Boxic.DMN.XML.Schema.Compiler do
  @moduledoc false
  import Boxic.DMN.XML.Nodes
  alias Boxic.DMN.XML.Tree

  # Used before the normalized loader interns any XML names as atoms.
  def vocabulary(paths) do
    sources = Enum.map(paths, &File.read!/1)

    for tag <- ["element", "attribute"], into: %{} do
      pattern = Regex.compile!("<xsd:#{tag}\\b[^>]*\\bname=\"([^\"]+)\"")

      names =
        for xml <- sources,
            [name] <- Regex.scan(pattern, xml, capture: :all_but_first),
            into: %{},
            do: {name, true}

      {tag, names}
    end
  end

  # Only the bundled, qualified-element/unqualified-attribute XSD families
  # are inputs. Imports are linked by namespace, never by fetching a URI.
  def compile(paths) do
    schemas = Enum.map(paths, &read/1)
    namespaces = Enum.map(schemas, & &1.uri)

    for s <- schemas, import_node <- all(s.root, "import") do
      true = attr(import_node, "namespace") in namespaces
    end

    elements =
      for s <- schemas, e <- all(s.root, "element"), into: %{} do
        {{s.uri, name(e)},
         %{type: type(e, s), abstract: abstract?(e), parent: ref(e, "substitutionGroup", s)}}
      end

    types =
      for s <- schemas,
          t <- children(s.root),
          kind(t) in ["complexType", "simpleType"],
          into: %{} do
        {{s.uri, name(t)}, definition(t, s)}
      end

    %{elements: elements, types: Map.new(types, fn {key, t} -> {key, inherit(t, types)} end)}
  end

  defp read(path) do
    {:ok, root} = Tree.parse(File.read!(path))
    "qualified" = attr(root, "elementFormDefault")
    true = attr(root, "attributeFormDefault") in [nil, "unqualified"]
    check_vocabulary(root)
    %{root: root, uri: attr(root, "targetNamespace"), bindings: Map.new(root.attrs)}
  end

  # Fail the build on new schema constructs until the compiler handles them.
  @supported ~w(schema annotation documentation import element attribute complexType simpleType
    complexContent extension restriction sequence choice any anyAttribute enumeration minInclusive maxInclusive)
  @attributes ~w(substitutionGroup namespace minOccurs targetNamespace maxOccurs abstract base
    name use default ref elementFormDefault attributeFormDefault processContents schemaLocation value type)
  defp check_vocabulary(node) do
    for {key, _} <- node.attrs do
      unless key in @attributes or key == "xmlns" or String.starts_with?(key, "xmlns:") do
        raise "Unsupported schema attribute #{key} on #{node.name}"
      end
    end

    true = kind(node) in @supported

    if kind(node) in ["sequence", "choice"] do
      true = attr(node, "maxOccurs") in [nil, "1"]
      true = kind(node) == "choice" or attr(node, "minOccurs") in [nil, "1"]
    end

    true = attr(node, "minOccurs") in [nil, "0", "1"]
    true = attr(node, "maxOccurs") in [nil, "1", "unbounded"]

    if kind(node) in ["any", "anyAttribute"] do
      "##other" = attr(node, "namespace")
      "lax" = attr(node, "processContents")
    end

    Enum.each(children(node), &check_vocabulary/1)
  end

  defp ref(node, key, s) do
    if value = attr(node, key) do
      case String.split(value, ":") do
        [prefix, local] -> {Map.fetch!(s.bindings, "xmlns:" <> prefix), local}
        [local] -> {Map.fetch!(s.bindings, "xmlns"), local}
      end
    end
  end

  defp type(node, s), do: ref(node, "type", s) || definition(one(node, "complexType"), s)
  defp abstract?(node), do: attr(node, "abstract") == "true"

  defp definition(%{name: "xsd:simpleType"} = node, s) do
    r = one(node, "restriction")

    case ref(r, "base", s) do
      {_, "string"} -> {:enum, Enum.map(all(r, "enumeration"), &attr(&1, "value"))}
      {_, "int"} -> {:integer, bound(r, "minInclusive"), bound(r, "maxInclusive")}
    end
  end

  defp definition(node, s) do
    body = one(one(node, "complexContent"), "extension") || node
    attrs = Map.new(all(body, "attribute"), fn a -> {name(a), ref(a, "type", s)} end)
    required = for a <- all(body, "attribute"), attr(a, "use") == "required", do: name(a)
    particles = for p <- children(body), kind(p) in ["sequence", "choice"], do: particle(p, s)

    %{
      base: ref(body, "base", s),
      abstract: abstract?(node),
      attrs: attrs,
      required: required,
      wildcard: if(one(body, "anyAttribute"), do: s.uri),
      particles: List.flatten(particles)
    }
  end

  defp bound(r, key), do: String.to_integer(attr(one(r, key), "value"))

  defp inherit(%{base: base} = t, types) when not is_nil(base) do
    parent = inherit(Map.fetch!(types, base), types)

    %{
      t
      | attrs: Map.merge(parent.attrs, t.attrs),
        required: parent.required ++ t.required,
        wildcard: t.wildcard || parent.wildcard,
        particles: parent.particles ++ t.particles
    }
  end

  defp inherit(t, _), do: t

  # Each choice in these schemas has disjoint first elements. Compile
  # alternatives as lists so a nested sequence stays a single alternative.
  defp particle(node, s) do
    case kind(node) do
      "sequence" -> Enum.flat_map(children(node), &particle(&1, s))
      "choice" -> [{:choice, Enum.map(children(node), &particle(&1, s)), optional?(node)}]
      "any" -> [slot(node, {:other, s.uri})]
      "element" -> [slot(node, element(node, s))]
      "annotation" -> []
    end
  end

  defp optional?(node), do: attr(node, "minOccurs") == "0"

  defp slot(node, term),
    do: {:slot, term, optional?(node), attr(node, "maxOccurs") == "unbounded"}

  defp element(node, s) do
    if target = ref(node, "ref", s),
      do: {:ref, target},
      else: {:local, {s.uri, name(node)}, type(node, s)}
  end
end
