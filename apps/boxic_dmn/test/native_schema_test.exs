Code.require_file("../test_support/schema_cases.exs", __DIR__)

defmodule Boxic.DMN.NativeSchemaTest do
  use ExUnit.Case, async: true
  alias Boxic.DMN.XML.SchemaValidator

  for {profile, date} <- [dmn_1_5: "20230324", dmn_1_6: "20240513"] do
    test "#{profile} enforces the bundled content models, namespace scopes and scalar restrictions" do
      profile = unquote(profile)
      ns = "https://www.omg.org/spec/DMN/#{unquote(date)}/MODEL/"

      for {expected, label, xml} <- Boxic.SchemaCases.cases(ns) do
        result = SchemaValidator.validate(xml, profile)

        if expected do
          assert result == :ok, "#{label}: #{inspect(result)}"
        else
          assert {:error,
                  [
                    %{
                      code: :xml_schema_invalid,
                      source_profile: ^profile,
                      details: %{reason: reason}
                    }
                  ]} = result,
                 label

          assert is_atom(reason)
        end
      end
    end
  end

  test "rejects unbound prefixes, duplicate expanded names and mismatched versions" do
    for attrs <- [~s(a:id="x"), ~s(xmlns:a="urn:a" xmlns:b="urn:a" a:id="x" b:id="y")] do
      xml =
        ~s(<definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" name="D" namespace="urn:x" #{attrs}/>)

      assert {:error, _} = Boxic.DMN.Document.read(xml)
    end

    assert {:error, [%{code: :xml_schema_invalid}]} =
             Boxic.DMN.validate_xml_schema(~s(<definitions name="X" namespace="urn:x"/>))
  end
end
