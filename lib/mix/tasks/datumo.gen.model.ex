defmodule Mix.Tasks.Datumo.Gen.Model do
  @shortdoc "Generates the app's event model from the board"
  @moduledoc """
  Writes the app's `Datumo.Model` module from the board's `slice.json` files
  (`Datumo.Model.Generate`): every slice the board has as built whose code is
  found by the kit's conventions and passes the model's checks.

      mix datumo.gen.model
      mix datumo.gen.model --name "Lending library"
      mix datumo.gen.model --dry-run      # print it instead of writing it

  The module is `model:` in `config :my_app, Datumo.Rules` (default
  `MyApp.Model`), written to its path under `lib/`; the board is `board:` there.
  `--name` defaults to the current model's name, or the namespace.

  It prints the slices it skipped, each with why: what to put in the
  `:board_model` rule's `pending` list, or to fix (a renamed slice, a module
  that doesn't follow the conventions).
  """
  use Mix.Task

  alias Datumo.Model.{Board, Generate}

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [name: :string, dry_run: :boolean])
    Mix.Task.run("compile")

    config = Datumo.Rules.config(app: Mix.Project.config()[:app])
    module = config.model || Module.concat(config.namespace, "Model")
    board = Board.read(Datumo.Rules.board(config))

    if board.chapters == [] do
      Mix.raise("no board at #{Datumo.Rules.board(config)}")
    end

    name = opts[:name] || current_name(module) || config.namespace
    generated = Generate.run(board, namespace: config.namespace, name: name)
    source = Generate.source(generated, module, config.namespace)

    if opts[:dry_run] do
      Mix.shell().info(source)
    else
      path = Path.join(["lib", Macro.underscore(module) <> ".ex"])
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, source)
      Mix.shell().info("wrote #{path}")
    end

    modelled = generated.chapters |> Enum.map(&length(elem(&1, 1))) |> Enum.sum()

    for {slice, reason} <- generated.skipped, do: Mix.shell().info("skipped #{slice}: #{reason}")

    Mix.shell().info(
      "#{modelled} slice(s) modelled, #{length(generated.skipped)} skipped, " <>
        "#{length(generated.produced_elsewhere)} event(s) produced elsewhere"
    )

    if generated.skipped != [] do
      Mix.shell().info("""

      Until they're fixed, the skipped slices go in config:

        pending: [board_model: #{inspect(Enum.map(generated.skipped, &elem(&1, 0)), limit: :infinity)}]
      """)
    end

    if config.model == nil do
      Mix.shell().info(
        "and point the rules at it: `model: #{inspect(module)}` in config :#{config.app}, Datumo.Rules"
      )
    end
  end

  defp current_name(module) do
    if Code.ensure_loaded?(module) and function_exported?(module, :__datumo_model__, 0),
      do: module.__datumo_model__().name
  end
end
