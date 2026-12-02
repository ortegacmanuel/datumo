defmodule Mix.Tasks.Datumo.Model do
  @shortdoc "Prints the app's event model as JSON"
  @moduledoc """
  Prints the app's `Datumo.Model` as JSON (`Datumo.Model.to_map/1`).

      mix datumo.model                     # to stdout
      mix datumo.model --output model.json
      mix datumo.model --board             # the board's model instead

  The model module is `model:` in `config :my_app, Datumo.Rules`; the board is
  `board:` there (default `.build-kit/.slices`).
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [output: :string, board: :boolean])
    config = Mix.Tasks.Datumo.Validate.config()

    model =
      if opts[:board] do
        Datumo.Model.Board.read(Datumo.Rules.board(config))
      else
        Mix.Tasks.Datumo.Validate.code_model(config)
      end

    json = model |> Datumo.Model.to_map() |> Jason.encode!(pretty: true)

    case opts[:output] do
      nil -> Mix.shell().info(json)
      path -> File.write!(path, json <> "\n")
    end
  end
end
