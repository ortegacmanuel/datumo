defmodule Datumo.Rules.ReadsOnce do
  @moduledoc """
  A view's step says what it reads anew (since 0.7.94): the event types
  new since the view's previous step on the timeline. A type read at an
  earlier step of the view is read still; saying it again draws an arrow
  that adds nothing. A step that reads nothing new says no `reads`.

  A **warning** for now (`severity/0`); an app makes it an error with
  `strict: [:reads_once]` (`Datumo.Rules`). Pending entries: step titles.
  Without `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model.Story

  @impl true
  def name, do: :reads_once

  @impl true
  def description, do: "a view's step reads only what's new since the view's previous step"

  @impl true
  def severity, do: :warning

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)

    module.__datumo_model__()
    |> Story.steps()
    |> Enum.filter(&(&1.slice.type == :state_view))
    |> Enum.reduce({%{}, []}, fn step, {seen, found} ->
      before = Map.get(seen, step.slice.name, %{})

      again =
        for type <- step.reads,
            Map.has_key?(before, type),
            do:
              {step.title,
               "#{step.title}: reads #{type} again (#{inspect(before[type])} reads it): " <>
                 "a step says only what's new since the view's previous step"}

      seen =
        Map.put(seen, step.slice.name, Map.merge(Map.new(step.reads, &{&1, step.title}), before))

      {seen, found ++ again}
    end)
    |> elem(1)
  end
end
