defmodule Mix.Tasks.Datumo.Pack.Lock do
  @shortdoc "In a pack's repo: locks its released model versions and event types"
  @moduledoc """
  Run in a pack's repo before a release: adds to `Datumo.Pack.Lock`'s
  files the model versions and event types not locked yet. Commit them.

      mix datumo.pack.lock            # the project's pack
      mix datumo.pack.lock Datumo.Erasure
  """
  use Mix.Task

  @impl true
  def run(args) do
    Mix.Task.run("compile")
    pack = Mix.Tasks.Datumo.Pack.Check.pack!(args)
    {versions, types} = Datumo.Pack.Lock.lock(pack)

    Mix.shell().info(
      "#{inspect(pack)}: locked #{length(versions)} new model version(s) #{inspect(versions)} " <>
        "and #{length(types)} new event type(s)."
    )

    case Datumo.Pack.Lock.check(pack) do
      [] ->
        :ok

      problems ->
        Mix.raise("the lock is broken:\n" <> Enum.map_join(problems, "\n", &"  * #{&1}"))
    end
  end
end
