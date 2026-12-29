defmodule Boxic.DMN.XML.Nodes do
  @moduledoc false
  alias Boxic.DMN.XML.Element

  def kind(nil), do: nil
  def kind(%Element{name: name}), do: name |> String.split(":") |> List.last()

  def attr(nil, _), do: nil
  def attr(node, key), do: List.keyfind(node.attrs, key, 0, {key, nil}) |> elem(1)

  def children(nil), do: []
  def children(node), do: Enum.filter(node.children, &is_struct(&1, Element))
  def all(node, tag), do: Enum.filter(children(node), &(kind(&1) == tag))
  def one(node, tag), do: Enum.find(children(node), &(kind(&1) == tag))
  def name(node), do: attr(node, "name") || ""
  def value(nil), do: ""
  def value(node), do: for({:text, text} <- node.children, into: "", do: text)
  def text(node), do: node |> one("text") |> value()
end
