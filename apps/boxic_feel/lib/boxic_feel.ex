defmodule Boxic.FEEL do
  @moduledoc """
  Parses and evaluates FEEL expressions.

  The public facade accepts FEEL source through `parse/1` and `evaluate/2`, or
  an already parsed syntax tree through `evaluate_ast/2`.
  """

  alias Boxic.FEEL.{
    AST,
    BFEEL,
    Diagnostics,
    Error,
    Evaluator,
    ExternalFunctions,
    Parser,
    Tokenizer
  }

  @type ast ::
          {:literal, term()}
          | {:identifier, String.t()}
          | {:unary, atom(), ast()}
          | {:binary, atom(), ast(), ast()}
          | {:list, [ast()]}
          | {:context, [{String.t(), ast()}]}
          | {:path, ast(), String.t()}
          | {:descendant, ast(), String.t()}
          | {:filter, ast(), ast()}
          | {:range, boolean(), boolean(), ast(), ast()}
          | {:in, ast(), ast()}
          | {:unary_test, atom(), ast()}
          | {:unary_tests, [ast()]}
          | {:sequence, ast(), ast()}
          | {:if, ast(), ast(), ast()}
          | {:for, String.t(), ast(), ast()}
          | {:for, [{String.t(), ast()}], ast()}
          | {:quantifier, :some | :every, String.t(), ast(), ast()}
          | {:between, ast(), ast(), ast()}
          | {:instance_of, ast(), String.t()}
          | {:function, [{String.t(), String.t() | nil}], ast()}
          | {:call, ast(), [ast() | {:named_arg, String.t(), ast()}]}
  @typedoc "A complete decision-table input entry with tests in source order."
  @type unary_tests :: :wildcard | {:positive | :negative, nonempty_list(ast())}

  @type context :: %{
          optional(
            String.t()
            | Boxic.FEEL.Diagnostics
            | Boxic.FEEL.ExternalFunctions
            | Boxic.FEEL.Types
          ) => term()
        }

  @typedoc """
  The FEEL dialect used for evaluation.

  `:b_feel` is the DMN 1.6 Business Friendly Enough Expression Language: it shares FEEL's
  grammar, but `null` only represents missing data. Operators and built-in functions that
  would return `null` because of an error return a value of their result type instead, such
  as `false`, `0`, or `""`.
  """
  @type dialect :: :feel | :b_feel

  @type option ::
          {:dialect, dialect()}
          | {:extensions, [module()]}
          | Diagnostics.option()
          | {:external_functions, module() | ExternalFunctions.t()}
          | {:external_function_precedence, :builtins | :registered}

  @doc """
  Parses a FEEL expression into Boxic's public AST representation.

      iex> Boxic.FEEL.parse("1 + 2")
      {:ok, {:binary, :plus, {:literal, Decimal.new("1")}, {:literal, Decimal.new("2")}}}
  """
  @spec parse(String.t()) :: {:ok, ast()} | {:error, Error.t()}
  def parse(expression), do: parse(expression, %{})

  @doc "Parse with in-scope names for longest-token matching. Context values are not evaluated."
  @spec parse(String.t(), context()) :: {:ok, ast()} | {:error, Error.t()}
  def parse(expression, context) when is_binary(expression) and is_map(context) do
    trimmed = String.trim(expression)

    if trimmed == "" do
      {:error, %Error{code: :empty_expression, message: "expression cannot be empty"}}
    else
      with {:ok, tokens} <- Tokenizer.tokens(trimmed, context),
           {:ok, ast, []} <- Parser.parse_expression(tokens),
           :ok <- AST.validate(ast) do
        {:ok, ast}
      else
        {:ok, _ast, rest} ->
          {:error, %Error{code: :invalid_syntax, message: "unexpected tokens: #{inspect(rest)}"}}

        {:error, %Error{} = error} ->
          {:error, error}
      end
    end
  end

  @doc """
  Parses and evaluates a FEEL expression.

      iex> Boxic.FEEL.evaluate("price * quantity", %{
      ...>   "price" => Decimal.new("12.50"),
      ...>   "quantity" => Decimal.new("2")
      ...> })
      {:ok, Decimal.new("25.00")}

  ## Options

    * `:error_mode` - `:lenient` (default) reports semantic errors and continues with null.
      `:strict` stops at the first semantic error and returns null for the evaluation.
    * `:missing_input` - use :report for evaluated missing names. Defaults to :ignore.
    * `:extensions` - trusted modules implementing Boxic.FEEL.Extension for this evaluation.
    * `:on_diagnostic` - unary function receiving a redacted event for each reported
      error or B-FEEL warning. Defaults to Logger. Syntax and host errors retain error tuples.
    * `:dialect` - `:feel` (the default) or `:b_feel`. See `t:dialect/0`.

          iex> Boxic.FEEL.evaluate(~S|"a" = 1|, %{}, dialect: :b_feel)
          {:ok, false}
  """
  @spec evaluate(String.t(), context(), [option()]) :: {:ok, term()} | {:error, Error.t()}
  def evaluate(expression, context \\ %{}, opts \\ [])
      when is_binary(expression) and is_map(context) and is_list(opts) do
    with {:ok, ast} <- parse(expression, context), do: evaluate_ast(ast, context, opts)
  end

  @doc """
  Lists standard built-ins by canonical FEEL spelling. Each entry has an AST
  identifier and overloads with named, typed parameters and a result type.
  Optional parameters can be omitted. A variadic parameter represents one
  or more arguments. Generic list elements are represented by "Any".
  """
  @spec functions() :: [map()]
  defdelegate functions(), to: Boxic.FEEL.Catalog

  @type reference_groups :: %{
          inputs: [[String.t()]],
          functions: [[String.t()]],
          bound: [[String.t()]],
          dynamic: [[String.t()]]
        }

  @doc """
  Collects sorted, distinct reference paths without executing the expression.
  Context keys disambiguate names. Functions include direct calls and built-in
  values. Bound references include parameters, iterators and local entries.
  Unresolved names inside filters are dynamic because row fields can shadow
  outer inputs. Paths stop at computed values such as calls and filters.
  """
  @spec references(String.t(), context()) :: {:ok, reference_groups()} | {:error, Error.t()}
  def references(source, context \\ %{}) do
    with {:ok, ast} <- parse(source, context), do: references_ast(ast, context)
  end

  @doc "Collects reference paths from a validated expression tree."
  @spec references_ast(ast(), context()) :: {:ok, reference_groups()} | {:error, Error.t()}
  def references_ast(ast, context \\ %{}) do
    with :ok <- AST.validate(ast), do: {:ok, Boxic.FEEL.References.collect(ast, context)}
  end

  @doc """
  Analyzes FEEL source using a map of input names to FEEL type declarations,
  for example %{"orders" => "list<context<total: number>>"}. Returns a type,
  references and static diagnostics. Scalar types are strings. Structural
  types use {:list, type}, {:range, type}, {:context, fields} or
  {:function, parameters, result}. Unresolved types are :unknown.

  No expression or registered function is evaluated. Supply a prebuilt
  external function registry for signature information. Extensions supply
  trusted type metadata. Syntax and invalid declarations return error tuples.
  """
  @spec analyze(String.t(), %{String.t() => String.t()}, [option()]) ::
          {:ok, map()} | {:error, Error.t()}
  def analyze(source, declarations \\ %{}, opts \\ []) when is_map(declarations) do
    with true <- Diagnostics.valid_options?(opts, [:dialect]),
         true <- Keyword.get(opts, :dialect, :feel) in [:feel, :b_feel],
         true <-
           is_nil(opts[:external_functions]) or
             is_struct(opts[:external_functions], ExternalFunctions),
         {:ok, context} <- evaluator_context(%{}, opts) do
      Boxic.FEEL.Extension.run(Keyword.get(opts, :extensions, []), fn ->
        Boxic.FEEL.Types.analyze(source, declarations, with_dialect(context, opts))
      end)
    else
      false ->
        {:error,
         Error.new(:invalid_option, "expected a dialect and prebuilt registry for analysis")}

      error ->
        error
    end
  end

  @doc """
  Infers a scalar result type from an expression and sample context without
  evaluating the expression. Returns a type name or `:unknown` for unresolved
  and compound results. Extension metadata is available via
  `Boxic.FEEL.Extension.catalog/1`.
  """
  @spec infer_scalar(String.t(), context(), [option()]) ::
          {:ok, String.t() | :unknown} | {:error, Error.t()}
  def infer_scalar(expression, context \\ %{}, opts \\ []) do
    with {:ok, context} <- evaluator_context(context, opts),
         {:ok, ast} <- parse(expression, context) do
      Diagnostics.expression(context, opts, fn ->
        {:ok, Boxic.FEEL.Types.infer_scalar(ast, with_dialect(context, opts))}
      end)
    end
  end

  @doc """
  Evaluates an AST previously returned by `parse/1`.

  Accepts the same options as `evaluate/3`.
  """
  @spec evaluate_ast(ast(), context(), [option()]) :: {:ok, term()} | {:error, Error.t()}
  def evaluate_ast(ast, context, opts \\ []) when is_map(context) and is_list(opts) do
    with :ok <- AST.validate(ast),
         {:ok, context} <- evaluator_context(context, opts),
         do:
           Diagnostics.expression(context, opts, fn ->
             Evaluator.eval(ast, with_dialect(context, opts))
           end)
  end

  @doc """
  Parses a complete unary-test entry without evaluating expressions or calling functions.

  Context keys supply names for longest-token matching. FEEL and B-FEEL share
  this grammar. A leading negation applies to the whole list of tests.

      iex> Boxic.FEEL.parse_unary_tests("-")
      {:ok, :wildcard}

      iex> Boxic.FEEL.parse_unary_tests("not(false, true)")
      {:ok, {:negative, [{:literal, false}, {:literal, true}]}}

      iex> Boxic.FEEL.parse_unary_tests("a-b", %{"a-b" => nil})
      {:ok, {:positive, [{:identifier, "a-b"}]}}
  """
  @spec parse_unary_tests(String.t(), context()) :: {:ok, unary_tests()} | {:error, Error.t()}
  def parse_unary_tests(expression, context \\ %{})
      when is_binary(expression) and is_map(context) do
    with {:ok, tokens} <- Tokenizer.tokens(expression, context), do: Parser.parse_entry(tokens)
  end

  @doc """
  Evaluates a FEEL unary test against `value`.

      iex> Boxic.FEEL.evaluate_unary_test(">= 18", Decimal.new("21"))
      {:ok, true}

  The result is `nil` when the test cannot be decided, for example when `value` is null or
  cannot be compared with the bounds of a range.
  A caller deciding whether a rule matches should treat that as not satisfied.
  """
  @spec evaluate_unary_test(String.t(), term(), context(), [option()]) ::
          {:ok, boolean() | nil} | {:error, Error.t()}
  def evaluate_unary_test(test_expression, value, context \\ %{}, opts \\ [])
      when is_binary(test_expression) and is_map(context) and is_list(opts) do
    if String.valid?(test_expression) do
      with {:ok, context} <- evaluator_context(context, opts),
           do:
             Diagnostics.expression(context, opts, fn ->
               Evaluator.evaluate_unary_test(test_expression, value, with_dialect(context, opts))
             end)
    else
      {:error, %Error{code: :invalid_syntax, message: "expression is not valid UTF-8"}}
    end
  end

  @doc """
  Selects the dialect for evaluations that use `context`.

  The choice also applies to functions defined in expressions evaluated with the returned
  context, because they capture it. This lets a host, such as a DMN evaluator, select the
  dialect once for a whole model.
  """
  @spec put_dialect(context(), dialect()) :: context()
  def put_dialect(context, :feel) when is_map(context), do: BFEEL.disable(context)
  def put_dialect(context, :b_feel) when is_map(context), do: BFEEL.enable(context)

  @doc """
  Returns the dialect selected by `context`, which is `:feel` unless `put_dialect/2` or the
  `:dialect` option chose another.
  """
  @spec dialect(context()) :: dialect()
  def dialect(context) when is_map(context),
    do: if(BFEEL.enabled?(context), do: :b_feel, else: :feel)

  @doc """
  Returns the dialect selected by a DMN expression language URI.

  Only the B-FEEL URI of DMN 1.6 selects `:b_feel`; every other language is treated as FEEL
  here, and deciding whether it is supported is left to the caller.

      iex> Boxic.FEEL.dialect_for_language("https://www.omg.org/spec/DMN/20240513/B-FEEL/")
      :b_feel
  """
  @spec dialect_for_language(String.t() | nil) :: dialect()
  def dialect_for_language(language) do
    if language == BFEEL.language(), do: :b_feel, else: :feel
  end

  defp with_dialect(context, opts) do
    case Keyword.fetch(opts, :dialect) do
      :error -> context
      {:ok, dialect} when dialect in [:feel, :b_feel] -> put_dialect(context, dialect)
      {:ok, other} -> raise ArgumentError, "unknown FEEL dialect: #{inspect(other)}"
    end
  end

  defp evaluator_context(context, opts) do
    if Diagnostics.valid_options?(opts, [:dialect]),
      do: external_context(context, opts),
      else: {:error, Error.new(:invalid_option, "unknown or malformed FEEL evaluation options")}
  end

  defp external_context(context, opts) do
    case Keyword.get(opts, :external_functions) do
      nil ->
        {:ok, context}

      registry ->
        precedence = Keyword.get(opts, :external_function_precedence, :builtins)

        if precedence in [:builtins, :registered] do
          {:ok, ExternalFunctions.attach(context, registry, precedence)}
        else
          {:error,
           Error.new(
             :invalid_option,
             "external_function_precedence must be :builtins or :registered"
           )}
        end
    end
  end
end
