defmodule Datumo.Gen.Covered do
  @moduledoc """
  The scenarios the story already tells (since 0.7.95): a slice's scenario
  with the same given, the same command (or a view's same args) and the
  same expected result as the slice's own step on the timeline. The story
  checks it in `mix test` (`Datumo.Model.Story`), so the scenario says it a
  second time; `mix datumo.scenarios.covered` lists them, and removes them
  with `--remove`. Keeping one is allowed.

  Only a scenario written literally is compared (its `expect` a value, not
  a pattern); a given in the shape FACT appends never matches a struct.
  """

  alias Datumo.Model
  alias Datumo.Model.{Slice, Story}

  @doc "`[%{slice:, scenario:, module:, inline?:}]`, in model order."
  def find(%Model{} = model) do
    steps = Story.steps(model)

    for {_, %Slice{scenarios_module: module} = slice} <- Model.slices(model),
        is_atom(module) and module != nil,
        Code.ensure_loaded?(module) and function_exported?(module, :__datumo_scenarios__, 0),
        step = Enum.find(steps, &(&1.title == slice.name and not &1.repeat)),
        step != nil and Story.told?(step),
        told = told(model, step),
        told != nil,
        %{name: name} <- module.__datumo_scenarios__().scenarios,
        same?(module.__datumo_scenario__(name), told),
        do: %{slice: slice.name, scenario: name, module: module, inline?: inline?(module)}
  end

  defp told(model, %Story.Step{slice: %Slice{type: :state_change}} = step) do
    %{
      given: Story.given(model, step.title),
      action: :decide,
      input: Story.command(step),
      expected: {:ok, Story.events(step)}
    }
  rescue
    _ -> nil
  end

  defp told(model, %Story.Step{slice: %Slice{type: :state_view}} = step) do
    %{
      given: Story.given(model, step.title),
      action: :read,
      input: step.read_model.story.args,
      expected: Story.shown(step)
    }
  rescue
    _ -> nil
  end

  defp told(_model, _step), do: nil

  defp same?(scenario, told) do
    scenario.action == told.action and scenario.given == told.given and
      scenario.input == told.input and scenario.expected == told.expected
  end

  # Inline scenarios (`scenarios do … end`) are compiled from the model's file.
  defp inline?(module) do
    case Datumo.Gen.Shape.source(module) do
      {:ok, file} -> Path.basename(file) != "scenarios.ex"
      _ -> false
    end
  end
end
