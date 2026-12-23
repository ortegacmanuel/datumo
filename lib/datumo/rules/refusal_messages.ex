defmodule Datumo.Rules.RefusalMessages do
  @moduledoc """
  Every reason a state change's scenarios expect its decider to refuse with
  has words for a person: a scenario's `says:` (or, in a model that still
  has them, the slice's `refusals` or the vocabulary's `message`; see «A
  refusal's words» in `Datumo.Model`). A screen, the API and MCP then all
  say the same thing, and a new refusal can't reach a person as a bare atom.

  It holds once the model says words for any refusal (a `says:`, a pack's
  words, an old `vocabulary`); before that it passes, so an app takes it up
  when it starts giving its refusals words. A pack's slices count too: their
  words are the pack's, or the app's.

  Pending entries: slice names (a pack's as `namespace/name`). Without
  `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model

  @impl true
  def name, do: :refusal_messages

  @impl true
  def description, do: "every refusal a scenario expects has its words"

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)
    model = module.__datumo_model__()

    if declared?(model.vocabulary) or
         Enum.any?(Model.slices(model), fn {_, s} -> s.refusals != [] end) do
      for {chapter, %{type: :state_change} = slice} <- Model.slices(model),
          reason <- Model.expected_refusals(slice),
          not Datumo.Vocabulary.message?(model, slice, reason),
          do:
            {slice.name,
             "#{chapter} / #{slice.name}: :#{reason} has no words " <>
               "(`expect {:error, :#{reason}}, says: \"…\"` in a scenario)"}
    else
      []
    end
  end

  defp declared?(%Model.Vocabulary{labels: [], values: [], messages: []}), do: false
  defp declared?(_vocabulary), do: true
end
