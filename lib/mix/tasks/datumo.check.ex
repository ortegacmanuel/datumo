defmodule Mix.Tasks.Datumo.Check do
  @shortdoc "Checks every slice for drafts, unwritten leaves and the generators' shape"
  @moduledoc """
  For CI: no scenario is a draft, no leaf raises `Datumo.NotWritten`, and
  every slice whose data the model declares has the generators' shape apart
  from its leaves (`Datumo.Gen.Shape`); and the capabilities the app uses
  (`Datumo.Capability.problems/2`): each configured in this environment, none
  called from a decider or a view, the contracts packs require.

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
    problems = problems ++ capability_problems(config)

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

  defp capability_problems(%{model: module, app: app}) when is_atom(module) and module != nil do
    if Datumo.Exported.exported?(module, :__datumo_model__, 0),
      do: Datumo.Capability.problems(module, app),
      else: []
  end

  defp capability_problems(_config), do: []
end
