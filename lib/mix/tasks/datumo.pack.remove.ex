defmodule Mix.Tasks.Datumo.Pack.Remove do
  @shortdoc "Removes a pack from the app: its slices become tombstones"
  @moduledoc """
  Removes a pack the app brought in (`Datumo.Gen.PackOps.remove/3`): its
  `pack` line gets `retired: <today>`. Its slices stay as tombstones, so
  the events it wrote stay readable and their types reserved; nothing of it
  runs or is served. Keep the package as a dependency: its event structs
  are the store's. The hooks module can go.

      mix datumo.pack.remove Datumo.Erasure
  """
  use Mix.Task

  @impl true
  def run([name]) do
    pack = Module.concat([name])
    Mix.Task.run("compile")
    ctx = Mix.DatumoGen.setup()

    Mix.DatumoGen.apply_change(
      Datumo.Gen.PackOps.remove(ctx, pack, Date.utc_today()),
      """

      #{inspect(pack)} is removed: its slices are tombstones. Left to do:
        * Keep its package in mix.exs: the store holds its events.
        * Delete its hooks module, and the app's views of its events you no longer need.
        * `mix datumo.check`.
      """
    )
  end

  def run(_args), do: Mix.raise("usage: mix datumo.pack.remove Pack.Module")
end
