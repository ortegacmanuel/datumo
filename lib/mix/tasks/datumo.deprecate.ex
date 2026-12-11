defmodule Mix.Tasks.Datumo.Deprecate do
  @shortdoc "Marks a slice deprecated in the model"
  @moduledoc """
  Writes `status :deprecated` on a slice (see `Datumo.Model.status/2`): it
  runs as before, and is marked wherever it's seen.

      mix datumo.deprecate "Lend book" --since 2026-12-11 --sunset 2027-03-01

  `--since` defaults to today; `--sunset` is optional.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, argv} = OptionParser.parse!(args, strict: [since: :string, sunset: :string])
    title = Mix.DatumoGen.title!(argv)
    since = Mix.DatumoGen.date!(opts[:since], "since") || Date.utc_today()
    sunset = Mix.DatumoGen.date!(opts[:sunset], "sunset")
    ctx = Mix.DatumoGen.setup()

    Mix.DatumoGen.apply_change(
      Datumo.Gen.Change.deprecate(ctx, title, since, sunset),
      "#{title}: deprecated."
    )
  end
end
