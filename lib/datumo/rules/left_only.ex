defmodule Datumo.Rules.LeftOnly do
  @moduledoc """
  A step reads only what happened before it (since 0.7.94): every event
  type a view's step says it `reads` is produced by a step above it on the
  timeline. A view can't show what hasn't happened yet: its rows at that
  step couldn't hold the event, and the story couldn't check them.

  An event no step of the story produces (a chapter's contract event, one
  produced elsewhere, a pack's) may be read at any step: it comes from
  outside the story.

  A state change needs no such check: its given is the event lines above
  its step, by construction. What its decider's query reads is code, the
  whole set the decision may weigh at any point (as a view's code reads the
  union of its steps' reads); the story shows the cases it tells.

  An **error** since 0.7.97 (a warning before): it's Event Modeling's one
  hard rule of order, "a view uses only events to its left". Everything
  else about order (state change, then the view that shows it) is a
  convention, never checked. An app still moving lists its steps under
  `pending: [left_only: [...]]` (`Datumo.Rules`). Without `model:` the rule
  passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model.Story

  @impl true
  def name, do: :left_only

  @impl true
  def description, do: "a view's step reads only events produced above it"

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)
    problems(module.__datumo_model__())
  end

  @doc """
  `[{step, message}]`, each read of `model` (a `%Datumo.Model{}`, the app's
  or a reference's) of an event no step above it produces (since 0.7.99,
  for `mix datumo.validate`'s board arrows).
  """
  def problems(%Datumo.Model{} = model) do
    steps = model |> Story.steps() |> Enum.map(&own_reads(&1, model))

    first =
      steps
      |> Enum.flat_map(fn step -> for type <- produced(step), do: {type, step.title} end)
      |> Enum.reverse()
      |> Map.new()

    steps
    |> Enum.with_index()
    |> Enum.flat_map(fn {step, i} ->
      above = steps |> Enum.take(i) |> Enum.flat_map(&produced/1) |> MapSet.new()

      for type <- step.reads,
          Map.has_key?(first, type),
          not MapSet.member?(above, type),
          do:
            {step.title,
             "#{step.title}: reads #{type}, which no step above it produces " <>
               "(#{inspect(Map.fetch!(first, type))} does, later): move the read to a step " <>
               "after it (a repeat of the view)"}
    end)
  end

  # A view whose own step doesn't say what it reads (a reference written
  # without `step_reads`) reads the view's union less what its repeats say.
  defp own_reads(%Story.Step{slice: %{type: :state_view, story: nil} = view} = step, model) do
    later =
      for {_, %{type: :repeat, repeats: name, story: %{reads: reads}}} <-
            Datumo.Model.steps(model),
          name == view.name,
          r <- reads,
          do: r

    %{step | reads: Enum.map(view.reads, &to_string/1) -- Enum.map(later, &to_string/1)}
  end

  defp own_reads(step, _model), do: step

  defp produced(%Story.Step{slice: %{type: type}, events: events})
       when type in [:state_change, :automation],
       do: for(e <- events, do: e.name)

  defp produced(_step), do: []
end
