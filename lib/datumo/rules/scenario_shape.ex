defmodule Datumo.Rules.ScenarioShape do
  @moduledoc """
  A scenario is `given |> decide or read |> expect` (`Datumo.Scenario`), with no
  helpers. A scenario reads its `given` through the slice's own query; a helper
  function or a direct call to the Decider or ReadModel would let a test fold
  events by hand, past a query that doesn't select them. A test file tagged
  `@moduletag :extra` is outside the rule.

  Pending entries: slice folders.
  """
  @behaviour Datumo.Rules

  alias Datumo.Rules

  @impl true
  def name, do: :scenario_shape

  @impl true
  def description, do: "a scenario is given |> decide or read |> expect, with no helpers"

  @impl true
  def check(config) do
    for file <- Path.wildcard("#{Rules.test_slices(config)}/*/{decider,read_model}_test.exs"),
        source = File.read!(file),
        not Datumo.Rules.BoardScenarios.extra?(source),
        offence <- offences(source),
        do: {Rules.slice_of(file), "#{Rules.relative(config, file)}: #{offence}"}
  end

  defp offences(source) do
    helpers =
      for [_, name] <- Regex.scan(~r/^\s*defp?\s+([a-z_]\w*[?!]?)/m, source),
          do: "helper function #{name}"

    direct =
      for [_, module, fun] <-
            Regex.scan(
              ~r/\b(Decider|ReadModel)\.(execute|apply_event|initial_state|project|query|next_query)\b/,
              source
            ),
          uniq: true,
          do: "calls #{module}.#{fun} directly; use decide/3 or read/3"

    import =
      if source =~ ~r/^\s*import Datumo\.Scenario\b/m,
        do: [],
        else: ["doesn't import Datumo.Scenario"]

    helpers ++ direct ++ import
  end
end
