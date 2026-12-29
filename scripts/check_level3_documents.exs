# Derived examples exercise property preservation, independently of model execution.
alias Boxic.DMN.Document
paths = Path.wildcard("vendor/dmn-tck/TestCases/**/*.dmn")
160 = length(paths)

Enum.each(paths, fn path ->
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
       true <- String.contains?(html, "<summary>Model properties</summary>") do
    :ok
  else
    {:error, reason} ->
      Mix.raise("Property check failed for #{path} #{inspect(reason, limit: 5)}")

    _ ->
      Mix.raise("Property tree changed for #{path}")
  end
end)

IO.puts("Preserved all #{length(paths)} derived DMN 1.6 property trees")
