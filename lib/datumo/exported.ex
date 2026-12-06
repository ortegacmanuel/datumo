defmodule Datumo.Exported do
  @moduledoc false

  # `function_exported?/3` doesn't load the module: in an app started
  # interactively (dev, test) a module isn't loaded until something calls it,
  # so an optional callback (`scope/1`, `identify/1`, `audit/1`…) would look
  # missing on its first use. Every optional callback is checked here.
  def exported?(module, fun, arity),
    do: is_atom(module) and Code.ensure_loaded?(module) and function_exported?(module, fun, arity)
end
