# A local adaptation. Keep upstream inputs and expectations untouched.
alias Boxic.DMN.TCK.{Loader, Runner}

root = Path.expand("vendor/dmn-tck")
target = Path.expand("artifacts/derived-1.6")
cases = Loader.load_all(root: root)
3561 = length(cases)

for path <- Path.wildcard(Path.join(root, "TestCases/**/*.dmn")) do
  xml =
    Enum.reduce(["MODEL", "FEEL"], File.read!(path), fn kind, xml ->
      String.replace(
        xml,
        "https://www.omg.org/spec/DMN/20230324/#{kind}/",
        "https://www.omg.org/spec/DMN/20240513/#{kind}/"
      )
    end)

  copy = Path.join(target, Path.relative_to(path, root))
  File.mkdir_p!(Path.dirname(copy))
  File.write!(copy, xml)
end

results =
  cases
  |> Enum.map(fn c ->
    %{c | model_path: Path.join(target, Path.relative_to(c.model_path, root))}
  end)
  |> Runner.execute_all()

counts = Enum.frequencies_by(results, & &1.status)
IO.puts("1.6 adaptation against original expectations #{inspect(counts)}")

differences =
  for %{status: :failed, case: c, actual: actual} <- results,
      do: {c.group, c.id, c.expected, actual}

IO.puts("Differences #{inspect(differences)}")
%{passed: 3541, failed: 2, unsupported: 18} = counts

true =
  Enum.all?(results, &(&1.status != :unsupported or &1.case.group == "0076-feel-external-java"))

[
  {"0068-feel-equality", "datetime_003_a", true, false},
  {"0068-feel-equality", "time_005", true, false}
] = Enum.sort(differences)
