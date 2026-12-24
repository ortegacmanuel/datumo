defmodule Datumo.Rules.Carry do
  @moduledoc """
  A step's story holds together (since 0.7.92): a field an event line shares
  with the command line, by name, has the command's value, unless the event
  line says the decider computes it (`derived(v)`). `student_id: "ana"` on
  the command is `student_id: "ana"` on the event.

  It checks the story itself, before any code runs: a value copied wrong
  from the board shows here, not as a failing story test later.

  A **warning** for now (`severity/0`); an app makes it an error with
  `strict: [:carry]` (`Datumo.Rules`). Pending entries: step titles.
  Without `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model.{Element, Story}

  @impl true
  def name, do: :carry

  @impl true
  def description, do: "an event line carries the command line's values, unless derived"

  @impl true
  def severity, do: :warning

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)

    for step <- Story.steps(module.__datumo_model__()),
        %Element{story: %{values: given}} <- [step.command],
        %Element{story: %{values: values} = story} = event <- step.events,
        {field, value} <- values,
        field not in story.derived,
        Keyword.has_key?(given, field),
        Keyword.fetch!(given, field) != value,
        do:
          {step.title,
           "#{step.title}: #{event.name}.#{field} is #{inspect(value)}, the command's " <>
             "#{inspect(Keyword.fetch!(given, field))}: carry the value, or mark it `derived(…)`"}
  end
end
