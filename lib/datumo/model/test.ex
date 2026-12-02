defmodule Datumo.Model.Test do
  @moduledoc """
  The model's scenarios as tests: one `describe` per slice that has
  scenarios, one test per scenario.

      defmodule Library.ModelTest do
        use Datumo.Model.Test, model: Library.Model
      end

  Each scenario runs through `Datumo.Scenario`: the `given` is the store, the
  slice's decider (or read model) reads it with its production queries, and
  the result must match `expect`. When it doesn't, the failure says which
  `given` events the slice never read.

  Options: `async:` (default `true`).
  """

  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      use ExUnit.Case, async: Keyword.get(opts, :async, true)

      for {_chapter, slice} <-
            Datumo.Model.slices(Keyword.fetch!(opts, :model).__datumo_model__()),
          slice.scenarios_module != nil do
        describe slice.name do
          for scenario <- slice.scenarios do
            @datumo_scenario {slice, scenario.name}
            test scenario.name do
              {slice, name} = @datumo_scenario
              Datumo.Model.Test.run(slice, name)
            end
          end
        end
      end
    end
  end

  @doc "Runs one scenario of a slice; raises `ExUnit.AssertionError` when it fails."
  def run(%Datumo.Model.Slice{} = slice, name) do
    scenario = slice.scenarios_module.__datumo_scenario__(name)
    given = Datumo.Scenario.given(scenario.given)

    run =
      case scenario.action do
        :decide -> Datumo.Scenario.decide(given, slice.decider, scenario.input)
        :read -> Datumo.Scenario.read(given, slice.read_model.module, scenario.input)
      end

    unless scenario.matches?.(run.value) do
      raise ExUnit.AssertionError,
        message:
          "the result doesn't match `expect`\n" <>
            "expect: #{scenario.expect}\n" <>
            "result: #{inspect(run.value, pretty: true)}" <> Datumo.Scenario.unread(run)
    end

    run.value
  end
end
