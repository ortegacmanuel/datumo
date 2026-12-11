defmodule Mix.Tasks.Datumo.Retire do
  @shortdoc "Retires a slice: a tombstone in the model, its files deleted"
  @moduledoc """
  Retires a slice (see `Datumo.Model.status/2`): its entry in the model
  becomes a tombstone (its name, kind and events, `status :retired`), and
  every file in its folder is deleted except its events' modules, which stay
  for the store's history.

      mix datumo.retire "Reserve book" --because dropped
      mix datumo.retire "Reserve book" --since 2026-12-11 --because fields

  An event no live slice will produce any more is declared `retired`, and
  `--because` says why: `fields`, `tags`, `meaning` or `dropped`. A view an
  automation works can't be retired before the automation.

  The slice's tests outside its folder, if any, aren't touched: remove them.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, argv} = OptionParser.parse!(args, strict: [since: :string, because: :string])
    title = Mix.DatumoGen.title!(argv)
    since = Mix.DatumoGen.date!(opts[:since], "since") || Date.utc_today()

    because =
      case opts[:because] do
        nil -> nil
        b when b in ~w(fields tags meaning dropped) -> String.to_atom(b)
        b -> Mix.raise("--because is fields, tags, meaning or dropped, not #{b}")
      end

    ctx = Mix.DatumoGen.setup()

    Mix.DatumoGen.apply_change(
      Datumo.Gen.Change.retire(ctx, title, since, because),
      "#{title}: retired. Its events stay; mix datumo.freeze --check still guards them."
    )
  end
end
