defmodule Datumo.Rules.Stories do
  @moduledoc """
  Every step tells its part of the story (since 0.7.92): each state change
  of the app writes its command line and its event lines with example
  values (`Datumo.Model.Line`); each view (since 0.7.94) its rows; each
  automation its to-do row and its lines. A step without them has no
  shape the model knows, nothing the story test checks, and adds nothing to
  the given of the steps after it. A pack's slices aren't checked: their
  story is the pack's.

  A **warning** for now (`severity/0`); an app makes it an error with
  `strict: [:stories]` (`Datumo.Rules`). Pending entries: slice titles.
  Without `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model.{Slice, Story}

  @impl true
  def name, do: :stories

  @impl true
  def description,
    do: "every state change, view and automation writes its lines with example values"

  @impl true
  def severity, do: :warning

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)

    for %Story.Step{repeat: false, slice: %Slice{type: type}} = step <-
          Story.steps(module.__datumo_model__()),
        type in [:state_change, :state_view, :automation],
        not Story.told?(step),
        do: {step.title, "#{step.title}: #{untold(type)} (see Datumo.Model.Line)"}
  end

  defp untold(:state_change),
    do: "its command and event lines have no example values yet (`command Mod, field: value, …`)"

  defp untold(:state_view),
    do: "its read model line shows no rows yet (`read_model Mod, rows: [[field: value, …]]`)"

  defp untold(:automation),
    do:
      "its to-do row and lines have no example values yet " <>
        "(`todo \"View\", row: [field: value, …]`, `command Mod, field: value, …`)"
end
