defmodule Datumo.Rules.Loop do
  @moduledoc """
  Every state change a person calls shows its result somewhere they may look
  (see `Datumo.Loop`): some view whose access reaches the caller's reads an
  event it produces, directly or through the automations it sets going. A
  state change no such view shows is a **blind action**: after it, the person
  can't see what changed.

  It runs on the model alone, so it holds for apps without pages too (API,
  MCP). Not served slices, `:system` ones and a pack's are left out.

  A **warning** for now (`severity/0`): it prints its breaches and fails
  nothing. Pending entries: slice names. Without `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  @impl true
  def name, do: :loop

  @impl true
  def description,
    do: "every state change a person calls has a view they may read showing its result"

  @impl true
  def severity, do: :warning

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)
    model = module.__datumo_model__()

    for {chapter, slice} <- Datumo.Loop.blind(model) do
      events = Enum.map_join(slice.produces, ", ", &to_string(&1.name))

      {slice.name,
       "#{inspect(slice.name)} (#{chapter}): no view its caller (#{inspect(slice.access)}) " <>
         "may read shows what it produces (#{events}), even after automations; " <>
         "add or open a view that reads one of them"}
    end
  end
end
