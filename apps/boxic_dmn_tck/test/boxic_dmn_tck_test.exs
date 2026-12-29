defmodule Boxic.DMN.TCKTest do
  use ExUnit.Case

  alias Boxic.DMN.TCK.Loader
  alias Boxic.DMN.TCK.Runner
  alias Boxic.DMN.TCK

  test "loads the complete pinned upstream corpus" do
    stats = Loader.corpus_stats()

    assert stats == %{
             test_documents: 155,
             dmn_models: 160,
             result_entries: 3_561,
             expected_errors: 1_412,
             load_errors: 0,
             missing_models: 0
           }

    pin_path = Path.expand("../../../vendor/dmn-tck/PINNED_COMMIT", __DIR__)
    assert File.read!(pin_path) |> String.trim() == "0456e1a2fa5b9c2382cc7380cc6b95f0031e4793"

    cases = Loader.load_all()

    assert Enum.any?(cases, fn test_case ->
             test_case.group == "0001-input-data-string" and
               test_case.metadata.compliance_level == "compliance-level-2"
           end)

    assert Enum.any?(cases, fn test_case ->
             test_case.group == "0007-date-time" and
               test_case.metadata.compliance_level == "compliance-level-3"
           end)
  end

  test "normalizes an official scalar test case" do
    case_entry =
      Loader.load_all()
      |> Enum.find(fn test_case ->
        test_case.group == "0001-input-data-string" and
          test_case.metadata.upstream_id == "001"
      end)

    assert case_entry
    assert case_entry.decision_name == "Greeting Message"
    assert case_entry.inputs == %{"Full Name" => "John Doe"}
    assert case_entry.expected == "Hello John Doe"
    assert File.exists?(case_entry.model_path)
  end

  test "normalizes official nested component values" do
    case_entry =
      Loader.load_all()
      |> Enum.find(fn test_case ->
        test_case.group == "0035-test-structure-output" and
          test_case.metadata.upstream_id == "001"
      end)

    assert case_entry.expected["RGB notation"] == %{
             "R" => Decimal.new(0),
             "G" => Decimal.new(65),
             "B" => Decimal.new(83)
           }
  end

  test "official cases receive an explicit runner status" do
    case_entry =
      Loader.load_all()
      |> Enum.find(&(&1.group == "0001-input-data-string"))

    result = Runner.execute(case_entry)
    assert result.status in [:passed, :failed, :unsupported, :missing, :error]
  end

  test "malformed test metadata becomes an explicit error case" do
    root = temporary_corpus_root()
    group = Path.join(root, "TestCases/compliance-level-3/broken-case")
    File.mkdir_p!(group)

    File.write!(
      Path.join(group, "broken-case-test-01.xml"),
      "<testCases><testCase id=\"001\"/></testCases>"
    )

    assert [test_case] = Loader.load_all(root: root)
    assert {:invalid_test_document, message} = test_case.load_error
    assert message =~ "modelName"
    assert Runner.execute(test_case).status == :error
  end

  test "discovers every numbered test document and rejects empty documents explicitly" do
    root = temporary_corpus_root()
    group = Path.join(root, "TestCases/compliance-level-3/numbered-case")
    File.mkdir_p!(group)

    File.write!(
      Path.join(group, "numbered-case-test-02.xml"),
      "<testCases><modelName>numbered-case.dmn</modelName></testCases>"
    )

    assert [test_case] = Loader.load_all(root: root)
    assert {:invalid_test_document, message} = test_case.load_error
    assert message =~ "no testCase elements"

    assert Loader.corpus_stats(root: root) == %{
             test_documents: 1,
             dmn_models: 0,
             result_entries: 1,
             expected_errors: 0,
             load_errors: 1,
             missing_models: 0
           }
  end

  test "missing model artifacts receive missing status" do
    root = temporary_corpus_root()
    group = Path.join(root, "TestCases/compliance-level-2/missing-model")
    File.mkdir_p!(group)

    File.write!(
      Path.join(group, "missing-model-test-01.xml"),
      """
      <testCases xmlns="http://www.omg.org/spec/DMN/20160719/testcase">
        <modelName>missing-model.dmn</modelName>
        <testCase id="001">
          <resultNode name="Decision" type="decision">
            <expected><value>expected</value></expected>
          </resultNode>
        </testCase>
      </testCases>
      """
    )

    assert [test_case] = Loader.load_all(root: root)
    assert is_nil(test_case.load_error)
    assert Runner.execute(test_case).status == :missing
    assert Loader.corpus_stats(root: root).missing_models == 1
  end

  test "batch execution keeps case order, isolates inputs and reloads files on the next run" do
    root = temporary_corpus_root()
    File.mkdir_p!(root)
    path = Path.join(root, "shared.dmn")

    File.write!(path, """
    <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/" id="defs" name="shared" namespace="urn:test">
      <decision id="d" name="Decision">
        <literalExpression><text>x</text></literalExpression>
      </decision>
    </definitions>
    """)

    first = %Boxic.DMN.TCK.Case{
      model_path: path,
      decision_name: "Decision",
      metadata: %{},
      inputs: %{"x" => "a"},
      expected: "a",
      expect_error: false
    }

    second = %{first | inputs: %{"x" => "b"}, expected: "b"}
    cases = [first, %{first | load_error: :bad_case}, second]

    assert [
             %{status: :passed, actual: "a"},
             %{status: :error, error: :bad_case},
             %{status: :passed, actual: "b"}
           ] = Runner.execute_all(cases)

    File.rm!(path)

    assert [%{status: :missing}, %{status: :error}, %{status: :missing}] =
             Runner.execute_all(cases)
  end

  test "expected-error results pass only when evaluation returns an error" do
    root = temporary_corpus_root()
    model_path = Path.join(root, "error-model.dmn")

    File.mkdir_p!(root)

    File.write!(
      model_path,
      """
      <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/" id="error_defs" name="error model" namespace="urn:test">
        <decision id="d1" name="Decision">
          <literalExpression><text>1 +</text></literalExpression>
        </decision>
      </definitions>
      """
    )

    test_case = %Boxic.DMN.TCK.Case{
      group: "expected-error",
      id: "001",
      labels: [],
      model_path: model_path,
      decision_name: "Decision",
      inputs: %{},
      expected: nil,
      expect_error: true,
      load_error: nil,
      metadata: %{}
    }

    assert %{status: :passed, error: %Boxic.FEEL.Error{}} = Runner.execute(test_case)
    assert Runner.execute(%{test_case | expect_error: false}).status == :error
  end

  @tag timeout: 900_000
  test "implemented profile is an explicit passing baseline" do
    result = TCK.run(suite: "feel", profile: "implemented")
    expected_passes = 2_042
    expected_unsupported = 18

    assert result.summary.corpus_total == 3_561
    assert result.summary.suite_total > expected_passes
    assert result.summary.total == expected_passes + expected_unsupported

    assert result.summary.disabled ==
             result.summary.suite_total - expected_passes - expected_unsupported

    assert result.summary.excluded_by_suite == 3_561 - result.summary.suite_total
    assert result.summary.passed == expected_passes
    assert result.summary.unsupported == expected_unsupported
    assert result.summary.failed == 0
    assert result.summary.error == 0

    assert Enum.sort(Enum.uniq_by(result.selected_cases, & &1.group) |> Enum.map(& &1.group)) ==
             Enum.sort(TCK.profile_groups("feel", "implemented"))
  end

  test "Java external functions are explicitly reported as a platform limitation" do
    result = TCK.run(group: "0076-feel-external-java")

    assert result.summary.total == 18
    assert result.summary.unsupported == 18
    assert result.summary.supported == 0
    assert result.summary.failed == 0
    assert result.summary.error == 0

    assert Enum.all?(result.results, fn result ->
             result.error == %Boxic.FEEL.Error{
               code: :unsupported_expression,
               message: "Java external functions are not available on the Elixir runtime"
             }
           end)
  end

  @tag timeout: 900_000
  test "DMN implemented profile is an explicit passing decision-table baseline" do
    result = TCK.run(suite: "dmn", profile: "implemented")

    assert result.summary.corpus_total == 3_561
    assert result.summary.suite_total > 0
    assert result.summary.total == 1_501
    assert result.summary.passed == 1_501
    assert result.summary.failed == 0
    assert result.summary.error == 0
    assert result.summary.disabled == 0

    assert length(TCK.profile_groups("dmn", "implemented")) == 71
  end

  defp temporary_corpus_root do
    root =
      Path.join(
        System.tmp_dir!(),
        "boxic-tck-#{System.unique_integer([:positive, :monotonic])}"
      )

    on_exit(fn -> File.rm_rf!(root) end)
    root
  end
end
