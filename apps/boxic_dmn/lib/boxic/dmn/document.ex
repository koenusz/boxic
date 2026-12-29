defmodule Boxic.DMN.Document do
  @moduledoc """
  A property-level editor for DMN 1.6 XML. Use the ordered element tree to
  inspect or create model associations, authority references, annotations and
  other properties outside the normalized evaluator. Attributes and child
  nodes are public fields. Text is represented by `{:text, binary}`.

  Read and render check the packaged XSD. Use `validate/2` to check references
  across explicitly supplied documents and `Boxic.DMN.load_xml/2` for execution.
  Comments, processing instructions and lexical formatting are outside this API.
  """
  alias Boxic.DMN.XML.{Element, Emitter, SchemaValidator, Tree}

  @doc "Build an element with ordered attributes and children. Validate the whole tree with render/1."
  @spec element(String.t(), [{String.t(), String.t()}], [Element.child()]) :: Element.t()
  def element(name, attrs \\ [], children \\ []),
    do: %Element{name: name, attrs: attrs, children: children}

  @doc "Inspect a schema-valid DMN 1.6 definitions document."
  @spec read(binary()) :: {:ok, Element.t()} | {:error, term()}
  def read(xml) do
    with {:ok, root} <- Tree.parse(xml),
         :ok <- definitions_root(root),
         :ok <- SchemaValidator.validate_tree(root, :dmn_1_6),
         do: {:ok, root}
  end

  @doc "Render the edited tree as UTF-8 XML after checking names and schema validity."
  @spec render(Element.t()) :: {:ok, binary()} | {:error, term()}
  def render(%Element{} = root) do
    if valid?(root, 1) do
      xml = Emitter.emit(root, format: :compact, xml_declaration: false) |> IO.iodata_to_binary()
      with {:ok, _} <- read(xml), do: {:ok, xml}
    else
      {:error, :invalid_document}
    end
  rescue
    _ -> {:error, :invalid_document}
  end

  @doc """
  Check a completed DMN 1.6 document against the schema and local metamodel rules.

  Pass XML or an edited tree. Supply referenced documents as a namespace-keyed
  map with `imports: %{"urn:pricing" => pricing_xml}`. No documents are fetched.
  The checks include requirement targets, service boundaries, signatures,
  binding names and table shape. Use `Boxic.DMN.load_xml/2` separately to
  check executability. Incomplete documents can still be read and edited.
  """
  @spec validate(binary() | Element.t(), keyword()) :: :ok | {:error, term()}
  def validate(document, opts \\ []), do: Boxic.DMN.Document.Checks.validate(document, opts)

  @type imported_values_key ::
          {String.t(), String.t() | nil, String.t(), String.t() | nil, String.t()}

  @doc """
  Materialize DMN 1.6 §7.3.5 imported literal sources in a new document tree.

  Supply already selected **expression source text** for each exact key
  `{namespace, locationURI, importType, expressionLanguage, importedElement}`
  from the `importedValues` element. Use `nil` for omitted location or selector
  language. Selectors match verbatim, including whitespace. For example,

      key = {"urn:rules", nil, "application/xml", "urn:xpath", "/rules/price"}
      {:ok, bound} = Document.bind_imported_values(tree, %{key => "amount * 2"})
      :ok = Document.validate(bound)
      {:ok, xml} = Document.render(bound)
      {:ok, model} = Boxic.DMN.load_xml(xml)

  The caller is responsible for selection, provenance, consistency with the
  literal’s expression language, and trust in the supplied code. This operation
  checks the XML and nonblank UTF-8 bindings. It never fetches a resource,
  evaluates selectors or runs the supplied source. The containing literal
  retains its own language. Apply separately to each imported document.
  Missing bindings return `{:error, {:missing_imported_values_binding, key}}`.
  """
  @spec bind_imported_values(Element.t(), %{optional(imported_values_key()) => String.t()}) ::
          {:ok, Element.t()} | {:error, term()}
  def bind_imported_values(tree, bindings),
    do: Boxic.DMN.Document.ImportedValues.bind(tree, bindings)

  defp definitions_root(root) do
    if List.last(String.split(root.name, ":")) == "definitions",
      do: :ok,
      else: {:error, :invalid_definitions_document}
  end

  defp valid?(%Element{} = node, depth) when depth <= 256 do
    name?(node.name) and
      Enum.all?(node.attrs, fn {name, value} -> name?(name) and is_binary(value) end) and
      Enum.all?(node.children, &valid?(&1, depth + 1))
  end

  defp valid?({:text, value}, _), do: is_binary(value)
  defp valid?(_, _), do: false

  # Use XML 1.0 NameStartChar and NameChar, including the middle dot in
  # legal prefixes. The XML parser subsequently checks QName structure.
  @name_start Boxic.FEEL.XPathCharacters.shorthand(?i)
  @name_char Boxic.FEEL.XPathCharacters.shorthand(?c)
  @xml_name Regex.compile!("\\A[#{@name_start}][#{@name_char}]*\\z", "u")
  defp name?(name), do: Regex.match?(@xml_name, name)
end
