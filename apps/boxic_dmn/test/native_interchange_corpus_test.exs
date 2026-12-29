defmodule Boxic.DMN.NativeInterchangeCorpusTest do
  use ExUnit.Case, async: true

  @fixture_dir Path.join(__DIR__, "fixtures/interchange")

  @writable [
    {"literal.dmn", {:decision, "Literal Decision", %{}, Decimal.new(1)}},
    {"decision_table.dmn", {:decision, "Classification", %{"Age" => Decimal.new(21)}, "adult"}},
    {"boxed_service.dmn", {:service, "Boxed Service", [], Decimal.new(2)}}
  ]

  test "native DMN 1.5 corpus is deterministic, schema-valid, and semantically stable" do
    for {filename, evaluation} <- @writable do
      source = File.read!(Path.join(@fixture_dir, filename))
      assert {:ok, model} = Boxic.DMN.load_xml(source)
      assert :ok = Boxic.DMN.validate(model, for: :serialization)
      assert {:ok, expected} = evaluate(model, evaluation)

      assert {:ok, first_xml} = Boxic.DMN.encode_xml(model)
      assert :ok = Boxic.DMN.validate_xml_schema(first_xml)
      assert {:ok, reloaded} = Boxic.DMN.load_xml(first_xml)
      assert {:ok, second_xml} = Boxic.DMN.encode_xml(reloaded)

      assert first_xml == second_xml
      assert model.decisions == reloaded.decisions
      assert model.bkms == reloaded.bkms
      assert model.decision_services == reloaded.decision_services
      assert {:ok, ^expected} = evaluate(reloaded, evaluation)
    end
  end

  test "standalone 1.5 models upgrade only on request and round-trip as 1.6" do
    for {filename, evaluation} <- @writable do
      assert {:ok, model} = Boxic.DMN.load_file(Path.join(@fixture_dir, filename))
      assert {:ok, original} = Boxic.DMN.encode_xml(model)
      assert original =~ "20230324/MODEL/"
      assert :ok = Boxic.DMN.validate_serializable(model, target_version: "1.6")
      assert {:ok, xml} = Boxic.DMN.encode_xml(model, target_version: "1.6")
      assert :ok = Boxic.DMN.validate_xml_schema(xml)
      assert {:ok, %{source_profile: :dmn_1_6} = reloaded} = Boxic.DMN.load_xml(xml)
      assert :ok = Boxic.DMN.validate(reloaded, for: :serialization)
      assert {:ok, ^xml} = Boxic.DMN.encode_xml(reloaded)
      assert evaluate(model, evaluation) == evaluate(reloaded, evaluation)
    end
  end

  test "rejects unsupported targets and upgrades that would leave incompatible imports" do
    assert {:ok, model} = Boxic.DMN.load_file(Path.join(@fixture_dir, "../imports/main.dmn"))
    assert {:error, errors} = Boxic.DMN.validate_serializable(model, target_version: "1.6")
    assert Enum.any?(errors, &(&1.code == :dmn_version_mismatch))
    assert {:error, ^errors} = Boxic.DMN.encode_xml(model, target_version: "1.6")
    assert {:error, invalid} = Boxic.DMN.encode_xml(model, target_version: "1.7")
    assert Enum.any?(invalid, &(&1.code == :invalid_option))
  end

  test "inspect-only corpus is rejected precisely instead of being silently written" do
    source = File.read!(Path.join(@fixture_dir, "inspect_only_documentation.dmn"))
    assert {:ok, model} = Boxic.DMN.load_xml(source)

    assert {:error, diagnostics} = Boxic.DMN.validate(model, for: :serialization)
    assert Enum.any?(diagnostics, &(&1.code == :lossy_serialization))
  end

  defp evaluate(model, {:decision, name, inputs, expected}) do
    with {:ok, ^expected} = result <- Boxic.DMN.evaluate(model, name, inputs), do: result
  end

  defp evaluate(model, {:service, name, arguments, expected}) do
    with {:ok, ^expected} = result <- Boxic.DMN.evaluate_service(model, name, arguments),
         do: result
  end
end
