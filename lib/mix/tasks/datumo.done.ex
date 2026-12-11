defmodule Mix.Tasks.Datumo.Done do
  @shortdoc "Says whether a slice is done, and why not"
  @moduledoc """
  A slice is done when:

    * it has scenarios, none a draft, and they all pass;
    * no leaf raises `Datumo.NotWritten`;
    * its code has the generators' shape, apart from its leaves (when the
      model declares its fields; see `Datumo.Gen.Shape`);
    * the architecture rules hold in its folder.

  With `--since REF` (the commit the slice was generated in), also: only
  files in the slice's folder changed, and neither the model nor the
  scenarios did. That is what keeps an agent to the leaves: the model and the
  spec are a person's.

      mix datumo.done "Lend book"
      mix datumo.done "Lend book" --since HEAD~1

  Exit status 1 when it isn't done, with every reason.
  """
  use Mix.Task

  alias Datumo.Gen.Status

  @impl true
  def run(args) do
    {opts, names} = OptionParser.parse!(args, strict: [since: :string])

    name =
      case names do
        [name] -> name
        _ -> Mix.raise(~s|give the slice's title: mix datumo.done "Lend book"|)
      end

    config = Mix.Tasks.Datumo.Validate.config()
    model = Mix.Tasks.Datumo.Validate.code_model(config)

    slice =
      case Status.slice(model, name) do
        {:ok, slice} -> slice
        {:error, message} -> Mix.raise(message)
      end

    {:ok, model_file} = Datumo.Gen.Shape.source(config.model)

    problems =
      Status.done(slice, model,
        rules: config,
        changed: opts[:since] && changed(opts[:since]),
        model_file: Path.relative_to_cwd(model_file)
      )

    if problems == [] do
      Mix.shell().info([:green, "#{name}: done."])
    else
      Mix.shell().error("#{name}: not done.")
      Enum.each(problems, &Mix.shell().info("  * #{&1}"))
      exit({:shutdown, 1})
    end
  end

  defp changed(ref) do
    diff = git(["diff", "--name-only", "--relative", ref])
    untracked = git(["ls-files", "--others", "--exclude-standard"])
    Enum.uniq(diff ++ untracked)
  end

  defp git(args) do
    case System.cmd("git", args, stderr_to_stdout: true) do
      {out, 0} -> String.split(out, "\n", trim: true)
      {out, _} -> Mix.raise("git #{Enum.join(args, " ")}: #{out}")
    end
  end
end
