defmodule Boxic.FEEL.Extension do
  @moduledoc """
  An opt-in host value type for FEEL and DMN.

  Pass trusted modules in `extensions: [MyExtension]` on each evaluation.
  The type name doubles as a positional constructor. Its signatures and
  properties are available to editors through `catalog/1`. Standard functions
  and explicitly registered functions take precedence over constructors.

  The arithmetic callback owns operations involving its struct, including
  invalid combinations. For unary negation the right argument is nil.
  Return an error code to stop evaluation of the operation with a diagnostic.
  Comparisons supply the ordering used by equality, ranges and unary tests.
  """
  alias Boxic.FEEL.{Diagnostics, Error}

  @type definition :: %{
          name: String.t(),
          struct: module(),
          properties: %{String.t() => String.t()},
          signatures: [[String.t()]],
          operators: [{atom(), String.t(), String.t()}]
        }
  @callback definition() :: definition()
  @callback construct([term()]) :: {:ok, struct()} | {:error, atom()}
  @callback property(struct(), String.t()) :: term()
  @callback arithmetic(atom(), term(), term()) :: {:ok, struct()} | {:error, atom()}
  @callback compare(struct(), struct()) :: :lt | :eq | :gt | :not_comparable

  @doc "Returns extension metadata keyed by type name without invoking constructors."
  @spec catalog([module()]) :: {:ok, %{String.t() => definition()}} | {:error, Error.t()}
  def catalog(modules) do
    with {:ok, entries} <- prepare(modules) do
      {:ok, Map.new(entries, fn {_, d} -> {d.name, d} end)}
    end
  end

  @doc """
  Completes constructor names or properties of a previously inferred type.
  Pass nil as the type for constructors. Results are sorted by name.
  """
  @spec completions([module()], String.t() | nil, String.t()) ::
          {:ok, [String.t()]} | {:error, Error.t()}
  def completions(modules, type, prefix) when is_binary(prefix) do
    with {:ok, definitions} <- catalog(modules) do
      entries =
        if is_nil(type), do: definitions, else: get_in(definitions, [type, :properties]) || %{}

      names =
        entries |> Map.keys() |> Enum.filter(&String.starts_with?(&1, prefix)) |> Enum.sort()

      {:ok, names}
    end
  end

  # Equality and ordering are shared by operators, built-ins and decision
  # tables. Like the DMN profile, scope the registry to this evaluation only.
  @doc false
  def run([], fun) do
    case Process.get(__MODULE__) do
      nil -> fun.()
      _ -> scoped([], fun)
    end
  end

  def run(modules, fun) do
    with {:ok, entries} <- prepare(modules), do: scoped(entries, fun)
  end

  defp scoped(entries, fun) do
    previous = Process.put(__MODULE__, entries)

    try do
      fun.()
    after
      if previous, do: Process.put(__MODULE__, previous), else: Process.delete(__MODULE__)
    end
  end

  defp prepare(modules) when is_list(modules) do
    Enum.reduce_while(modules, {:ok, []}, fn module, {:ok, entries} ->
      with true <- is_atom(module) and Code.ensure_loaded?(module),
           true <-
             Enum.all?(__MODULE__.behaviour_info(:callbacks), fn {f, a} ->
               function_exported?(module, f, a)
             end),
           %{name: name, struct: type, properties: props, signatures: sigs, operators: ops} = d
           when is_binary(name) and name != "" and is_atom(type) and is_map(props) and
                  is_list(sigs) and is_list(ops) <- module.definition(),
           false <-
             Enum.any?(entries, fn {_, other} -> other.name == name or other.struct == type end) do
        {:cont, {:ok, [{module, d} | entries]}}
      else
        _ -> {:halt, invalid()}
      end
    end)
  rescue
    _ -> invalid()
  end

  defp prepare(_), do: invalid()
  defp invalid, do: {:error, Error.new(:invalid_option, "invalid or conflicting FEEL extensions")}

  @doc false
  def lookup(name), do: Enum.find(Process.get(__MODULE__, []), fn {_, d} -> d.name == name end)

  @doc false
  def owner(%type{}),
    do: Enum.find(Process.get(__MODULE__, []), fn {_, d} -> d.struct == type end)

  def owner(_), do: nil

  @doc false
  def compare(%type{} = left, %type{} = right) do
    case owner(left) do
      {module, _} -> module.compare(left, right)
      nil -> :not_comparable
    end
  end

  def compare(_, _), do: :not_comparable

  @doc false
  def result({:ok, _} = result, _), do: result

  def result({:error, code}, operation) do
    Diagnostics.report(code, operation)
    {:ok, nil}
  end
end
