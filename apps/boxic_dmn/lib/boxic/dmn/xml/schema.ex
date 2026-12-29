defmodule Boxic.DMN.XML.Schema do
  @moduledoc false
  alias Boxic.DMN.XML.Schema.Compiler

  for {profile, version} <- [dmn_1_5: "1.5", dmn_1_6: "1.6"] do
    paths = Path.wildcard(Path.expand("../../../../priv/schema/dmn-#{version}/*.xsd", __DIR__))
    4 = length(paths)
    for path <- paths, do: @external_resource(path)
    schema = Compiler.compile(paths)
    def rules(unquote(profile)), do: unquote(Macro.escape(schema))
  end
end
