defmodule Mix.Tasks.Datumo.Pack.Eject do
  @shortdoc "Takes a pack slice over as the app's own"
  @moduledoc """
  Takes one slice of a pack over as the app's own
  (`Datumo.Gen.PackOps.eject/4`): its entry joins `model.ex` with its name
  kept, its leaf modules are copied into the app to change as it needs, and
  the `pack` line leaves it out (`except:`). Its events stay the pack's.

      mix datumo.pack.eject Datumo.Erasure "Request erasure"
      mix datumo.pack.eject Datumo.Erasure "Request erasure" --chapter "Datos personales" --into Library.Erasure

  Options:

    * `--chapter Name`: the app chapter it joins (default: the pack's chapter's name).
    * `--into Module`: the copied modules' prefix (default `<App>.<Pack>`).

  A newer model version of the pack no longer changes it: `mix
  datumo.pack.diff` names the changes to port by hand.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, argv} = OptionParser.parse!(args, strict: [chapter: :string, into: :string])

    {pack, name} =
      case argv do
        [pack, name] -> {Module.concat([pack]), name}
        _ -> Mix.raise(~s(usage: mix datumo.pack.eject Pack.Module "Slice name"))
      end

    Mix.Task.run("compile")
    ctx = Mix.DatumoGen.setup()

    {change, calls} =
      case Datumo.Gen.PackOps.eject(ctx, pack, name, opts) do
        {:ok, ops, calls} -> {{:ok, ops}, calls}
        error -> {error, []}
      end

    Mix.DatumoGen.apply_change(
      change,
      """

      #{inspect(name)} is the app's now. Left to do:
      #{if calls != [], do: "  * The copied code calls the pack (#{Enum.join(calls, ", ")}): keep the pack installed, or write those leaves in the app.\n", else: ""}  * `mix datumo.check`, then change what the app needs.
      """
    )
  end
end
