defmodule Datumo.Rules.ExampleTypes do
  @moduledoc """
  A scenario's example values are what the store and the screens would hold
  (since 0.7.91). Every value a scenario writes in a command or an event (its
  `given` events, the command it `decide`s, the events it `expect`s when
  `expect` is a value, not a pattern with variables) must:

    * **cast exactly** to the field's declared type: `Ecto.Type.cast/2` gives
      the same value back. `"2"` for an `:integer` casts, to `2`, so it breaks
      the rule: write `2`. An integer for a `:decimal` or `:float` is fine;
    * **come back from JSON** as itself: encoded and decoded, as the store and
      a web request carry it, it casts to the same value again. A map with
      atom keys comes back with string keys; a `DateTime` with microseconds in
      a `:utc_datetime` field loses them. An event's fields, and a command's
      that a person sends; not those the server fills (`generated`), which
      never travel as JSON.

  `nil` is any type's. The declared type is the model's: the element's
  `fields:` (`command OpenCourse, fields: [capacity: :integer]`), or for a
  command without them, its Ecto schema. A field without a declared type, a
  struct the model doesn't know and an event written as a FACT map aren't
  checked, nor a pack's slices: their scenarios are the pack's, checked where
  it's built.

  A **warning** for now (`severity/0`); an app makes it an error with
  `strict: [:example_types]` (`Datumo.Rules`). Pending entries: slice
  titles. Without `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model
  alias Datumo.Model.Slice

  @impl true
  def name, do: :example_types

  @impl true
  def description, do: "a scenario's example values cast exactly to their declared types"

  @impl true
  def severity, do: :warning

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)
    model = module.__datumo_model__()
    types = declared_types(model)

    line_offences(model, types) ++
      for {_, %Slice{scenarios_module: scenarios, pack: nil} = slice} <- Model.slices(model),
          scenarios != nil,
          Code.ensure_loaded?(scenarios),
          function_exported?(scenarios, :__datumo_scenarios__, 0),
          %{name: name} <- scenarios.__datumo_scenarios__().scenarios,
          value <- values(scenarios.__datumo_scenario__(name)),
          message <- problems(value, types),
          do: {slice.name, "#{slice.name}: scenario #{inspect(name)}: #{message}"}
  end

  # The story's lines (since 0.7.92): their types are their values', so
  # what's left is JSON, and a string that looks like a date (not on a
  # repeat's line: its types are the original's, since 0.7.111).
  defp line_offences(model, types) do
    for step <- Datumo.Model.Story.steps(model),
        %Datumo.Model.Element{story: %{values: values} = story} = element <-
          [step.command | step.events],
        value = struct!(element.module, values),
        message <-
          problems(value, types) ++
            for(
              {field, text} <- values,
              # A repeat's line can't say `typed`: its types are the
              # original's (except the outcome it tells, since 0.7.111).
              not step.repeat or Map.get(element, :outcome_of) == step.title,
              is_binary(text),
              field not in story.typed,
              Regex.match?(~r/^\d{4}-\d{2}-\d{2}([T ]\d{2}:\d{2})?/, text),
              do:
                "#{short(element.module)}.#{field} is #{inspect(text)}, a string that looks " <>
                  "like a date: write ~D[…] / ~U[…], or `typed(#{inspect(text)}, :string)`"
            ),
        do: {step.title, "#{step.title}: line: #{message}"}
  end

  # The structs a scenario writes: its given, its command, its expected
  # events when `expect` is a value.
  defp values(scenario) do
    expected =
      case scenario do
        %{action: :decide, expected: {:ok, events}} when is_list(events) -> events
        _ -> []
      end

    input = if scenario.action == :decide, do: [scenario.input], else: []

    for %{__struct__: _} = value <- List.wrap(scenario.given) ++ input ++ expected, do: value
  end

  # `%{module => [{field, type, json?}]}`: the model's `fields:`, or a
  # command's Ecto schema; `json?` false for what the server fills.
  defp declared_types(model) do
    for {_, %Slice{} = slice} <- Model.all_slices(model),
        element <- [slice.command | slice.produces || []],
        match?(%{module: m} when is_atom(m) and m != nil, element),
        fields = fields(element),
        fields != [],
        generated = generated(element),
        into: %{},
        do: {element.module, for({f, t} <- fields, do: {f, t, f not in generated})}
  end

  defp generated(%{generated: [_ | _] = generated}), do: generated

  defp generated(%{module: module}) do
    if function_exported?(module, :__datumo_generated__, 0),
      do: module.__datumo_generated__(),
      else: []
  end

  defp fields(%{fields: [_ | _] = fields}), do: fields

  defp fields(%{module: module}) do
    if Code.ensure_loaded?(module) and function_exported?(module, :__schema__, 1),
      do: for(f <- module.__schema__(:fields), do: {f, module.__schema__(:type, f)}),
      else: []
  end

  defp problems(%{__struct__: module} = value, types) do
    for {field, type, json?} <- Map.get(types, module, []),
        Map.has_key?(value, field),
        message = problem(type, Map.fetch!(value, field), json?),
        message != nil,
        do: "#{short(module)}.#{field} (#{Model.field_type_name(type)}) #{message}"
  end

  @doc false
  # `nil` when `value` is `type`'s, exactly and after JSON; what's wrong otherwise.
  def problem(type, value, json? \\ true)
  def problem(_type, nil, _json?), do: nil

  def problem(type, value, json?) do
    case cast(type, value) do
      {:ok, cast} ->
        cond do
          not same?(cast, value) ->
            "is #{inspect(value)}, which casts to #{inspect(cast)}: write that"

          json? and not json_same?(type, value) ->
            "is #{inspect(value)}, which doesn't come back from JSON as itself" <>
              json_hint(value)

          true ->
            nil
        end

      :error ->
        "is #{inspect(value)}, which isn't one"
    end
  end

  defp cast(type, value) do
    case Ecto.Type.cast(type, value) do
      {:ok, cast} -> {:ok, cast}
      _ -> :error
    end
  rescue
    _ -> :error
  end

  # An integer is a decimal's or a float's.
  defp same?(%Decimal{} = cast, value) when is_integer(value), do: Decimal.equal?(cast, value)
  defp same?(cast, value) when is_float(cast) and is_integer(value), do: cast == value
  defp same?(%Decimal{} = cast, %Decimal{} = value), do: Decimal.equal?(cast, value)
  defp same?(cast, value), do: cast === value

  defp json_same?(type, value) do
    with {:ok, json} <- Jason.encode(value),
         {:ok, decoded} <- Jason.decode(json),
         {:ok, cast} <- cast(type, decoded) do
      same?(cast, value)
    else
      _ -> false
    end
  end

  defp json_hint(value) when is_map(value) and not is_struct(value),
    do: " (its keys come back as strings: write them as strings)"

  defp json_hint(%DateTime{microsecond: {us, _}}) when us != 0,
    do: " (its microseconds are dropped: write the time without them)"

  defp json_hint(_value), do: ""

  defp short(module), do: module |> Module.split() |> List.last()
end
