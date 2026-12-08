defmodule Mix.Tasks.Datumo.Model do
  @shortdoc "Prints the app's event model as JSON, HTML or Mermaid"
  @moduledoc """
  Prints the app's `Datumo.Model`.

      mix datumo.model                                  # JSON to stdout
      mix datumo.model --output model.json
      mix datumo.model --format html --output model.html
      mix datumo.model --format mermaid --chapter 3

  Formats:

    * `json` (the default): `Datumo.Model.to_map/1`, the format a reference
      model is written in too;
    * `html`: a self-contained page with the model laid out as an event
      model, a page per chapter, and each slice's scenarios
      (`Datumo.Model.Diagram.html/2`);
    * `mermaid`: a `flowchart` (`Datumo.Model.Diagram.mermaid/2`).

  `--chapter` draws one chapter, by name or by position (from 1), for `html`
  and `mermaid`.

  The model module is `model:` in `config :my_app, Datumo.Rules`.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, _} =
      OptionParser.parse!(args, strict: [output: :string, format: :string, chapter: :string])

    config = Mix.Tasks.Datumo.Validate.config()
    model = Mix.Tasks.Datumo.Validate.code_model(config)
    chapter = chapter(opts[:chapter])

    text =
      case opts[:format] || "json" do
        "json" -> (model |> Datumo.Model.to_map() |> Jason.encode!(pretty: true)) <> "\n"
        "html" -> Datumo.Model.Diagram.html(model, chapter: chapter)
        "mermaid" -> Datumo.Model.Diagram.mermaid(model, chapter: chapter)
        other -> Mix.raise("unknown --format #{inspect(other)}: json, html or mermaid")
      end

    case opts[:output] do
      nil -> IO.write(text)
      path -> File.write!(path, text)
    end
  end

  defp chapter(nil), do: nil

  defp chapter(text) do
    case Integer.parse(text) do
      {n, ""} -> n
      _ -> text
    end
  end
end
