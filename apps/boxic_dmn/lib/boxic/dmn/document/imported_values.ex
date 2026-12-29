defmodule Boxic.DMN.Document.ImportedValues do
  @moduledoc false

  alias Boxic.DMN.Document
  alias Boxic.DMN.XML.Element
  import Boxic.DMN.XML.Nodes

  def bind(%Element{} = tree, bindings) when is_map(bindings) and not is_struct(bindings) do
    with {:ok, _} <- Document.render(tree),
         :ok <- validate_bindings(bindings) do
      bound = walk(tree, bindings)
      with {:ok, _} <- Document.render(bound), do: {:ok, bound}
    end
  catch
    {:binding_error, reason} -> {:error, reason}
  end

  def bind(_, _), do: {:error, :invalid_imported_values_bindings}

  defp validate_bindings(bindings) do
    Enum.reduce_while(bindings, :ok, fn {key, source}, :ok ->
      if valid_key?(key) and text?(source),
        do: {:cont, :ok},
        else: {:halt, {:error, {:invalid_imported_values_binding, key}}}
    end)
  end

  defp valid_key?({namespace, location, type, language, selector}),
    do:
      Enum.all?([namespace, type, selector], &text?/1) and
        Enum.all?([location, language], &(is_nil(&1) or text?(&1)))

  defp valid_key?(_), do: false
  defp text?(s), do: is_binary(s) and String.valid?(s) and String.trim(s) != ""

  defp walk({:text, _} = text, _), do: text

  defp walk(node, bindings) do
    case kind(node) do
      tag when tag in ["extensionElements", "DMNDI"] ->
        node

      tag
      when tag in ["literalExpression", "inputExpression", "outputEntry", "defaultOutputEntry"] ->
        children =
          Enum.map(node.children, fn
            %Element{} = child ->
              if kind(child) == "importedValues", do: replace(node, child, bindings), else: child

            text ->
              text
          end)

        %{node | children: children}

      _ ->
        %{node | children: Enum.map(node.children, &walk(&1, bindings))}
    end
  end

  defp replace(parent, node, bindings) do
    key =
      {attr(node, "namespace"), attr(node, "locationURI"), attr(node, "importType"),
       attr(node, "expressionLanguage"), value(one(node, "importedElement"))}

    unless valid_key?(key), do: throw({:binding_error, {:invalid_imported_values_selector, key}})

    case Map.fetch(bindings, key) do
      {:ok, source} ->
        # The importedValues prefix can be declared on the removed node.
        name = String.replace_suffix(parent.name, kind(parent), "text")
        Document.element(name, [], [{:text, source}])

      :error ->
        throw({:binding_error, {:missing_imported_values_binding, key}})
    end
  end
end
