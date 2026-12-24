defmodule Datumo.Verify do
  @moduledoc """
  Does the code do what the model says? The model is the source of truth;
  this checks the code against it:

    * **scenarios**: every slice's scenarios run, in memory, through the
      slice's production queries (`Datumo.Model.Test.check/4`): each passes
      or fails with why;
    * **slices without scenarios**: what the model says nothing checkable
      about yet;
    * **rules**: the architecture rules the app holds (`Datumo.Rules`), when
      given its configuration. The `:reference_model` rule is one of them: it
      compares the model with a reference only when the app configures one,
      so a modelling tool stays optional.

  A model that doesn't compile never gets here: the model checks itself when
  it compiles (`Datumo.Model`).

      Datumo.Verify.run(MyApp.Model.__datumo_model__(), rules: Datumo.Rules.config(app: :my_app))

  `mix datumo.verify` runs it and `mix datumo.ide` shows it.
  """

  alias Datumo.Model

  defstruct model: nil, scenarios: %{}, rules: nil, warnings: nil

  @type outcome :: :pass | {:fail, String.t()}

  @type t :: %__MODULE__{
          model: Model.t(),
          scenarios: %{String.t() => [{String.t(), outcome()}]},
          rules: nil | [{atom(), String.t(), [String.t()]}],
          warnings: nil | [{atom(), String.t(), [String.t()]}]
        }

  @doc """
  Verifies the model's code. `rules:` a `Datumo.Rules` configuration to run
  the architecture rules with (left out, they don't run). A warning rule's
  breaches go to `warnings`, apart from `rules`: they fail nothing.
  """
  def run(%Model{} = model, opts \\ []) do
    :ok = Datumo.Pack.register(model)

    scenarios =
      for {_chapter, slice} <- Model.slices(model),
          slice.scenarios_module != nil,
          into: %{} do
        outcomes =
          for scenario <- slice.scenarios || [] do
            outcome =
              case Datumo.Model.Test.check(model, slice, scenario.name) do
                {:ok, _} -> :pass
                {:error, message} -> {:fail, message}
              end

            {scenario.name, outcome}
          end

        {slice.name, outcomes}
      end

    {rules, warnings} =
      case Keyword.get(opts, :rules) do
        nil ->
          {nil, nil}

        config ->
          ran =
            for rule <- Datumo.Rules.enabled(config),
                do:
                  {Datumo.Rules.severity(rule, config),
                   {rule.name(), rule.description(),
                    safely(fn -> Datumo.Rules.run(rule, config) end)}}

          {for({:error, r} <- ran, do: r), for({:warning, r} <- ran, do: r)}
      end

    %__MODULE__{model: model, scenarios: scenarios, rules: rules, warnings: warnings}
  end

  defp safely(fun) do
    fun.()
  rescue
    error -> ["the rule raised: " <> Exception.message(error)]
  end

  @doc "A slice's state: `:pass`, `:fail`, or `:none` when it has no scenarios."
  def slice_status(%__MODULE__{scenarios: scenarios}, slice_name) do
    case Map.get(scenarios, slice_name, []) do
      [] -> :none
      outcomes -> if Enum.all?(outcomes, &(elem(&1, 1) == :pass)), do: :pass, else: :fail
    end
  end

  @doc "One scenario's outcome, `nil` when it didn't run."
  def outcome(%__MODULE__{scenarios: scenarios}, slice_name, scenario_name) do
    scenarios
    |> Map.get(slice_name, [])
    |> List.keyfind(scenario_name, 0)
    |> then(&(&1 && elem(&1, 1)))
  end

  @doc "Counts: scenarios passed and failed, slices without scenarios, rule breaches and warnings."
  def summary(%__MODULE__{} = report) do
    outcomes = report.scenarios |> Map.values() |> List.flatten()

    %{
      slices: length(Model.slices(report.model)),
      passed: Enum.count(outcomes, &(elem(&1, 1) == :pass)),
      failed: Enum.count(outcomes, &(elem(&1, 1) != :pass)),
      without_scenarios: length(without_scenarios(report)),
      breaches:
        if(report.rules,
          do: report.rules |> Enum.map(&length(elem(&1, 2))) |> Enum.sum(),
          else: 0
        ),
      warnings:
        if(report.warnings,
          do: report.warnings |> Enum.map(&length(elem(&1, 2))) |> Enum.sum(),
          else: 0
        )
    }
  end

  @doc "The slices with no scenarios, as `{chapter, slice name}`."
  def without_scenarios(%__MODULE__{model: model} = report) do
    for {chapter, slice} <- Model.slices(model),
        slice_status(report, slice.name) == :none,
        do: {chapter, slice.name}
  end

  @doc "True when every scenario passes and no rule is broken."
  def ok?(%__MODULE__{} = report) do
    s = summary(report)
    s.failed == 0 and s.breaches == 0
  end

  @doc """
  The slices' lifecycle, as information (none of it fails the report):
  deprecated slices with their dates and whether `sunset` has passed
  (`today`, default the UTC date), retired slices, the live views that read
  each retired event, the views that read only retired events, and the
  events of the contract no slice produces yet (`contract`, with their
  chapter). See `Datumo.Model.Lifecycle`.
  """
  def lifecycle(%__MODULE__{model: model}, today \\ Date.utc_today()) do
    alias Datumo.Model.Lifecycle

    %{
      deprecated:
        for {chapter, s} <- Lifecycle.deprecated(model) do
          %{
            chapter: chapter,
            slice: s.name,
            since: s.since,
            sunset: s.sunset,
            past_sunset: Lifecycle.past_sunset?(s, today)
          }
        end,
      retired:
        for({chapter, s} <- Model.tombstones(model), do: %{chapter: chapter, slice: s.name}),
      readers_of_retired: Lifecycle.readers_of_retired(model),
      past_only_views: Lifecycle.past_only_views(model),
      contract:
        for({chapter, e} <- Model.contract_events(model), do: %{chapter: chapter, event: e.name})
    }
  end

  @doc "The report as plain maps, for JSON."
  def to_map(%__MODULE__{} = report) do
    %{
      "model" => report.model.name,
      "ok" => ok?(report),
      "summary" => report |> summary() |> Map.new(fn {k, v} -> {to_string(k), v} end),
      "slices" =>
        for {chapter, slice} <- Model.slices(report.model) do
          %{
            "chapter" => chapter,
            "slice" => slice.name,
            "status" => to_string(slice_status(report, slice.name)),
            "scenarios" =>
              for {name, outcome} <- Map.get(report.scenarios, slice.name, []) do
                case outcome do
                  :pass -> %{"name" => name, "status" => "pass"}
                  {:fail, message} -> %{"name" => name, "status" => "fail", "message" => message}
                end
              end
          }
        end,
      "lifecycle" => report |> lifecycle() |> stringify(),
      "rules" =>
        report.rules &&
          for {name, description, messages} <- report.rules do
            %{"rule" => to_string(name), "description" => description, "breaches" => messages}
          end,
      "warnings" =>
        report.warnings &&
          for {name, description, messages} <- report.warnings do
            %{"rule" => to_string(name), "description" => description, "breaches" => messages}
          end
    }
  end

  defp stringify(%Date{} = date), do: Date.to_iso8601(date)

  defp stringify(map) when is_map(map),
    do: Map.new(map, fn {k, v} -> {to_string(k), stringify(v)} end)

  defp stringify(list) when is_list(list), do: Enum.map(list, &stringify/1)
  defp stringify(other), do: other
end
