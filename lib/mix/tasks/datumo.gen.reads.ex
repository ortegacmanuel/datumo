defmodule Mix.Tasks.Datumo.Gen.Reads do
  @shortdoc "Adds an event a state view reads"
  @moduledoc """
  Adds an event to what a state view reads: in the model, and an
  `apply_event/2` clause for it in the read model that raises
  `Datumo.NotWritten`, a new leaf.

      mix datumo.gen.reads "Loans" LoanRefused

  `--split` (since 0.7.95) splits a view's `reads` written all on its
  owning step (the form of before 0.7.94) along its steps: each event goes
  to the view's first step, owning or repeat, that has its producer above
  it (`Datumo.Rules.LeftOnly`). An event produced only after the view's
  last step stays and is listed: the view needs a repeat after it
  (`mix datumo.gen.repeat`).

      mix datumo.gen.reads --split "Seats to fill"
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, argv} = OptionParser.parse!(args, strict: [split: :boolean])
    if opts[:split], do: split(argv), else: add(argv)
  end

  defp split([title]) do
    ctx = Mix.DatumoGen.setup()

    plan =
      case Datumo.Gen.Change.reads_plan(ctx, title) do
        {:ok, plan} ->
          plan

        {:error, problems} ->
          Mix.raise("nothing changed:\n" <> Enum.map_join(problems, "\n", &"  * #{&1}"))
      end

    pending =
      if plan.pending == [],
        do: "",
        else:
          "\nStill on the owning step, produced after the view's last step: " <>
            Enum.join(plan.pending, ", ") <>
            ". Add a repeat of #{inspect(title)} after each producer."

    Mix.DatumoGen.apply_change(
      Datumo.Gen.Change.split_reads(ctx, title),
      "#{title}'s reads are split along its steps.#{pending}"
    )
  end

  defp split(_argv), do: Mix.raise(~s|mix datumo.gen.reads --split "Seats to fill"|)

  defp add(argv) do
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
