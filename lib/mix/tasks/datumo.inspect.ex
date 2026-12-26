defmodule Mix.Tasks.Datumo.Inspect do
  @shortdoc "Prints the command and event modules the model derives from its lines"
  @moduledoc """
  Prints the modules the model derives from a slice's lines (since 0.7.95,
  `Datumo.Model.Derive`): its command and events, as the generators would
  write them. No file holds them; the line is the module.

      mix datumo.inspect "Open course"
      mix datumo.inspect                 # every slice's

  A line that names its module in full, or says `own(…)`, is the app's
  module: its file is the code.
  """
  use Mix.Task

  alias Datumo.Model
  alias Datumo.Model.{Derive, Element}

  @impl true
  def run(args) do
    {_opts, titles} = OptionParser.parse!(args, strict: [])
    config = Mix.Tasks.Datumo.Validate.config()
    model = Mix.Tasks.Datumo.Validate.code_model(config)

    slices =
      case titles do
        [] ->
          for {_, s} <- Model.slices(model), do: s

        titles ->
          for title <- titles do
            case Enum.find(Model.slices(model), fn {_, s} -> s.name == title end) do
              {_, s} -> s
              nil -> Mix.raise("no slice #{inspect(title)} in the model")
            end
          end
      end

    found =
      for s <- slices,
          {kind, %Element{origin: :derived} = e} <-
            [{:command, s.command} | Enum.map(List.wrap(s.produces), &{:event, &1})],
          do: {s, kind, e}

    if found == [] do
      Mix.shell().info("No module derived from these lines: their modules are the app's.")
    else
      for {s, kind, e} <- found do
        Mix.shell().info([
          :faint,
          "# #{s.name}: derived from its #{kind} line",
          :reset,
          "\n",
          Mix.DatumoGen.format("x.ex", Derive.element_source(s, e, kind))
        ])
      end
    end
  end
end
