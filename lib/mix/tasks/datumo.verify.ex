defmodule Mix.Tasks.Datumo.Verify do
  @shortdoc "Checks the code against the app's event model"
  @moduledoc """
  Checks the code against the model, the source of truth
  (`Datumo.Verify`): runs every slice's scenarios, lists the slices without
  scenarios, and runs the architecture rules the app holds
  (`config :my_app, Datumo.Rules`).

      mix datumo.verify
      mix datumo.verify --json     # the whole report, for CI and agents

  The `:reference_model` rule, one of them, compares the model with a
  reference only when the app configures one (`mix datumo.validate` does
  only that comparison).

  Fails (exit status 1) when a scenario fails or a rule is broken. Slices
  without scenarios are listed but don't fail it, and neither does the
  lifecycle part: deprecated slices (a warning once their `sunset` has
  passed), retired ones, the live views that still read each retired event,
  and the views that read only retired events.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [json: :boolean])
    config = Mix.Tasks.Datumo.Validate.config()
    model = Mix.Tasks.Datumo.Validate.code_model(config)
    report = Datumo.Verify.run(model, rules: config)

    if opts[:json] do
      IO.puts(report |> Datumo.Verify.to_map() |> Jason.encode!(pretty: true))
    else
      print(report)
    end

    unless Datumo.Verify.ok?(report), do: exit({:shutdown, 1})
  end

  defp print(report) do
    for {slice, outcomes} <- Datumo.Verify.in_order(report, report.scenarios),
        {_name, {:fail, message}} <- outcomes do
      Mix.shell().error("✗ #{slice}\n" <> indent(message))
    end

    for {_title, {:fail, message, _}} <- Datumo.Verify.in_order(report, report.stories) do
      Mix.shell().error("✗ " <> indent(message))
    end

    for {name, _description, messages} <- report.rules || [], message <- messages do
      Mix.shell().error("✗ rule #{inspect(name)}: #{message}")
    end

    for {name, _description, messages} <- report.warnings || [], message <- messages do
      Mix.shell().info([:yellow, "! rule #{inspect(name)} (warning): ", :reset, message])
    end

    print_lifecycle(Datumo.Verify.lifecycle(report))

    s = Datumo.Verify.summary(report)

    Mix.shell().info(
      "#{s.slices} slice(s): #{s.steps_passed} story step(s) pass, #{s.steps_failed} fail; " <>
        "#{s.passed} scenario(s) pass, #{s.failed} fail; " <>
        "#{s.without_scenarios} slice(s) without story or scenarios; #{s.breaches} rule breach(es); " <>
        "#{s.warnings} warning(s)"
    )
  end

  defp print_lifecycle(l) do
    for d <- l.deprecated do
      dates = Datumo.Model.Lifecycle.dates(%Datumo.Model.Slice{since: d.since, sunset: d.sunset})

      if d.past_sunset,
        do: Mix.shell().error("! #{d.slice} is deprecated and past its sunset#{dates}"),
        else: Mix.shell().info("· #{d.slice} is deprecated#{dates}")
    end

    if l.retired != [], do: Mix.shell().info("· #{length(l.retired)} retired slice(s)")

    for {type, readers} <- Enum.sort(l.readers_of_retired) do
      read_by = if readers == [], do: "no live view", else: Enum.join(readers, ", ")
      Mix.shell().info("· retired #{type}: read by #{read_by}")
    end

    for view <- l.past_only_views do
      Mix.shell().info("· #{view} reads only retired events")
    end

    if l.contract != [] do
      Mix.shell().info(
        "· #{length(l.contract)} event(s) of the contract no slice produces yet: " <>
          Enum.map_join(l.contract, ", ", & &1.event)
      )
    end
  end

  defp indent(text), do: text |> String.split("\n") |> Enum.map_join("\n", &("    " <> &1))
end
