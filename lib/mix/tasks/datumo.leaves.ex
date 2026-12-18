defmodule Mix.Tasks.Datumo.Leaves do
  @shortdoc "Lists what's left to write in a slice: its leaves and its scenarios"
  @moduledoc """
  What's left to write: the leaves that still raise `Datumo.NotWritten`, and
  the slice's scenarios, each run (drafts marked).

      mix datumo.leaves "Lend book"
      mix datumo.leaves                 # every slice with something left
      mix datumo.leaves "Lend book" --json

  The leaves are the only code written by hand (or by an agent) in a
  generated slice: the decider's, the read model's or the processor's
  functions, and helper modules in the slice's folder. Everything else comes
  from the generators. `mix datumo.done` says when the slice is done.
  """
  use Mix.Task

  alias Datumo.Gen.Status

  @impl true
  def run(args) do
    {opts, names} = OptionParser.parse!(args, strict: [json: :boolean])
    config = Mix.Tasks.Datumo.Validate.config()
    model = Mix.Tasks.Datumo.Validate.code_model(config)

    slices =
      case names do
        [] ->
          for {_, s} <- Datumo.Model.slices(model),
              leaves = Status.leaves(s, model),
              leaves.unwritten != [] or Enum.any?(leaves.scenarios, &(&1.draft or not &1.passes)),
              do: leaves

        names ->
          for name <- names do
            case Status.slice(model, name) do
              {:ok, s} -> Status.leaves(s, model)
              {:error, message} -> Mix.raise(message)
            end
          end
      end

    if opts[:json],
      do: IO.puts(Jason.encode!(%{slices: Enum.map(slices, &to_map/1)}, pretty: true)),
      else: Enum.each(slices, &print/1)

    if slices == [] and !opts[:json], do: Mix.shell().info("Nothing left to write.")
  end

  defp to_map(leaves) do
    %{
      name: leaves.name,
      kind: leaves.kind,
      folder: leaves.folder,
      unwritten:
        for l <- leaves.unwritten do
          %{
            module: inspect(l.module),
            function: "#{l.function}/#{l.arity}",
            file: l.file,
            line: l.line
          }
        end,
      scenarios: leaves.scenarios
    }
  end

  defp print(leaves) do
    Mix.shell().info([:bright, leaves.name, :reset, " (#{leaves.kind}) #{leaves.folder}"])

    for l <- leaves.unwritten do
      Mix.shell().info(
        "  to write: #{inspect(l.module)}.#{l.function}/#{l.arity}  #{l.file}:#{l.line}"
      )
    end

    if leaves.scenarios == [], do: Mix.shell().info("  no scenarios")

    for s <- leaves.scenarios do
      status = if s.passes, do: "passes", else: "fails"
      draft = if s.draft, do: " (draft)", else: ""
      Mix.shell().info("  scenario #{inspect(s.name)}#{draft}: #{status}")
    end
  end
end
