defmodule Mix.Tasks.Datumo.Check do
  @shortdoc "Checks every slice for drafts, unwritten leaves and the generators' shape"
  @moduledoc """
  For CI: no scenario is a draft, no leaf raises `Datumo.NotWritten`, and
  every slice whose data the model declares has the generators' shape apart
  from its leaves (`Datumo.Gen.Shape`).

      mix datumo.check

  Slices whose fields the model doesn't declare (written before the
  generators) are listed, not failed. Exit status 1 on any problem.
  """
  use Mix.Task

  @impl true
  def run(_args) do
    config = Mix.Tasks.Datumo.Validate.config()
    model = Mix.Tasks.Datumo.Validate.code_model(config)
    {problems, not_checked} = Datumo.Gen.Status.check(model)

    if not_checked != [] do
      Mix.shell().info(
        "#{length(not_checked)} slice(s) not checked for shape: the model doesn't declare their fields"
      )
    end

    if problems == [] do
      Mix.shell().info([:green, "Every slice checked is as the generators and the model say."])
    else
      Enum.each(problems, &Mix.shell().info("  * #{&1}"))
      exit({:shutdown, 1})
    end
  end
end
