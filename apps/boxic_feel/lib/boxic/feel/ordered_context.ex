defmodule Boxic.FEEL.OrderedContext do
  @moduledoc false

  # Table 82 makes entry order observable, including for two otherwise
  # equal maps in one expression. FEEL keys are strings. An internal atom
  # key keeps this per-value information out of the FEEL name space.
  def ordered(map, names) do
    if Boxic.FEEL.Semantics.legacy_profile?() or map_size(map) < 2,
      do: map,
      else: Map.put(map, __MODULE__, names)
  end

  def entries(map) do
    Enum.map(keys(map), &{&1, Map.fetch!(map, &1)})
  end

  defp keys(map) do
    case Map.fetch(map, __MODULE__) do
      {:ok, names} -> names
      :error -> map |> Map.keys() |> Enum.sort()
    end
  end

  def put(map, key, value) do
    if Map.has_key?(map, key),
      do: Map.put(map, key, value),
      else: ordered(Map.put(map, key, value), keys(map) ++ [key])
  end

  def merge(left, right) do
    names = keys(left) ++ Enum.reject(keys(right), &Map.has_key?(left, &1))
    ordered(Map.merge(left, right), names)
  end

  # Strip metadata only when crossing a host boundary. Nested FEEL
  # expressions in one DMN evaluation must still see the original order.
  def public(value) when is_non_struct_map(value) do
    value |> Map.delete(__MODULE__) |> Map.new(fn {key, item} -> {key, public(item)} end)
  end

  def public(values) when is_list(values), do: Enum.map(values, &public/1)
  def public(value), do: value
end
