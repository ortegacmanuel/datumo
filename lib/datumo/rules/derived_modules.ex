defmodule Datumo.Rules.DerivedModules do
  @moduledoc """
  The model derives a slice's command and events from their lines (since
  0.7.95, `Datumo.Model.Derive`): a line names its module short
  (`command OpenCourse, …`), or says `own(OpenCourse)` when the app writes
  it by hand. A line naming its module in full (`Slices.OpenCourse.OpenCourse`)
  is the form of before, a second copy of what the line says.

  A **warning** for now (`severity/0`); an app makes it an error with
  `strict: [:derived_modules]` (`Datumo.Rules`). Pending entries: slice
  titles. Retired and pack slices are exempt. Without `model:` the rule
  passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model.{Element, Slice}

  @impl true
  def name, do: :derived_modules

  @impl true
  def description, do: "a slice's command and events are derived from their lines, or own(…)"

  @impl true
  def severity, do: :warning

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)

    for {_, %Slice{} = slice} <- Datumo.Model.slices(module.__datumo_model__()),
        slice.pack == nil,
        slice.status != :retired,
        %Element{module: mod, origin: nil} <- [slice.command | List.wrap(slice.produces)],
        is_atom(mod) and mod != nil do
      short = mod |> Module.split() |> List.last()

      {slice.name,
       "#{slice.name}: #{inspect(mod)} is written by hand: name it short on its line " <>
         "(#{short}, with its values) and delete its file, or keep it with own(#{short})"}
    end
  end
end
