defmodule Mix.Tasks.Datumo.Pack.Diff do
  @shortdoc "What a newer model version of a pack changes in the app"
  @moduledoc """
  Before raising a pack's `version:`, what the new model version changes
  (`Datumo.Gen.PackOps.diff/3`): slices added (`+`), removed (`-`) or
  changed (`~`, with what), hooks to write, and the slices the app took
  over (`except:`) that it must port by hand.

      mix datumo.pack.diff Datumo.Erasure          # to its latest version
      mix datumo.pack.diff Datumo.Erasure --to 2
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, argv} = OptionParser.parse!(args, strict: [to: :integer])

    pack =
      case argv do
        [name] -> Module.concat([name])
        _ -> Mix.raise("usage: mix datumo.pack.diff Pack.Module [--to N]")
      end

    Mix.Task.run("compile")
    model = Mix.DatumoGen.setup().model

    case Datumo.Gen.PackOps.diff(model, pack, opts[:to]) do
      {:ok, same, same, _} ->
        Mix.shell().info("#{inspect(pack)}: the app is on version #{same} already.")

      {:ok, from, to, []} ->
        Mix.shell().info(
          "#{inspect(pack)}: version #{from} → #{to} changes nothing in the model."
        )

      {:ok, from, to, lines} ->
        Mix.shell().info(
          "#{inspect(pack)}: version #{from} → #{to}\n" <>
            Enum.map_join(lines, "\n", &"  #{&1}") <>
            "\n\nThen set `version: #{to}` on its pack line, and `mix datumo.check`."
        )

      {:error, message} ->
        Mix.raise(message)
    end
  end
end
