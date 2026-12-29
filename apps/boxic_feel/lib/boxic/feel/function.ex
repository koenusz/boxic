defmodule Boxic.FEEL.Function do
  @moduledoc """
  FEEL user-defined function closure.
  """

  # For boxed functions, body is a projection for type inspection. The
  # implementation evaluates the original DMN nodes in the declaring model.
  defstruct [:params, :body, :closure, :implementation]

  @type t :: %__MODULE__{
          params: [{String.t(), String.t() | {:declared, term()} | nil}],
          body: term(),
          closure: map(),
          implementation: (list() -> {:ok, term()} | {:error, term()}) | nil
        }
end
