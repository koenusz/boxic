defmodule Boxic.DMN.View do
  @moduledoc """
  Standalone, script-free HTML for DMN 1.6 documents. Each requirement is
  a partial diagram. A service has a separate expanded diagram. Layout is
  generated and shape and edge label overrides come from the first DMNDI
  diagram. Select a decision or knowledge model with logic to jump to its
  boxed expression.

  Logic uses nested boxed expressions and rules as rows. The properties
  section displays the root document's serialized property tree. Supply
  declared imports by namespace to render their referenced shapes.
  Missing references stay unresolved. No resources are fetched.
  """
  alias Boxic.DMN.Document
  alias Boxic.DMN.View.{Logic, Requirements}
  alias Boxic.DMN.XML.Element
  import Boxic.DMN.XML.Nodes
  import Boxic.DMN.View.Markup

  @external_resource Path.join(__DIR__, "view/style.css")
  @css File.read!(@external_resource)

  @doc """
  Render an XML binary or an edited document tree after checking its schema.
  Pass related XML binaries or document trees in the same form as
  `Boxic.DMN.Document.validate/2`, for example `imports: %{"urn:prices" => prices}`.
  """
  @spec html(binary() | Element.t(), keyword()) :: {:ok, binary()} | {:error, term()}
  def html(document, opts \\ [])
  def html(document, []), do: html(document, imports: %{})

  def html(xml, opts) when is_binary(xml) do
    with {:ok, root} <- Document.read(xml), do: html(root, opts)
  end

  def html(%Element{} = root, imports: imports) when is_map(imports) do
    with {:ok, xml} <- Document.render(root),
         {:ok, documents} <- Document.Checks.read_imports(root, imports) do
      title = escape(name(root))
      # Use document positions for navigation, never user-provided HTML ids.
      boxes =
        for {node, index} <- Enum.with_index(children(root), 1),
            anchor = "logic-#{index}",
            content = Logic.render(node, anchor),
            content != [],
            do: {node, anchor, content}

      anchors = Map.new(boxes, fn {node, anchor, _} -> {node, anchor} end)
      logic = Enum.map(boxes, &elem(&1, 2))

      page = [
        "<!doctype html><html lang=en><head><meta charset=utf-8><meta name=viewport content=\"width=device-width, initial-scale=1\">",
        "<title>",
        title,
        "</title><style>",
        @css,
        "</style></head><body><main>",
        "<header><small>DMN 1.6</small><h1>",
        title,
        "</h1><p>",
        escape(attr(root, "namespace")),
        "</p></header>",
        Requirements.render(root, anchors, documents),
        if(logic == [], do: [], else: ["<h2>Decision logic</h2>", logic]),
        "<details><summary>Model properties</summary><pre>",
        escape(xml),
        "</pre></details>",
        "</main></body></html>"
      ]

      {:ok, IO.iodata_to_binary(page)}
    end
  end

  def html(_, _), do: {:error, :invalid_options}
end
