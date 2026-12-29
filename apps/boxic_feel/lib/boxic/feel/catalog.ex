defmodule Boxic.FEEL.Catalog do
  @moduledoc false
  alias Boxic.FEEL.{Builtins, BuiltinTypes}

  @aggregates ~w(all any sum product mean median stddev mode min max)
  @variadic ~w(append concatenate union)

  def functions do
    Builtins.names()
    |> Enum.map(&entry/1)
    |> Enum.sort_by(& &1.name)
  end

  def accepts_arity?(id, arity) do
    Enum.any?(entry(id).overloads, fn %{parameters: params} ->
      length(params) == arity or (length(params) < arity and Enum.any?(params, & &1.variadic))
    end)
  end

  defp entry(id) do
    # Instantiate the generic signatures at their minimum variadic arity.
    args =
      if id in @aggregates or id in ~w(union concatenate),
        do: [{:list, "Any"}],
        else: [{:list, "Any"}, "Any"]

    overloads = id |> BuiltinTypes.signatures(args) |> Enum.map(&overload(id, &1))
    %{name: spelling(id), id: id, overloads: overloads}
  end

  defp spelling("date_time"), do: "date and time"
  defp spelling(name), do: String.replace(name, "_", " ")

  defp overload(id, {types, result}) do
    names = parameter_names(id, types)
    variadic = id in @variadic or (id in @aggregates and not match?([{:list, _}], types))

    parameters =
      Enum.zip_with(names, types, fn name, type ->
        %{
          name: spelling(name),
          type: type,
          optional: optional?(id, name),
          variadic: variadic and name == List.last(names)
        }
      end)

    %{parameters: parameters, result: result}
  end

  defp optional?("number", name), do: name != "from"
  defp optional?("date_time", "timezone"), do: true

  defp optional?(id, name) do
    Builtins.optional_tail?(id) and
      Enum.any?(Builtins.parameters(id), fn names ->
        length(names) > 1 and List.last(names) == name
      end)
  end

  defp parameter_names(id, types) do
    alternatives = Builtins.parameters(id)

    Enum.find(alternatives, fn names ->
      length(names) == length(types) and Enum.zip(names, types) |> Enum.all?(&matches?/1)
    end) || alternatives |> Enum.find(&(length(&1) >= length(types))) |> Enum.take(length(types))
  end

  defp matches?({"match", {:function, _, _}}), do: true
  defp matches?({"match", "number"}), do: false
  defp matches?({"position", {:function, _, _}}), do: false
  defp matches?({"keys", t}), do: match?({:list, _}, t)
  defp matches?({"key", {:list, _}}), do: false
  defp matches?({"range" <> _, t}), do: match?({:range, _}, t)
  defp matches?({"point" <> _, t}), do: not match?({:range, _}, t)
  defp matches?(_), do: true
end
