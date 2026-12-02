defmodule Datumo.Rules.ReferenceModel do
  @moduledoc """
  The model in code matches the reference model, slice by slice
  (`Datumo.Model.diff/2`): the same slices, kinds and names, and the same tags
  on the events the reference knows them for.

  The reference is `Datumo.Model` JSON at `reference:` in the config, written
  by whatever translates the modelling tool's board into Datumo's model (the
  build kit, for eventmodelers.ai). Datumo doesn't know the tool. Without
  `model:`, `reference:` or the file, the rule has nothing to compare and
  passes.

  Pending entries: slice names. An app moving into the model lists the slices
  it hasn't declared yet; each one it declares leaves the list.
  """
  @behaviour Datumo.Rules

  alias Datumo.Rules

  @impl true
  def name, do: :reference_model

  @impl true
  def description, do: "the model in code matches the reference model"

  @impl true
  def check(%Rules{model: nil}), do: []

  def check(%Rules{model: model} = config) do
    case Rules.reference(config) do
      nil ->
        []

      reference ->
        Code.ensure_loaded!(model)
        Datumo.Model.diff(model.__datumo_model__(), reference)
    end
  end
end
