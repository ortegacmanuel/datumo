defmodule Mix.Tasks.Datumo.Reset do
  @shortdoc "Deletes the test FACT store"
  @moduledoc """
  Deletes the app's FACT store, **only in `:test`** and only when its
  `:fact_path` contains `test`: dev and production stores are never touched.

  It goes first in the `test` alias, so every run starts from an empty store.
  Without it the store grows on every run; in the project the kit came from it
  reached 832 MB and 207,088 files, and the suite went from ~95 s to ~430 s.
  """
  use Mix.Task

  @impl true
  def run(_argv) do
    path = fact_path()
    if Mix.env() == :test and String.contains?(path, "test"), do: File.rm_rf!(path)
  end

  @doc false
  # A mix task sees `config.exs` and the env's file, not `runtime.exs`: only
  # `mix run` and the app's start read it. Production sets `:fact_path` there
  # (from `FACT_PATH`), so without reading it the task would fall back to the
  # relative default and create the store somewhere the app doesn't look.
  def fact_path do
    app = Mix.Project.config()[:app]
    runtime = Path.join(Path.dirname(Mix.Project.project_file()), "config/runtime.exs")

    # Only the path is taken from it; nothing is put into the app's env, which
    # `put_all_env/2` would overwrite key by key instead of merging.
    from_runtime =
      if File.exists?(runtime) do
        runtime
        |> Config.Reader.read!(env: Mix.env(), target: Mix.target())
        |> Keyword.get(app, [])
        |> Keyword.get(:fact_path)
      end

    from_runtime || Application.get_env(app, :fact_path, "data/fact_db")
  end
end
