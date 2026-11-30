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
  def fact_path do
    Application.get_env(Mix.Project.config()[:app], :fact_path, "data/fact_db")
  end
end
