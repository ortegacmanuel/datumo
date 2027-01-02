defmodule Datumo.Rules.SliceContract do
  @moduledoc """
  A slice's `decider.ex` or `read_model.ex` defines only the contract's
  functions: `query`, `append_condition`, `initial_state`, `apply_event`,
  `execute`, `next_query`, `project`, a read model's `scope` (see
  `Datumo.Identity`), `args` (see `Datumo.Web`), `generated` and `visible?`
  (`Datumo.StateView`). Anything else is logic that
  `Datumo.Decide` and `Datumo.StateView` don't see and the board doesn't
  describe; it belongs in the event, the command or a domain module.

  Pending entries: slice folders.
  """
  @behaviour Datumo.Rules

  alias Datumo.Rules

  @contract ~w(query append_condition initial_state apply_event execute next_query project scope args generated visible?)

  @impl true
  def name, do: :slice_contract

  @impl true
  def description, do: "decider.ex and read_model.ex define only the contract's functions"

  @impl true
  def check(config) do
    for file <- Path.wildcard("#{Rules.slices(config)}/*/{decider,read_model}.ex"),
        [_, fun] <- Regex.scan(~r/^\s*defp?\s+([a-z_][a-zA-Z0-9_?!]*)/m, File.read!(file)),
        fun not in @contract,
        uniq: true,
        do: {Rules.slice_of(file), "#{Rules.relative(config, file)}: defines #{fun}"}
  end
end
