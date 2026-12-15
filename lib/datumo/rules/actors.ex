defmodule Datumo.Rules.Actors do
  @moduledoc """
  The model's actors and its slices' `access` agree (see «Actors» in
  `Datumo.Model`): every `access` a slice names is a declared actor, and
  every declared actor is some slice's `access`. A screen, the API and MCP
  then know who each slice is for, and a home can't be for no one.

  It holds once the model declares `actors`; before that it passes, so an app
  takes it up when it starts naming who uses it. `:public` needs no
  declaration; `:system` is the app's own code. A pack's slices count too:
  their `access` is the app's to declare (`:signed_in` for `datumo_auth`).

  Pending entries: slice names (a pack's as `namespace/name`) or actor names.
  Without `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model

  @impl true
  def name, do: :actors

  @impl true
  def description, do: "every slice's access is a declared actor, and every actor some slice's"

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)
    model = module.__datumo_model__()

    if model.actors == [] do
      []
    else
      declared = MapSet.new(model.actors, & &1.name)
      slices = Model.slices(model)

      undeclared =
        for {chapter, slice} <- slices,
            access = slice.access,
            access not in [nil, :public, :system],
            not MapSet.member?(declared, access),
            do:
              {slice.name,
               "#{chapter} / #{slice.name}: `access #{inspect(access)}` isn't a declared actor " <>
                 "(`actor #{inspect(access)}, \"…\"` in `actors`)"}

      named = MapSet.new(slices, fn {_, s} -> s.access end)

      unused =
        for a <- model.actors,
            a.name != :public,
            not MapSet.member?(named, a.name),
            do: {to_string(a.name), "actors: #{inspect(a.name)} is no slice's `access`"}

      undeclared ++ unused
    end
  end
end
