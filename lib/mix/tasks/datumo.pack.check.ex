defmodule Mix.Tasks.Datumo.Pack.Check do
  @shortdoc "In a pack's repo: fails when a released model version or event type changed"
  @moduledoc """
  For a pack's CI (`Datumo.Pack.Lock`): fails when a model version or event
  type it released changed or is gone, or one isn't locked.

      mix datumo.pack.check
      mix datumo.pack.check Datumo.Erasure
  """
  use Mix.Task

  @impl true
  def run(args) do
    Mix.Task.run("compile")
    pack = pack!(args)

    case Datumo.Pack.Lock.check(pack) do
      [] ->
        Mix.shell().info("#{inspect(pack)}: every released model version and event type holds.")

      problems ->
        Mix.raise("#{inspect(pack)}:\n" <> Enum.map_join(problems, "\n", &"  * #{&1}"))
    end
  end

  @doc false
  # The pack named, or the project's only one.
  def pack!([name]) do
    pack = Module.concat([name])

    if Code.ensure_loaded?(pack) and function_exported?(pack, :__datumo_pack__, 0),
      do: pack,
      else: Mix.raise("#{name} isn't a pack (use Datumo.Pack)")
  end

  def pack!([]) do
    app = Mix.Project.config()[:app]
    {:ok, modules} = :application.get_key(app, :modules)

    packs =
      Enum.filter(modules, fn m ->
        Code.ensure_loaded?(m) and function_exported?(m, :__datumo_pack__, 0)
      end)

    case packs do
      [pack] ->
        pack

      [] ->
        Mix.raise("#{app} defines no pack (use Datumo.Pack)")

      packs ->
        Mix.raise(
          "#{app} defines #{length(packs)} packs: name one (#{Enum.map_join(packs, ", ", &inspect/1)})"
        )
    end
  end

  def pack!(_args), do: Mix.raise("usage: mix datumo.pack.check [Pack.Module]")
end
