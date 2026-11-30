defmodule Mix.Tasks.Datumo.Setup do
  @shortdoc "Creates the app's FACT store if it doesn't exist"
  @moduledoc """
  Creates the app's FACT store at its `:fact_path` (`config :my_app,
  fact_path: …`, default `data/fact_db`) unless it's already there. It reads
  `config/runtime.exs` too, where production sets the path, so
  `MIX_ENV=prod mix datumo.setup` on the server creates the store where the
  release will look for it. The path must end in `/fact_db`, the database's
  name, or the task stops: see the comment in `run/1`.

  It goes in the `setup`, `test` and `phx.server` aliases: without the store
  created, the app's `fact_db/0` raises after two seconds, and the first time
  it bites is on `mix phx.server`, where it looks like a LiveView crash. A
  release runs no aliases, so a deployment creates the store as its own step.
  """
  use Mix.Task

  @impl true
  def run(_argv) do
    path = Mix.Tasks.Datumo.Reset.fact_path()

    # `fact.create --path P --name fact_db` writes the store into `P` only when
    # `P` already ends in `fact_db`; otherwise into `P/fact_db`, one folder
    # deeper than the app opens.
    if Path.basename(path) != "fact_db" do
      Mix.raise(
        ":fact_path must end in /fact_db (it is #{inspect(path)}): FACT would create " <>
          "the store in #{inspect(Path.join(path, "fact_db"))}, and the app opens #{inspect(path)}"
      )
    end

    unless File.exists?(Path.join(path, ".bootstrap")) do
      Mix.Task.run("fact.create", ["--path", path, "--name", "fact_db"])
    end
  end
end
