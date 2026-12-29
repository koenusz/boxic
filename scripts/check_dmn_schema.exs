# Development oracle only. Production validation never executes xmllint.
Code.require_file("../apps/boxic_dmn/test_support/schema_cases.exs", __DIR__)

defmodule Boxic.CheckDMNSchema do
  @moduledoc false
  alias Boxic.DMN.XML.SchemaValidator

  def run do
    dir =
      Path.join(
        System.tmp_dir!(),
        "boxic-xsd-#{System.pid()}-#{System.unique_integer([:positive])}"
      )

    File.mkdir!(dir)

    try do
      for {profile, version, date, file} <- [
            {:dmn_1_5, "1.5", "20230324", "DMN15.xsd"},
            {:dmn_1_6, "1.6", "20240513", "DMN16.xsd"}
          ] do
        schema = Application.app_dir(:boxic_dmn, "priv/schema/dmn-#{version}/#{file}")

        cases =
          Boxic.SchemaCases.cases("https://www.omg.org/spec/DMN/#{date}/MODEL/") ++ corpus(date)

        path = Path.join(dir, "example.xml")

        differences = Enum.count(cases, &compare(&1, profile, schema, path))

        IO.puts(
          "DMN #{version} checked #{length(cases)} cases, reviewed order differences = #{differences}"
        )
      end
    after
      File.rm_rf!(dir)
    end
  end

  defp compare({expected, label, xml}, profile, schema, path) do
    File.write!(path, xml)

    {output, status} =
      System.cmd("xmllint", ["--nonet", "--noout", "--schema", schema, path],
        stderr_to_stdout: true
      )

    actual = SchemaValidator.validate(xml, profile)

    # libxml2 2.9.14 permits this out-of-order child. Both tDefinitions
    # sequences and the JDK XSD validator require itemDefinition first.
    difference =
      status == 0 and not expected and label == ~s(<decision name="D"/><itemDefinition name="X"/>)

    reference = if expected, do: 0, else: 3

    accepted = actual == :ok

    unless accepted == expected and (status == reference or difference) do
      Mix.raise(
        "#{profile} #{label}: expected #{expected}, native #{inspect(actual)}, xmllint #{status}: #{String.slice(output, 0, 500)}"
      )
    end

    difference
  end

  defp corpus(date) do
    paths = Path.wildcard("vendor/dmn-tck/TestCases/**/*.dmn")
    160 = length(paths)

    Enum.flat_map(paths, fn path ->
      xml =
        Enum.reduce(["MODEL", "FEEL"], File.read!(path), fn kind, xml ->
          String.replace(
            xml,
            "https://www.omg.org/spec/DMN/20230324/#{kind}/",
            "https://www.omg.org/spec/DMN/#{date}/#{kind}/"
          )
        end)

      invalid =
        Regex.replace(
          ~r/<((?:[\w.-]+:)?definitions)\b/,
          xml,
          "<\\1 unexpectedSchemaAttribute=\"1\"",
          global: false
        )

      [{true, path, xml}, {false, path <> " with unknown attribute", invalid}]
    end)
  end
end

Boxic.CheckDMNSchema.run()
