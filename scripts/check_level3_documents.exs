# Derived examples exercise property preservation, independently of model execution.
alias Boxic.DMN.Document
paths = Path.wildcard("vendor/dmn-tck/TestCases/**/*.dmn")
160 = length(paths)

documents =
  Enum.map(paths, fn path ->
    xml =
      Enum.reduce(["MODEL", "FEEL"], File.read!(path), fn kind, xml ->
        String.replace(
          xml,
          "https://www.omg.org/spec/DMN/20230324/#{kind}/",
          "https://www.omg.org/spec/DMN/20240513/#{kind}/"
        )
      end)

    with {:ok, tree} <- Document.read(xml),
         {:ok, encoded} <- Document.render(tree),
         {:ok, ^tree} <- Document.read(encoded),
         {:ok, html} <- Boxic.DMN.View.html(tree),
         true <- String.contains?(html, "<header>"),
         false <- String.contains?(html, "<details") do
      {path, tree}
    else
      {:error, reason} ->
        Mix.raise("Property check failed for #{path} #{inspect(reason, limit: 5)}")

      _ ->
        Mix.raise("Property tree changed for #{path}")
    end
  end)

IO.puts("Preserved all #{length(paths)} derived DMN 1.6 property trees")

# Supply only sibling documents, as in the TCK evaluator. Validate each
# namespace group once, retaining diagnostics for every source document.
findings =
  documents
  |> Enum.group_by(fn {path, _} -> Path.dirname(path) end)
  |> Enum.flat_map(fn {_dir, group} ->
    by_namespace =
      Map.new(group, fn {path, tree} ->
        {Boxic.DMN.XML.Nodes.attr(tree, "namespace"), {path, tree}}
      end)

    true = map_size(by_namespace) == length(group)
    [{_, root} | siblings] = group

    imports =
      Map.new(siblings, fn {_, tree} -> {Boxic.DMN.XML.Nodes.attr(tree, "namespace"), tree} end)

    case Document.validate(root, imports: imports) do
      :ok ->
        []

      {:error, errors} ->
        for %{path: [ns | _], code: code} <- errors do
          {path, _} = Map.fetch!(by_namespace, ns)
          {Path.basename(path), code}
        end
    end
  end)
  |> Enum.frequencies()

# The derived corpus retains incomplete authoring examples and negative tests.
# These findings are independent of whether the evaluation assertions pass.
expected = %{
  {"0031-user-defined-functions.dmn", :invalid_item_definition} => 4,
  {"0082-feel-coercion.dmn", :binding_mismatch} => 1,
  {"0082-feel-coercion.dmn", :missing_service_boundary} => 3,
  {"0085-decision-services.dmn", :missing_service_boundary} => 4,
  {"0092-feel-lambda.dmn", :missing_service_boundary} => 1,
  {"0110-outputOrder-hitpolicy.dmn", :compound_output_order} => 1,
  {"1120-feel-duration-function.dmn", :invalid_item_definition} => 12,
  {"1130-feel-interval.dmn", :missing_service_boundary} => 2,
  {"1157-implicit-conversions.dmn", :missing_service_boundary} => 3
}

if findings != expected do
  Mix.raise("Unexpected document validation results #{inspect(findings)}")
end

IO.puts("Verified #{Enum.sum(Map.values(findings))} reviewed document diagnostics")
