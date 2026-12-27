defmodule Datumo.Rules.People do
  @moduledoc """
  Every person an actor names (`people:`, since 0.7.105) is at some step
  (`by`): a person in the legend that no step names gets a lane with
  nothing in it. A **warning** (`severity/0`): it prints and fails nothing.

  Pending entries: the people's names. Without `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model

  @impl true
  def name, do: :people

  @impl true
  def description, do: "every person an actor names is at some step (a warning)"

  @impl true
  def severity, do: :warning

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)
    model = module.__datumo_model__()
    named = for {_, s} <- Model.steps(model), p <- s.by, into: MapSet.new(), do: p

    for a <- model.actors,
        p <- a.people,
        not MapSet.member?(named, p),
        do: {p, "actors: #{inspect(a.name)} names #{inspect(p)}, but no step is `by` them"}
  end
end
