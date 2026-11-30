defmodule Mix.Tasks.Datumo.Setup do
  @shortdoc "Creates the app's FACT store if it doesn't exist"
  @moduledoc """
  Creates the app's FACT store at its `:fact_path` (`config :my_app,
  fact_path: …`, default `data/fact_db`) unless it's already there.

  It goes in the `setup`, `test` and `phx.server` aliases: without the store
  created, the app's `fact_db/0` raises after two seconds, and the first time
  it bites is on `mix phx.server`, where it looks like a LiveView crash. A
  release runs no aliases, so a deployment creates the store as its own step.
  """
  use Mix.Task

  @impl true
  def run(_argv) do
    path = Mix.Tasks.Datumo.Reset.fact_path()

    unless File.exists?(Path.join(path, ".bootstrap")) do
      Mix.Task.run("fact.create", ["--path", path, "--name", "fact_db"])
    end
  end
end
