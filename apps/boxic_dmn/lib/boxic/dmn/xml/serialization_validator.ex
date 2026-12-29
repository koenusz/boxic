defmodule Boxic.DMN.XML.SerializationValidator do
  @moduledoc false

  alias Boxic.DMN.Model

  alias Boxic.DMN.Model.{
    ConditionalExpression,
    ContextExpression,
    FilterExpression,
    FunctionDefinition,
    Invocation,
    IteratorExpression,
    ListExpression,
    Relation
  }

  alias Boxic.DMN.SerializationError
  alias Boxic.DMN.Validator

  @allowed_options [:format, :xml_declaration, :target_version]

  @spec validate(Model.t(), keyword()) :: :ok | {:error, [SerializationError.t()]}
  def validate(%Model{} = model, opts) when is_list(opts) do
    if Keyword.keyword?(opts) do
      try do
        errors =
          option_errors(opts) ++
            profile_errors(model, opts) ++
            fidelity_errors(model) ++
            model_validation_errors(model) ++
            import_errors(model) ++
            identifier_errors(model) ++
            identity_errors(model) ++
            expression_errors_for_model(model, output_profile(model, opts))

        case errors do
          [] -> :ok
          errors -> {:error, errors}
        end
      rescue
        _exception -> invalid_model_error()
      catch
        _kind, _reason -> invalid_model_error()
      end
    else
      invalid_options_error()
    end
  end

  def validate(%Model{}, _opts), do: invalid_options_error()

  def validate(model, _opts) do
    {:error,
     [
       error(
         :invalid_model,
         [],
         "Expected a Boxic.DMN.Model.",
         %{type: model_type(model)}
       )
     ]}
  end

  defp invalid_model_error do
    {:error,
     [
       error(
         :invalid_model,
         [],
         "The normalized model could not be inspected safely.",
         nil
       )
     ]}
  end

  defp invalid_options_error do
    {:error,
     [
       error(
         :invalid_option,
         [:options],
         "XML encoding options must be a keyword list.",
         nil
       )
     ]}
  end

  defp option_errors(opts) do
    unknown =
      opts
      |> Keyword.keys()
      |> Enum.reject(&(&1 in @allowed_options))
      |> Enum.uniq()
      |> Enum.map(fn option ->
        error(:invalid_option, [:options, option], "Unknown XML encoding option.", %{
          option: option
        })
      end)

    duplicates =
      opts
      |> Keyword.keys()
      |> Enum.frequencies()
      |> Enum.filter(fn {_option, count} -> count > 1 end)
      |> Enum.map(fn {option, _count} ->
        error(
          :invalid_option,
          [:options, option],
          "XML encoding option was provided more than once.",
          %{option: option}
        )
      end)

    values =
      []
      |> validate_option_value(opts, :target_version, ["1.5", "1.6"])
      |> validate_option_value(opts, :format, [:pretty, :compact])
      |> validate_option_value(opts, :xml_declaration, [true, false])

    unknown ++ duplicates ++ values
  end

  defp validate_option_value(errors, opts, option, allowed) do
    case Keyword.fetch(opts, option) do
      :error ->
        errors

      {:ok, value} ->
        if value in allowed do
          errors
        else
          errors ++
            [
              error(
                :invalid_option,
                [:options, option],
                "Invalid XML encoding option value.",
                %{option: option, value: value, allowed: allowed}
              )
            ]
        end
    end
  end

  @doc false
  def output_profile(model, opts) do
    case Keyword.get(opts, :target_version) do
      "1.5" -> :dmn_1_5
      "1.6" -> :dmn_1_6
      _ -> model.source_profile
    end
  end

  defp profile_errors(%Model{source_profile: source} = model, opts) do
    target = output_profile(model, opts)

    cond do
      source in [:dmn_1_5, :dmn_1_6] and source == target ->
        []

      source == :dmn_1_5 and target == :dmn_1_6 and map_size(model.imports) == 0 ->
        []

      true ->
        [
          error(
            :dmn_version_mismatch,
            [:source_profile],
            "Export requires DMN 1.5 or 1.6. Only standalone DMN 1.5 models can change version to 1.6.",
            %{source: source, target: target}
          )
        ]
    end
  end

  defp fidelity_errors(%Model{serialization_fidelity: :complete}), do: []

  defp fidelity_errors(%Model{serialization_fidelity: {:lossy, losses}}) do
    Enum.with_index(losses, fn loss, index ->
      error(
        :lossy_serialization,
        [:serialization_fidelity, index],
        "The loader did not retain XML content required for a safe round-trip.",
        %{loss: loss}
      )
    end)
  end

  defp fidelity_errors(%Model{serialization_fidelity: other}) do
    [
      error(
        :invalid_model,
        [:serialization_fidelity],
        "The model has invalid serialization fidelity metadata.",
        %{value: other}
      )
    ]
  end

  defp model_validation_errors(model) do
    case Validator.validate(model) do
      :ok ->
        []

      {:error, errors} ->
        Enum.with_index(errors, fn validation_error, index ->
          error(
            :invalid_model,
            [:validation, index],
            "The normalized model is not valid.",
            %{validation_error: validation_error}
          )
        end)
    end
  end

  defp import_errors(model) do
    Enum.flat_map(model.imports, fn {namespace, import} ->
      []
      |> required_import_value(namespace, import, :name)
      |> required_import_value(namespace, import, :namespace)
      |> required_import_value(namespace, import, :import_type)
      |> then(fn errors ->
        if import.namespace == namespace do
          errors
        else
          errors ++
            [
              error(
                :invalid_identifier,
                [:imports, namespace, :namespace],
                "The import map key and embedded namespace do not agree.",
                %{key: namespace, namespace: import.namespace}
              )
            ]
        end
      end)
    end)
  end

  defp required_import_value(errors, namespace, import, field) do
    if is_binary(Map.get(import, field)) do
      errors
    else
      errors ++
        [
          error(
            :missing_required_value,
            [:imports, namespace, field],
            "The import is missing a value required by DMN XML.",
            %{field: field}
          )
        ]
    end
  end

  defp identifier_errors(model) do
    identifiers = collect_identifiers(model, [])

    invalid =
      Enum.flat_map(identifiers, fn {id, path} ->
        if valid_ncname?(id) do
          []
        else
          [
            error(
              :invalid_identifier,
              path,
              "The DMN identifier is not a valid XML NCName.",
              %{id: id}
            )
          ]
        end
      end)

    duplicates =
      identifiers
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.filter(fn {_id, paths} -> length(paths) > 1 end)
      |> Enum.map(fn {id, paths} ->
        error(
          :duplicate_identifier,
          List.first(paths),
          "The DMN identifier occurs more than once in the definitions document.",
          %{id: id, paths: paths}
        )
      end)

    invalid ++ duplicates
  end

  defp collect_identifiers(%_{} = struct, path) do
    own =
      case Map.get(struct, :id) do
        id when is_binary(id) -> [{id, path ++ [:id]}]
        _other -> []
      end

    children =
      struct
      |> Map.from_struct()
      |> Enum.flat_map(fn {key, value} -> collect_identifiers(value, path ++ [key]) end)

    own ++ children
  end

  defp collect_identifiers(map, path) when is_map(map) do
    Enum.flat_map(map, fn {key, value} -> collect_identifiers(value, path ++ [key]) end)
  end

  defp collect_identifiers(list, path) when is_list(list) do
    list
    |> Enum.with_index()
    |> Enum.flat_map(fn {value, index} -> collect_identifiers(value, path ++ [index]) end)
  end

  defp collect_identifiers(_value, _path), do: []

  defp valid_ncname?(id) do
    :xmerl_lib.is_ncname(String.to_charlist(id))
  rescue
    _error -> false
  end

  defp model_type(%module{}), do: module
  defp model_type(value) when is_map(value), do: :map
  defp model_type(value) when is_list(value), do: :list
  defp model_type(value) when is_binary(value), do: :binary
  defp model_type(value) when is_atom(value), do: :atom
  defp model_type(_value), do: :other

  defp identity_errors(model) do
    [
      {:decisions, model.decisions},
      {:input_data, model.input_data},
      {:bkms, model.bkms},
      {:decision_services, model.decision_services}
    ]
    |> Enum.flat_map(fn {collection_name, collection} ->
      Enum.flat_map(collection, fn {key, value} ->
        if value.id == key do
          []
        else
          [
            error(
              :invalid_identifier,
              [collection_name, key, :id],
              "The map key and embedded DMN identifier do not agree.",
              %{key: key, id: value.id}
            )
          ]
        end
      end)
    end)
  end

  defp expression_errors_for_model(model, profile) do
    Enum.flat_map(model.decisions, fn {id, decision} ->
      expression_errors(decision.expression, [:decisions, id, :expression], profile)
    end) ++
      Enum.flat_map(model.bkms, fn {id, bkm} ->
        expression_errors(bkm.expression, [:bkms, id, :expression], profile)
      end)
  end

  defp expression_errors({:unsupported, name}, path, _profile) do
    [
      error(
        :unsupported_expression,
        path,
        "The expression was not normalized faithfully and cannot be serialized.",
        %{expression: name}
      )
    ]
  end

  defp expression_errors(%ContextExpression{entries: entries}, path, profile) do
    entries
    |> Enum.with_index()
    |> Enum.flat_map(fn {entry, index} ->
      expression_errors(entry.expression, path ++ [:entries, index, :expression], profile)
    end)
  end

  defp expression_errors(%Invocation{} = invocation, path, profile) do
    expression_errors(invocation.function, path ++ [:function], profile) ++
      (invocation.bindings
       |> Enum.with_index()
       |> Enum.flat_map(fn {binding, index} ->
         expression_errors(binding.expression, path ++ [:bindings, index, :expression], profile)
       end))
  end

  defp expression_errors(%FunctionDefinition{body: body}, path, profile),
    do: expression_errors(body, path ++ [:body], profile)

  defp expression_errors(%Relation{rows: rows}, path, profile) do
    rows
    |> Enum.with_index()
    |> Enum.flat_map(fn {row, row_index} ->
      row
      |> Enum.with_index()
      |> Enum.flat_map(fn {expression, column_index} ->
        expression_errors(expression, path ++ [:rows, row_index, column_index], profile)
      end)
    end)
  end

  defp expression_errors(%ListExpression{items: items}, path, profile) do
    items
    |> Enum.with_index()
    |> Enum.flat_map(fn {item, index} ->
      expression_errors(item, path ++ [:items, index], profile)
    end)
  end

  defp expression_errors(%ConditionalExpression{} = expression, path, profile) do
    expression_errors(expression.condition, path ++ [:condition], profile) ++
      expression_errors(expression.then_branch, path ++ [:then_branch], profile) ++
      expression_errors(expression.else_branch, path ++ [:else_branch], profile)
  end

  defp expression_errors(%FilterExpression{} = expression, path, profile) do
    expression_errors(expression.source, path ++ [:source], profile) ++
      expression_errors(expression.match, path ++ [:match], profile)
  end

  defp expression_errors(%IteratorExpression{} = expression, path, profile) do
    expression_errors(expression.source, path ++ [:source], profile) ++
      expression_errors(expression.body, path ++ [:body], profile)
  end

  defp expression_errors(%Model.DecisionTable{outputs: [output]}, path, :dmn_1_6) do
    for field <- [:name, :type_ref], not is_nil(Map.fetch!(output, field)) do
      error(
        :invalid_output_clause,
        path ++ [:outputs, 0, field],
        "DMN 1.6 Table 34 forbids name and typeRef on a single output.",
        %{field: field}
      )
    end
  end

  defp expression_errors(%Model.DecisionTable{outputs: outputs}, path, :dmn_1_6) do
    for {output, index} <- Enum.with_index(outputs), output.name in [nil, ""] do
      error(
        :invalid_output_clause,
        path ++ [:outputs, index, :name],
        "DMN 1.6 Table 34 requires names on multiple outputs.",
        %{}
      )
    end
  end

  defp expression_errors(_expression, _path, _profile), do: []

  defp error(code, path, message, details),
    do: %SerializationError{
      code: code,
      path: bounded(path),
      message: message,
      details: bounded(details)
    }

  defp bounded(value), do: bounded(value, 0)

  defp bounded(value, _depth) when is_binary(value) and byte_size(value) <= 256, do: value

  defp bounded(value, _depth) when is_binary(value),
    do: String.slice(value, 0, 256) <> "…"

  defp bounded(value, depth) when is_list(value) and depth < 4,
    do: value |> Enum.take(20) |> Enum.map(&bounded(&1, depth + 1))

  defp bounded(value, depth) when is_map(value) and depth < 4 do
    value
    |> Enum.take(20)
    |> Map.new(fn {key, item} -> {bounded(key, depth + 1), bounded(item, depth + 1)} end)
  end

  defp bounded(value, depth) when is_tuple(value) and depth < 4 do
    value
    |> Tuple.to_list()
    |> Enum.map(&bounded(&1, depth + 1))
    |> List.to_tuple()
  end

  defp bounded(value, _depth) when is_atom(value) or is_number(value) or is_nil(value), do: value
  defp bounded(_value, _depth), do: :omitted
end
