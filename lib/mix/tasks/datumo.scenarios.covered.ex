defmodule Mix.Tasks.Datumo.Scenarios.Covered do
  @shortdoc "Lists the scenarios the story already tells; --remove takes them out"
  @moduledoc """
  The scenarios that say what the story says already (since 0.7.95,
  `Datumo.Gen.Covered`): a slice's scenario with the same given, command
  (or args) and result as the slice's step on the timeline. `mix test`
  checks the story, so they check it twice.

      mix datumo.scenarios.covered            # lists them
      mix datumo.scenarios.covered --remove   # takes them out

  `--remove` deletes each from its `scenarios do … end` in the model or
  from the slice's `scenarios.ex`; a scenarios file left with none goes,
  with the model's `scenarios Module` line that names it. Failure cases and
  any scenario that differs stay. Keeping a covered one is allowed: don't
  pass `--remove`, or put it back.
  """
  use Mix.Task

  alias Datumo.Gen.{Covered, Edit, Shape}

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [remove: :boolean])
    ctx = Mix.DatumoGen.setup()
    found = Covered.find(ctx.model)

    if found == [] do
      Mix.shell().info("No scenario says only what the story says.")
    else
      for c <- found,
          do: Mix.shell().info("#{c.slice}: #{inspect(c.scenario)} (the story tells it)")

      if opts[:remove], do: remove(ctx, found)
    end
  end

  defp remove(ctx, found) do
    {inline, files} = Enum.split_with(found, & &1.inline?)

    model =
      Enum.reduce(Enum.group_by(inline, & &1.slice), File.read!(ctx.model_file), fn {title, cs},
                                                                                    source ->
        ok!(Edit.remove_scenarios(source, title, Enum.map(cs, & &1.scenario), ctx.lwp))
      end)

    {model, ops} =
      Enum.reduce(Enum.group_by(files, & &1.module), {model, []}, fn {module, cs}, {model, ops} ->
        {:ok, file} = Shape.source(module)
        file = Path.relative_to_cwd(file)
        names = Enum.map(cs, & &1.scenario)

        if length(module.__datumo_scenarios__().scenarios) == length(names) do
          title = hd(cs).slice
          {ok!(Edit.drop_scenarios_line(model, title, ctx.lwp)), ops ++ [{:delete, file}]}
        else
          source = ok!(Edit.remove_scenarios(File.read!(file), nil, names, ctx.lwp))
          {model, ops ++ [{:write, file, source}]}
        end
      end)

    Mix.DatumoGen.apply_change(
      {:ok, ops ++ [{:write, ctx.model_file, model}]},
      "#{length(found)} scenario(s) taken out: the story tells them."
    )
  end

  defp ok!({:ok, source}), do: source
  defp ok!({:error, message}), do: Mix.raise("nothing changed: " <> message)
end
