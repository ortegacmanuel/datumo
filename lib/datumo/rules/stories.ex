defmodule Datumo.Rules.Stories do
  @moduledoc """
  Every step tells its part of the story (since 0.7.92): each state change
  of the app writes its command line and its event lines with example
  values (`Datumo.Model.Line`). A step without them has no shape the model
  knows, nothing the story test checks, and adds nothing to the given of
  the steps after it.

  For now it covers state changes; views and automations join when their
  lines take values. A pack's slices aren't checked: their story is the
  pack's.

  A **warning** for now (`severity/0`); an app makes it an error with
  `strict: [:stories]` (`Datumo.Rules`). Pending entries: slice titles.
  Without `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model.{Slice, Story}

  @impl true
  def name, do: :stories

  @impl true
  def description, do: "every state change writes its lines with example values"

  @impl true
  def severity, do: :warning

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)

    for %Story.Step{repeat: false, slice: %Slice{type: :state_change}} = step <-
          Story.steps(module.__datumo_model__()),
        not Story.told?(step),
        do:
          {step.title,
           "#{step.title}: its command and event lines have no example values yet " <>
             "(`command Mod, field: value, …`; see Datumo.Model.Line)"}
  end
end
