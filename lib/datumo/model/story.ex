defmodule Datumo.Model.Story do
  @moduledoc """
  The model's story (since 0.7.92): the steps of the timeline written with
  their example values (`Datumo.Model.Line`), told in `model.ex` order.

  A step's **given** is its place: every event line above it, across
  chapters, as its values say it. Nobody writes it. Retired slices, a pack's
  slices (their story is the pack's), a chapter's contract events and steps
  without values add nothing.

  A state change's step, or a repeat of one, is **checked** by `mix test`
  (`Datumo.Model.Test`): its decider reads the given with its production
  queries, decides the command line's values, and must produce exactly its
  event lines, in order. A value the server fills (`generated(v)`) is the
  line's, as if the server had filled it.
  """

  alias Datumo.Model
  alias Datumo.Model.{Element, Slice}

  defmodule Step do
    @moduledoc """
    One step of the story: its chapter, its title, the slice it is (a
    repeat's original), its command line and its event lines.
    """
    defstruct [:chapter, :title, :slice, :command, events: [], repeat: false]
  end

  @doc """
  The steps of the story, in order: the live slices of the app (not a
  pack's) and the repeats with lines.
  """
  def steps(%Model{} = model) do
    originals = for {_, s} <- Model.all_slices(model), into: %{}, do: {s.name, s}

    for {chapter, step} <- Model.steps(model),
        slice = original(step, originals),
        slice != nil,
        slice.pack == nil,
        slice.status != :retired,
        not match?({:retired, _}, slice.status),
        do: %Step{
          chapter: chapter,
          title: step.name,
          slice: slice,
          command: step.command,
          events: List.wrap(step.produces),
          repeat: step.type == :repeat
        }
  end

  defp original(%Slice{type: :repeat, repeats: title}, originals), do: Map.get(originals, title)
  defp original(%Slice{} = slice, _originals), do: slice

  @doc "Whether a step is written with its values: its command line and every event line."
  def told?(%Step{command: %Element{story: %{}}, events: [_ | _] = events}),
    do: Enum.all?(events, &match?(%Element{story: %{}}, &1))

  def told?(%Step{}), do: false

  @doc "The steps `mix test` checks: the told steps of state changes."
  def checked(%Model{} = model) do
    for %Step{slice: %Slice{type: :state_change}} = step <- steps(model), told?(step), do: step
  end

  @doc "A step's given: the events of the told steps above it, as structs."
  def given(%Model{} = model, title) do
    model
    |> steps()
    |> Enum.take_while(&(&1.title != title))
    |> Enum.flat_map(fn step ->
      for %Element{story: %{values: values}, module: module} <- step.events,
          is_atom(module),
          do: struct!(module, values)
    end)
  end

  @doc "A step's command, from its line's values."
  def command(%Step{command: %Element{module: module, story: %{values: values}}}),
    do: struct!(module, values)

  @doc "A step's events, from its lines' values."
  def events(%Step{events: events}),
    do:
      for(
        %Element{module: module, story: %{values: values}} <- events,
        do: struct!(module, values)
      )

  @doc """
  Checks one step: `{:ok, events}` when the decider, given the step's
  history, decides its command into exactly its events; `{:error, message}`
  otherwise.
  """
  def check(model, title) do
    model = model(model)

    case Enum.find(steps(model), &(&1.title == title)) do
      nil ->
        {:error, "no step #{inspect(title)} in the model's story"}

      step ->
        given = given(model, title)
        expected = events(step)

        run =
          Datumo.Scenario.decide(
            Datumo.Scenario.given(given),
            step.slice.decider,
            command(step),
            personal: Model.personal(model)
          )

        if run.value == {:ok, expected} do
          {:ok, expected}
        else
          {:error,
           "story: #{title}#{if step.repeat, do: " (repeats #{inspect(step.slice.name)})"}\n" <>
             "given (the event lines above it): #{length(given)} event(s)\n" <>
             "the decision isn't the step's event lines\n" <>
             "expected: #{inspect({:ok, expected}, pretty: true)}\n" <>
             "result: #{inspect(run.value, pretty: true)}" <> Datumo.Scenario.unread(run)}
        end
    end
  rescue
    error ->
      {:error,
       "story: #{title}\nthe slice raised:\n" <> Exception.format(:error, error, __STACKTRACE__)}
  end

  defp model(%Model{} = model), do: model
  defp model(module) when is_atom(module), do: module.__datumo_model__()
end
