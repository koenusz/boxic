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
%{passed: 3535, failed: 8, unsupported: 18} = counts

true =
  Enum.all?(results, &(&1.status != :unsupported or &1.case.group == "0076-feel-external-java"))

# Reference values computed separately with Python decimal at precision 34.
exp4 = Decimal.new("54.59815003314423907811026120286088")
exp_minus_one = Decimal.new("0.3678794411714423215955237701614609")
log4 = Decimal.new("1.386294361119890618834464242916353")
exp4_old = Decimal.new("54.59815003")
exp_minus_one_old = Decimal.new("0.36787944")
log4_old = Decimal.new("1.38629436")

{:ok, legacy_time} = Boxic.FEEL.Time.parse("12:59:01.3-01:00")
{:ok, component_time} = Boxic.FEEL.Time.parse("12:59:01-01:00")

[
  {"0007-date-time", "001/Time3", ^legacy_time, ^component_time},
  {"0052-feel-exp-function", "001", ^exp4_old, ^exp4},
  {"0052-feel-exp-function", "002", ^exp_minus_one_old, ^exp_minus_one},
  {"0052-feel-exp-function", "006", ^exp4_old, ^exp4},
  {"0053-feel-log-function", "001", ^log4_old, ^log4},
  {"0053-feel-log-function", "006", ^log4_old, ^log4},
  {"0068-feel-equality", "datetime_003_a", true, false},
  {"0068-feel-equality", "time_005", true, false}
] = Enum.sort(differences)
