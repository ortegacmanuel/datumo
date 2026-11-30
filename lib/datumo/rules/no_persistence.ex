defmodule Datumo.Rules.NoPersistence do
  @moduledoc """
  Ecto is here for one thing: commands as `embedded_schema` + `Ecto.Changeset`.
  The store is FACT and read models are folded, so nothing under `lib/` may
  define a Repo, a persisted schema or a migration. An agent reaching for them
  is drifting towards a database the app doesn't have.

  Pending entries: files, relative to the app's root.
  """
  @behaviour Datumo.Rules

  alias Datumo.Rules

  @forbidden [
    {~r/\buse Ecto\.Repo\b/, "an Ecto.Repo"},
    {~r/^\s*schema\s+"/m, "a persisted schema (`schema \"...\"`); use `embedded_schema`"},
    {~r/\buse Ecto\.Migration\b/, "a migration"}
  ]

  @impl true
  def name, do: :no_persistence

  @impl true
  def description, do: "lib/ has no Repo, no persisted schema and no migration"

  @impl true
  def check(config) do
    for file <- Path.wildcard(Rules.path(config, "lib/**/*.ex")),
        {pattern, what} <- @forbidden,
        File.read!(file) =~ pattern,
        relative = Rules.relative(config, file),
        do: {relative, "#{relative}: #{what}"}
  end
end
