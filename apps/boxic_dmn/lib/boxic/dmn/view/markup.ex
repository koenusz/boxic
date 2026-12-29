defmodule Boxic.DMN.View.Markup do
  @moduledoc false

  # User content is emitted only in escaped text nodes. Tag names, class
  # names, paths and style declarations come from the renderer.
  def escape(nil), do: ""

  def escape(value) do
    value
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
  end
end
