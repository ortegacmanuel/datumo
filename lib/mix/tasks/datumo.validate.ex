defmodule Mix.Tasks.Datumo.Validate do
  @shortdoc "Compares the app's event model with the reference model"
  @moduledoc """
  Compiles the app (which checks the model itself: `Datumo.Model`) and
  compares it with the reference model, slice by slice
  (`Datumo.Model.diff/2`).

      mix datumo.validate
      mix datumo.validate --reference path/to/model.json

  The reference is `Datumo.Model` JSON: `reference:` in
  `config :my_app, Datumo.Rules`, or `--reference`. Prints every difference.
  Those whose slice is pending for `:reference_model` are marked and don't
  fail; any other fails the task. The model module is `model:` in the same
  config.

  Since 0.7.99 it compares each view step's reads where the reference says
  them, and prints the reference's reads that point forward (`the
  reference: …`, a step reading an event a later step produces), which the
  model can't say: tell them with a repeat of the view after it.

  Since 0.7.103 it prints `order: …` for each chapter whose steps the
  reference has in another order (`Datumo.Model.order_diff/2`). Those don't
  fail the task: `mix datumo.reorder` puts the model in the reference's
  order.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [reference: :string])
    config = config()
    config = if opts[:reference], do: %{config | reference: opts[:reference]}, else: config
    model = code_model(config)

    reference =
      Datumo.Rules.reference(config) ||
        Mix.raise(
          "no reference model (`reference:` in the config, or --reference): nothing to compare with"
        )

    pending = Keyword.get(config.pending, :reference_model, [])

    {waiting, failing} =
      model
      |> Datumo.Model.diff(reference)
      |> Enum.split_with(fn {slice, _} -> slice in pending end)

    # The reference's own reads that point forward (a board arrow from an
    # event to a view step left of it): the model can't say them.
    for {_, message} <- Datumo.Rules.LeftOnly.problems(reference),
        do: Mix.shell().info("the reference: " <> message)

    # Since 0.7.103: steps in another order than the reference's, inside a
    # chapter. A warning: `mix datumo.reorder` fixes it.
    for {_, message} <- Datumo.Model.order_diff(model, reference),
        do: Mix.shell().info("order: " <> message)

    for {_, message} <- failing, do: Mix.shell().error(message)
    for {_, message} <- waiting, do: Mix.shell().info("pending: " <> message)

    count = fn m -> m |> Datumo.Model.slices() |> length() end

    if failing == [] do
      Mix.shell().info(
        "model: #{count.(model)} slice(s); reference: #{count.(reference)}; " <>
          "#{length(waiting)} pending difference(s)"
      )
    else
      Mix.raise("the model and the reference differ in #{length(failing)} place(s)")
    end
  end

  @doc false
  def config do
    Mix.Task.run("compile")
    Datumo.Rules.config(app: Mix.Project.config()[:app])
  end

  @doc false
  def code_model(%Datumo.Rules{model: nil, app: :datumo}) do
    Mix.raise(
      "this is Datumo itself, which has no model: run the task in an app that uses Datumo"
    )
  end

  def code_model(%Datumo.Rules{model: nil, app: app}) do
    Mix.raise(
      "no model: set `model:` in `config #{inspect(app)}, Datumo.Rules` " <>
        "(config :#{app}, Datumo.Rules, model: #{Macro.camelize(to_string(app))}.Model)"
    )
  end

  def code_model(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)
    module.__datumo_model__()
  end
end
