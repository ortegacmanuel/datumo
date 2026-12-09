defmodule Datumo.Rules.FrozenEvents do
  @moduledoc """
  A deployed event never changes. Its type, its field names and its tags
  (with their paths) are frozen in the lock file (`Datumo.Freeze`), and
  any change to them breaks this rule: a field removed, renamed or **added**,
  a tag added, removed or taken from another path, or a frozen type the model
  no longer knows.

  The way out is never to edit a deployed event: undo the change, or record the
  new fact as a new event and say in the model what it replaces
  (`Datumo.Model.replaced/2`).

  The lock is `freeze_lock:` in the config (default
  `priv/datumo/events.lock.json`), written by `mix datumo.freeze`. Without the
  file the rule passes: an app takes it on by freezing once.

  It has no pending entries and can't be switched off: `pending:` or `off:`
  for it is a configuration error.
  """
  @behaviour Datumo.Rules

  alias Datumo.Rules

  @impl true
  def name, do: :frozen_events

  @impl true
  def description, do: "deployed events don't change (the events lock)"

  @impl true
  def check(%Rules{model: nil}), do: []

  def check(%Rules{model: model} = config) do
    case Datumo.Freeze.read(Rules.path(config, config.freeze_lock)) do
      nil ->
        []

      lock ->
        Code.ensure_loaded!(model)
        model.__datumo_model__() |> Datumo.Freeze.contracts() |> Datumo.Freeze.breaches(lock)
    end
  end
end
