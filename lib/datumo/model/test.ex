defmodule Datumo.Model.Test do
  @moduledoc """
  The model's scenarios as tests: one `describe` per slice that has
  scenarios, one test per scenario.

      defmodule Library.ModelTest do
        use Datumo.Model.Test, model: Library.Model
      end

  The story comes first (`Datumo.Model.Story`, since 0.7.92): one test per
  step written with its values.

  Each scenario runs through `Datumo.Scenario`: the `given` is the store, the
  slice's decider (or read model) reads it with its production queries, and
  the result must match `expect`. When it doesn't, the failure says which
  `given` events the slice never read.

  Options: `async:` (default `true`).
  """

  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      use ExUnit.Case, async: Keyword.get(opts, :async, true)

      @datumo_model_module Keyword.fetch!(opts, :model)

      @datumo_steps for {_, s} <- Datumo.Model.slices(@datumo_model_module.__datumo_model__()),
                        do: s.name

      setup_all do
        :ok = Datumo.Pack.register(@datumo_model_module)
        :ok = Datumo.Capability.register(@datumo_model_module)
      end

      # A scenarios module no slice takes (a title that changed, a typo in
      # `slice:`) would never run: it fails here instead.
      test "every scenarios module is a slice's" do
        assert Datumo.Model.Test.orphan_scenarios(@datumo_model_module) == []
      end

      # The story (since 0.7.92): each told step does what its lines say,
      # given the event lines above it (`Datumo.Model.Story`).
      describe "story" do
        for step <- Datumo.Model.Story.checked(Keyword.fetch!(opts, :model).__datumo_model__()) do
          @datumo_step step.title
          test Datumo.Model.Test.test_name("story", step.title) do
            case Datumo.Model.Story.check(@datumo_model_module, @datumo_step) do
              {:ok, _} -> :ok
              {:error, message} -> raise ExUnit.AssertionError, message: message
            end
          end
        end
      end

      for {_chapter, slice} <-
            Datumo.Model.slices(Keyword.fetch!(opts, :model).__datumo_model__()),
          slice.scenarios_module != nil do
        describe slice.name do
          for scenario <- slice.scenarios do
            @datumo_scenario {slice, scenario.name}
            test Datumo.Model.Test.test_name(slice.name, scenario.name) do
              {slice, name} = @datumo_scenario
              Datumo.Model.Test.run(@datumo_model_module, slice, name, steps: @datumo_steps)
            end
          end
        end
      end
    end
  end

  @doc """
  The scenarios modules under the model's `Slices` namespace, in its
  application, that no slice of the model takes, with the slice each says it's for: `[{module, slice_title}]`.
  Under 0.7.87 a slice finds its scenarios by its title, so a module whose
  name or `slice:` drifted from the title would otherwise never run.
  """
  def orphan_scenarios(model_module) do
    taken =
      for {_, slice} <- Datumo.Model.slices(model_module.__datumo_model__()),
          slice.scenarios_module != nil,
          into: MapSet.new(),
          do: slice.scenarios_module

    prefix = (model_module |> Module.split() |> Enum.drop(-1)) ++ ["Slices"]

    with app when app != nil <- Application.get_application(model_module),
         {:ok, modules} <- :application.get_key(app, :modules) do
      for module <- modules,
          Enum.take(Module.split(module), length(prefix)) == prefix,
          not MapSet.member?(taken, module),
          Code.ensure_loaded?(module),
          function_exported?(module, :__datumo_scenarios__, 0),
          do: {module, module.__datumo_scenarios__().slice}
    else
      _ -> []
    end
  end

  # ExUnit names a test `:"test <describe> <name>"`, and the compiler takes an
  # atom of 255 bytes at most (an accent is two). A longer one is cut, with a
  # hash of the whole title to keep it unique; the failure still prints the
  # full title.
  @atom_limit 255

  @doc false
  def test_name(describe, name) do
    room = @atom_limit - byte_size("test #{describe} ")

    if byte_size(name) <= room do
      name
    else
      hash = :crypto.hash(:sha256, name) |> Base.encode16(case: :lower) |> binary_part(0, 6)
      suffix = "… [#{hash}]"
      fit(String.graphemes(name), room - byte_size(suffix), "") <> suffix
    end
  end

  defp fit([g | rest], room, acc) when byte_size(acc) + byte_size(g) <= room,
    do: fit(rest, room, acc <> g)

  defp fit(_graphemes, _room, acc), do: acc

  # A next step that names no slice of the model (`steps:`, the titles).
  defp unknown_steps(_read_model, _value, nil), do: []

  defp unknown_steps(read_model, value, steps) do
    for step <- Datumo.Model.Shape.next_steps(read_model, value), step not in steps do
      "#{read_model.next_step} is #{inspect(step)}, which isn't a slice of the model"
    end
  end

  @doc "Runs one scenario of a slice; raises `ExUnit.AssertionError` when it fails."
  def run(model, %Datumo.Model.Slice{} = slice, name, opts \\ []) do
    case check(model, slice, name, opts) do
      {:ok, value} -> value
      {:error, message} -> raise ExUnit.AssertionError, message: message
    end
  end

  @doc """
  Runs one scenario of a slice: `{:ok, result}` when the result matches
  `expect`, `{:error, message}` when it doesn't (with the `given` events the
  slice never read) or when the slice raised.

  `model` is the model the slice is in (its module or `%Datumo.Model{}`):
  a value it declares `unique: true` (`personal:`) that another subject
  holds in the `given` refuses the decision, as the store would on append
  (`Datumo.Scenario.decide/4`). It's what a scenario of a slice means, so
  it's an argument, not an option to remember. `opts`: `steps:`, the
  model's slice titles, to check a view's next steps.
  """
  def check(model, %Datumo.Model.Slice{} = slice, name, opts \\ []) do
    scenario = slice.scenarios_module.__datumo_scenario__(name)
    given = Datumo.Scenario.given(scenario.given)
    personal = Datumo.Model.personal(model(model))

    run =
      case scenario.action do
        :decide ->
          Datumo.Scenario.decide(given, slice.decider, scenario.input, personal: personal)

        :read ->
          Datumo.Scenario.read(given, slice.read_model.module, scenario.input)
      end

    shape =
      if scenario.action == :read,
        do:
          Datumo.Model.Shape.problems(slice.read_model, run.value) ++
            unknown_steps(slice.read_model, run.value, opts[:steps]),
        else: []

    cond do
      not scenario.matches?.(run.value) ->
        {:error,
         "scenario: #{name}\n" <>
           "the result doesn't match `expect`\n" <>
           "expect: #{scenario.expect}\n" <>
           "result: #{inspect(run.value, pretty: true)}" <> Datumo.Scenario.unread(run)}

      shape != [] ->
        {:error,
         "scenario: #{name}\n" <>
           "the view doesn't fit the read model's shape in the model (`returns:`, `fields:`, `next_step:`):\n" <>
           Enum.map_join(shape, "\n", &("  * " <> &1))}

      true ->
        {:ok, run.value}
    end
  rescue
    error ->
      {:error,
       "scenario: #{name}\nthe slice raised:\n" <> Exception.format(:error, error, __STACKTRACE__)}
  end

  defp model(%Datumo.Model{} = model), do: model
  defp model(module) when is_atom(module), do: module.__datumo_model__()
end
