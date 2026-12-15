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

      @datumo_personal Datumo.Model.personal(Keyword.fetch!(opts, :model).__datumo_model__())

      @datumo_model_module Keyword.fetch!(opts, :model)

      @datumo_steps for {_, s} <- Datumo.Model.slices(@datumo_model_module.__datumo_model__()),
                        do: s.name

      setup_all do
        :ok = Datumo.Pack.register(@datumo_model_module)
        :ok = Datumo.Capability.register(@datumo_model_module)
      end

      for {_chapter, slice} <-
            Datumo.Model.slices(Keyword.fetch!(opts, :model).__datumo_model__()),
          slice.scenarios_module != nil do
        describe slice.name do
          for scenario <- slice.scenarios do
            @datumo_scenario {slice, scenario.name}
            test Datumo.Model.Test.test_name(slice.name, scenario.name) do
              {slice, name} = @datumo_scenario
              Datumo.Model.Test.run(slice, name, personal: @datumo_personal, steps: @datumo_steps)
            end
          end
        end
      end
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
  def run(%Datumo.Model.Slice{} = slice, name, opts \\ []) do
    case check(slice, name, opts) do
      {:ok, value} -> value
      {:error, message} -> raise ExUnit.AssertionError, message: message
    end
  end

  @doc """
  Runs one scenario of a slice: `{:ok, result}` when the result matches
  `expect`, `{:error, message}` when it doesn't (with the `given` events the
  slice never read) or when the slice raised. `personal:` is the model's
  `Datumo.Model.personal/1`, for unique values (`Datumo.Scenario.decide/4`).
  """
  def check(%Datumo.Model.Slice{} = slice, name, opts \\ []) do
    scenario = slice.scenarios_module.__datumo_scenario__(name)
    given = Datumo.Scenario.given(scenario.given)

    run =
      case scenario.action do
        :decide -> Datumo.Scenario.decide(given, slice.decider, scenario.input, opts)
        :read -> Datumo.Scenario.read(given, slice.read_model.module, scenario.input)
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
end
