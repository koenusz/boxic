defmodule Boxic.DMN.TCK.Runner do
  @moduledoc """
  Executes TCK cases through Boxic.DMN.
  """

  alias Boxic.DMN.TCK.Case
  alias Boxic.DMN.TCK.Comparator
  alias Boxic.DMN.TCK.ModelLoader

  @type result :: %{case: Case.t(), status: atom(), actual: term(), error: term()}

  @doc """
  Evaluate cases in order, reusing an immutable model for adjacent cases
  from the same file. Each case still gets a fresh evaluation context.
  """
  @spec execute_all([Case.t()]) :: [result()]
  def execute_all(cases) do
    cases
    |> Enum.chunk_by(& &1.model_path)
    |> Enum.flat_map(fn [%Case{model_path: path} | _] = batch ->
      model = if Enum.any?(batch, &runnable?/1), do: load_model(path)
      Enum.map(batch, &execute(&1, model))
    end)
  end

  @spec execute(Case.t()) :: result()
  def execute(%Case{} = test_case), do: hd(execute_all([test_case]))

  defp runnable?(test_case),
    do: is_nil(test_case.load_error) and test_case.group != "0076-feel-external-java"

  defp load_model(path) do
    if File.exists?(path),
      do: ModelLoader.load(path),
      else: {:missing, {:model_not_found, path}}
  rescue
    exception -> {:exception, exception}
  end

  defp execute(%Case{group: "0076-feel-external-java"} = test_case, _model) do
    reason = %Boxic.FEEL.Error{
      code: :unsupported_expression,
      message: "Java external functions are not available on the Elixir runtime"
    }

    %{case: test_case, status: :unsupported, actual: nil, error: reason}
  end

  defp execute(%Case{} = test_case, model) do
    key = make_ref()
    report = fn event -> Process.put(key, [event | Process.get(key, [])]) end

    try do
      result = case_result(test_case, model, on_diagnostic: report)
      Map.put(result, :diagnostics, Enum.reverse(Process.get(key, [])))
    after
      Process.delete(key)
    end
  end

  defp case_result(test_case, model, opts) do
    case run_case(test_case, model, opts) do
      {:passed, actual} ->
        %{case: test_case, status: :passed, actual: actual, error: nil}

      {:failed, actual} ->
        %{case: test_case, status: :failed, actual: actual, error: nil}

      {:passed_error, reason} ->
        %{case: test_case, status: :passed, actual: nil, error: reason}

      {:missing, reason} ->
        %{case: test_case, status: :missing, actual: nil, error: reason}

      {:unsupported, reason} ->
        %{case: test_case, status: :unsupported, actual: nil, error: reason}

      {:error, reason} ->
        %{case: test_case, status: :error, actual: nil, error: reason}
    end
  end

  defp run_case(%Case{load_error: {:missing, reason}}, _model, _opts), do: {:missing, reason}

  defp run_case(%Case{load_error: reason}, _model, _opts) when not is_nil(reason),
    do: {:error, reason}

  defp run_case(_test_case, {:missing, reason}, _opts), do: {:missing, reason}
  defp run_case(_test_case, {:exception, exception}, _opts), do: {:error, exception}

  defp run_case(test_case, model, opts) do
    case evaluate(test_case, model, opts) do
      {:ok, actual} ->
        if Comparator.semantic_equal?(actual, test_case.expected),
          do: {:passed, actual},
          else: {:failed, actual}

      {:error, %Boxic.FEEL.Error{code: :unsupported_expression} = error} ->
        {:unsupported, error}

      {:error, reason} when test_case.expect_error ->
        {:passed_error, reason}

      {:error, reason} ->
        {:error, reason}
    end
  rescue
    exception -> {:error, exception}
  end

  defp evaluate(test_case, model_result, opts) do
    with {:ok, model} <- model_result do
      inputs =
        Enum.reduce(test_case.inputs, %{}, fn
          {{namespace, name}, value}, acc ->
            if test_case.metadata[:case_type] == "decisionService" or
                 namespace == model.definitions.namespace do
              Map.put(acc, Boxic.DMN.Imports.name(model, namespace <> "#", name), value)
            else
              Map.update(acc, namespace, %{name => value}, &Map.put(&1, name, value))
            end

          {name, value}, acc ->
            Map.put(acc, name, value)
        end)

      case test_case.metadata[:case_type] do
        "decisionService" ->
          case Boxic.DMN.evaluate_service(
                 model,
                 test_case.metadata[:invocable_name],
                 inputs,
                 opts
               ) do
            {:ok, value} when is_map(value) ->
              {:ok, Map.get(value, test_case.decision_name, value)}

            result ->
              result
          end

        "bkm" ->
          Boxic.DMN.evaluate_bkm(model, test_case.metadata[:invocable_name], inputs, opts)

        _decision ->
          name =
            case test_case.metadata[:result_namespace] do
              nil ->
                test_case.decision_name

              namespace ->
                Boxic.DMN.Imports.name(model, namespace <> "#", test_case.decision_name)
            end

          Boxic.DMN.evaluate(model, name, inputs, opts)
      end
    end
  end
end
