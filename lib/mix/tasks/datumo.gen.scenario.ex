defmodule Mix.Tasks.Datumo.Gen.Scenario do
  @shortdoc "Adds a draft scenario to a slice"
  @moduledoc """
  Adds a scenario to a slice's scenarios, as a draft: `given []`, the slice's
  command with example values (or `read nil` for a view), and an `expect` to
  write. A person writes it and takes `draft: true` out: the scenarios are the
  spec.

      mix datumo.gen.scenario "Lend book" "A lent book can't be lent again"
  """
  use Mix.Task

  @impl true
  def run(args) do
    {_opts, argv} = OptionParser.parse!(args, strict: [])

    {title, name} =
      case argv do
        [title, name] -> {title, name}
        _ -> Mix.raise(~s|mix datumo.gen.scenario "Lend book" "A lent book can't be lent again"|)
      end

    ctx = Mix.DatumoGen.setup()

    Mix.DatumoGen.apply_change(
      Datumo.Gen.Change.add_scenario(ctx, title, name),
      "#{inspect(name)}: a draft in #{title}'s scenarios, to write."
    )
  end
end
