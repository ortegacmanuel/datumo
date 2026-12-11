defmodule Mix.Tasks.Datumo.Gen.Reads do
  @shortdoc "Adds an event a state view reads"
  @moduledoc """
  Adds an event to what a state view reads: in the model, and an
  `apply_event/2` clause for it in the read model that raises
  `Datumo.NotWritten`, a new leaf.

      mix datumo.gen.reads "Loans" LoanRefused
  """
  use Mix.Task

  @impl true
  def run(args) do
    {_opts, argv} = OptionParser.parse!(args, strict: [])

    {title, type} =
      case argv do
        [title, type] -> {title, type}
        _ -> Mix.raise(~s|mix datumo.gen.reads "Loans" LoanRefused|)
      end

    ctx = Mix.DatumoGen.setup()

    Mix.DatumoGen.apply_change(
      Datumo.Gen.Change.add_read(ctx, title, type),
      "#{title} reads #{type}. Next: mix datumo.leaves #{inspect(title)}"
    )
  end
end
