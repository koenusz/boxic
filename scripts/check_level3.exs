# MIX_ENV=test mix run scripts/check_level3.exs [path-to-clean-comparison-checkout]
alias Boxic.DMN.TCK
alias Boxic.DMN.TCK.Regression

pin = "0456e1a2fa5b9c2382cc7380cc6b95f0031e4793"
comparison = "83608b156ec261462f55d9826ea11bc44f3d9c7d"
^pin = File.read!("vendor/dmn-tck/PINNED_COMMIT") |> String.trim()
suites = [{"pinned", Path.expand("vendor/dmn-tck"), pin, 3561}]

suites =
  case System.argv() do
    [] ->
      suites

    [directory] ->
      root = Path.expand(directory)
      {revision, 0} = System.cmd("git", ["-C", root, "rev-parse", "HEAD"])
      ^comparison = String.trim(revision)
      {"", 0} = System.cmd("git", ["-C", root, "status", "--porcelain", "--", "TestCases"])
      suites ++ [{"comparison", root, comparison, 3595}]

    _ ->
      Mix.raise("Supply at most one comparison checkout")
  end

for {label, root, sha, count} <- suites do
  path = "artifacts/level3-#{label}.json"

  %{summary: summary, results: rows} =
    TCK.run(root: root, tck_commit: sha, report: path, format: "json")

  counts = Map.take(summary, [:total, :passed, :failed, :error, :missing, :unsupported])
  IO.puts("#{label} #{inspect(counts)}")

  unless summary.total == count and summary.passed == count - 18 and
           Enum.all?(
             rows,
             &(&1.status == :passed or
                 (&1.status == :unsupported and &1.case.group == "0076-feel-external-java"))
           ) do
    Mix.raise("Unexpected outcomes in #{path}")
  end

  payload = path |> File.read!() |> Jason.decode!()

  baseline =
    Path.join(
      "compatibility/audit-1.6",
      if(label == "pinned", do: "pinned.json.gz", else: "upstream.json.gz")
    )
    |> File.read!()
    |> :zlib.gunzip()
    |> Jason.decode!()

  ids = fn data ->
    Enum.map(data["results"], &{&1["case_file"], &1["id"], &1["decision"]}) |> Enum.sort()
  end

  if ids.(baseline) != ids.(payload), do: Mix.raise("Case identities changed in #{path}")

  case Regression.check(baseline, payload) do
    [] ->
      IO.puts(
        "Case identities, supported outcomes and expected-error evidence passed for #{label}"
      )

    errors ->
      Mix.raise(inspect(errors))
  end
end
