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

  defstruct model: nil, scenarios: %{}, stories: %{}, rules: nil, warnings: nil

  @type outcome :: :pass | {:fail, String.t()}

  @type t :: %__MODULE__{
          model: Model.t(),
          scenarios: %{String.t() => [{String.t(), outcome()}]},
          stories: %{String.t() => :pass | {:fail, String.t(), term()}},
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

    # Each told step of the story (since 0.7.96), by its title: what `mix
    # test` checks, with what it computed when it isn't its lines.
    stories =
      for step <- Datumo.Model.Story.checked(model), into: %{} do
        outcome =
          case Datumo.Model.Story.result(model, step.title) do
            {:ok, _} -> :pass
            {:error, message, computed} -> {:fail, message, computed}
          end

        {step.title, outcome}
      end

    %__MODULE__{
      model: model,
      scenarios: scenarios,
      stories: stories,
      rules: rules,
      warnings: warnings
    }
  end

  defp safely(fun) do
    fun.()
  rescue
    error -> ["the rule raised: " <> Exception.message(error)]
  end

  @doc """
  A slice's state: `:pass`, `:fail`, or `:none` when nothing checks it: no
  scenarios and (since 0.7.96) no story step.
  """
  def slice_status(%__MODULE__{scenarios: scenarios} = report, slice_name) do
    outcomes =
      Map.get(scenarios, slice_name, [])
      |> Enum.map(&elem(&1, 1))
      |> Kernel.++(story(report, slice_name))

    cond do
      outcomes == [] -> :none
      Enum.all?(outcomes, &(&1 == :pass)) -> :pass
      true -> :fail
    end
  end

  defp story(%__MODULE__{stories: stories}, slice_name) do
    case Map.get(stories, slice_name) do
      nil -> []
      outcome -> [outcome]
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
      steps_passed: report.stories |> Map.values() |> Enum.count(&(&1 == :pass)),
      steps_failed: report.stories |> Map.values() |> Enum.count(&(&1 != :pass)),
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

  @doc "The slices nothing checks (no scenarios, no story), as `{chapter, slice name}`."
  def without_scenarios(%__MODULE__{model: model} = report) do
    for {chapter, slice} <- Model.slices(model),
        slice_status(report, slice.name) == :none,
        do: {chapter, slice.name}
  end

  @doc "True when every scenario passes and no rule is broken."
  def ok?(%__MODULE__{} = report) do
    s = summary(report)
    s.failed == 0 and s.steps_failed == 0 and s.breaches == 0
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
      "stories" =>
        for {title, outcome} <- in_order(report, report.stories) do
          case outcome do
            :pass -> %{"step" => title, "status" => "pass"}
            {:fail, message, _} -> %{"step" => title, "status" => "fail", "message" => message}
          end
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

  @doc """
  The entries of `outcomes` (a map by slice or step name: `report.scenarios`,
  `report.stories`) in the model's order (since 0.7.103): chapters as
  declared, steps top to bottom; a name the model hasn't, last, by name.
  """
  def in_order(%__MODULE__{model: model}, outcomes) do
    rank =
      model
      |> Model.steps()
      |> Enum.with_index()
      |> Enum.reduce(%{}, fn {{_, s}, i}, acc -> Map.put_new(acc, s.name, i) end)

    Enum.sort_by(outcomes, fn {name, _} -> {Map.get(rank, name, :infinity), name} end)
  end
end
