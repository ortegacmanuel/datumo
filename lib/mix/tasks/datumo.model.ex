defmodule Mix.Tasks.Datumo.Model do
  @shortdoc "Prints the app's event model as JSON"
  @moduledoc """
  Prints the app's `Datumo.Model` as JSON (`Datumo.Model.to_map/1`): the
  format a reference model is written in too.

      mix datumo.model                     # to stdout
      mix datumo.model --output model.json

  The model module is `model:` in `config :my_app, Datumo.Rules`.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [output: :string])
    config = Mix.Tasks.Datumo.Validate.config()
    model = Mix.Tasks.Datumo.Validate.code_model(config)
    json = model |> Datumo.Model.to_map() |> Jason.encode!(pretty: true)

    case opts[:output] do
      nil -> Mix.shell().info(json)
      path -> File.write!(path, json <> "\n")
    end
  end
end
