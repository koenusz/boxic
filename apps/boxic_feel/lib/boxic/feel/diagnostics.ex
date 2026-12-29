defmodule Boxic.FEEL.Diagnostics do
  @moduledoc """
  Runtime reporting for DMN 1.6 §7.3.8. Events contain no model text or input values.
  """
  require Logger
  alias Boxic.FEEL.Error

  @options [
    :missing_input,
    :extensions,
    :error_mode,
    :on_diagnostic,
    :external_functions,
    :external_function_precedence
  ]
  @type event :: %{severity: :error | :warning, code: atom(), operation: atom()}
  @type option ::
          {:missing_input, :ignore | :report}
          | {:error_mode, :strict | :lenient}
          | {:on_diagnostic, (event() -> term())}

  @doc false
  def valid_options?(opts, extra) do
    Keyword.keyword?(opts) and Enum.all?(Keyword.keys(opts), &(&1 in @options or &1 in extra))
  end

  # An opaque reference scopes the strict stop to the evaluation that started it.
  # Nested FEEL calls inside the model share that scope. No state remains in closures.
  @doc false
  def run(opts, fun) do
    if Keyword.keyword?(opts) do
      mode = Keyword.get(opts, :error_mode, :lenient)
      sink = Keyword.get(opts, :on_diagnostic, &log/1)

      missing = Keyword.get(opts, :missing_input, :ignore)

      if mode in [:strict, :lenient] and is_function(sink, 1) and missing in [:ignore, :report] do
        Boxic.FEEL.Extension.run(Keyword.get(opts, :extensions, []), fn ->
          Boxic.FEEL.Numeric.run(fn -> scoped(mode, sink, missing, fun) end)
        end)
      else
        {:error,
         Error.new(:invalid_option, "invalid diagnostic mode, missing-input option or handler")}
      end
    else
      {:error, {:invalid_options, opts}}
    end
  end

  @doc false
  def expression(context, opts, fun) do
    if opts == [] and Map.get(context, __MODULE__) == :model and Process.get(__MODULE__),
      do: fun.(),
      else: Boxic.FEEL.Semantics.with_profile(nil, fn -> run(opts, fun) end)
  end

  @doc false
  def missing_input do
    if match?({_, _, _, :report}, Process.get(__MODULE__)),
      do: report(:missing_input, :identifier)
  end

  defp scoped(mode, sink, missing, fun) do
    token = make_ref()
    prior = Process.put(__MODULE__, {token, mode, sink, missing})

    try do
      case fun.() do
        {:ok, value} -> {:ok, Boxic.FEEL.OrderedContext.public(value)}
        other -> other
      end
    catch
      {__MODULE__, ^token} -> {:ok, nil}
    after
      if prior, do: Process.put(__MODULE__, prior), else: Process.delete(__MODULE__)
    end
  end

  defp log(event),
    do: Logger.warning("FEEL #{event.severity} in #{event.operation} (#{event.code})")

  @doc false
  def report(code, operation, severity \\ :error) do
    event = %{code: code, severity: severity, operation: operation}

    case Process.get(__MODULE__) do
      nil ->
        log(event)

      {token, mode, sink, _} ->
        sink.(event)
        if mode == :strict and severity == :error, do: throw({__MODULE__, token})
    end

    :ok
  end

  @doc false
  def recover({:error, %Error{code: code}}, operation)
      when code in [:type_error, :evaluation_error, :arity_error, :duplicate_key] do
    report(code, operation)
    {:ok, nil}
  end

  def recover(other, _), do: other
end
