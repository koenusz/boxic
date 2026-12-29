defmodule Boxic.DMN.XML.Element do
  @moduledoc """
  An element in a `Boxic.DMN.Document` tree. The qualified name and ordered
  attribute pairs are strings. Children are elements or `{:text, value}`
  entries. Namespace declarations are included in the attributes.
  """
  defstruct [:name, attrs: [], children: []]

  @type child :: t() | {:text, String.t()}
  @type t :: %__MODULE__{name: String.t(), attrs: [{String.t(), String.t()}], children: [child()]}
end
