defmodule Mix.Tasks.Datumo.Gen.Repeat do
  @shortdoc "Adds a repeat: a step that shows an existing slice again"
  @moduledoc """
  Adds a repeat (`Datumo.Model.repeats/2`) to a chapter of the model: a step
  that shows an existing slice again, later in the story. No code: the
  slice's command or view, scenarios and access are the original's.

      mix datumo.gen.repeat "Lend a book" --as "Lend a book from an action" --chapter "16 · The focused action"
      mix datumo.gen.repeat "Loans" --as "Loans after the return" --chapter "3 · Returns" --before "Close the loan"
      mix datumo.gen.repeat "Enroll student" --as "Bo enrolls" --chapter "Enrollment" --by Bo

  Without `--before` or `--after` (since 0.7.97), it goes at the chapter's end.
  `--by` (repeatable, since 0.7.105) names the people at the step.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, argv} =
      OptionParser.parse!(args,
        strict: [as: :string, chapter: :string, before: :string, after: :string, by: :keep]
      )

    original = Mix.DatumoGen.title!(argv)

    for key <- [:as, :chapter],
        opts[key] == nil,
        do: Mix.raise(~s|mix datumo.gen.repeat "Original" --as "Step" --chapter "Chapter"|)

    ctx = Mix.DatumoGen.setup()

    Mix.DatumoGen.apply_change(
      Datumo.Gen.Change.add_repeat(
        ctx,
        original,
        opts[:as],
        Mix.DatumoGen.chapter!(ctx, opts[:chapter]),
        Mix.DatumoGen.placement(opts),
        Mix.DatumoGen.by!(opts)
      ),
      "#{opts[:as]}: repeats #{original}."
    )
  end
end
