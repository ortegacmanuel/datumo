defmodule Datumo.Rules.Carry do
  @moduledoc """
  A step's story holds together (since 0.7.92): a field an event line shares
  with the command line, by name, has the command's value, unless the event
  line says the decider computes it (`derived(v)`). `student_id: "ana"` on
  the command is `student_id: "ana"` on the event.

  A view's rows (since 0.7.94) hold together with the events above them: a
  row field without a marker has the value of the same field of an event
  line above the step, of a type the view reads; `from(v, "Event.field")`
  says the event's field when its name differs; `derived(v)` (with
  `from: ["Event.field", …]` when it says what it's computed from) and
  `step("…")` are the view's own. The markers are the view's first line
  that shows a row.

  It checks the story itself, before any code runs: a value copied wrong
  from the board shows here, not as a failing story test later.

  A **warning** for now (`severity/0`); an app makes it an error with
  `strict: [:carry]` (`Datumo.Rules`). Pending entries: step titles.
  Without `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model.{Element, Story}

  @impl true
  def name, do: :carry

  @impl true
  def description,
    do: "event lines carry the command's values, view rows the events', unless derived"

  @impl true
  def severity, do: :warning

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)
    model = module.__datumo_model__()
    commands(model) ++ rows(model)
  end

  defp commands(model) do
    for step <- Story.steps(model),
        %Element{story: %{values: given}} <- [step.command],
        %Element{story: %{values: values} = story} = event <- step.events,
        {field, value} <- values,
        field not in story.derived,
        Keyword.has_key?(given, field),
        Keyword.fetch!(given, field) != value,
        do:
          {step.title,
           "#{step.title}: #{event.name}.#{field} is #{inspect(value)}, the command's " <>
             "#{inspect(Keyword.fetch!(given, field))}: carry the value, or mark it `derived(…)`"}
  end

  defp rows(model) do
    steps = Story.steps(model)
    marks = view_marks(steps)

    for {step, i} <- Enum.with_index(steps),
        step.slice.type == :state_view,
        Story.told?(step),
        rows = List.wrap(Story.shown(step)),
        rows != [],
        history = history(Enum.take(steps, i), step.slice.reads),
        row <- rows,
        {field, value} <- row,
        problem <- row_problem(field, value, Map.get(marks, step.slice.name, %{}), history),
        uniq: true,
        do: {step.title, "#{step.title}: #{step.slice.name}.#{field}: #{problem}"}
  end

  # The markers of each view: its first line that shows a row.
  defp view_marks(steps) do
    Enum.reduce(steps, %{}, fn
      %Story.Step{slice: %{type: :state_view, name: view}, read_model: %Element{story: story}},
      acc
      when is_map(story) and story.shows ->
        Map.put_new(acc, view, Map.new(story.marks))

      _, acc ->
        acc
    end)
  end

  # The event lines above, of the types the view reads: {type, data}.
  defp history(steps, reads) do
    for step <- steps,
        step.slice.type in [:state_change, :automation],
        %Element{story: %{values: values}, module: module} <- step.events,
        is_atom(module),
        type = Datumo.Event.to_event(struct!(module, values)).type,
        type in reads,
        do: {type, Map.new(values)}
  end

  defp row_problem(_field, nil, _marks, _history), do: []

  defp row_problem(field, value, marks, history) do
    case Map.get(marks, field) do
      :step ->
        []

      {:derived, from} ->
        for source <- from,
            {type, f} = split(source),
            not Enum.any?(history, fn {t, data} -> t == type and Map.has_key?(data, f) end),
            do: "derived from #{source}, which no event line above it has"

      {:from, source} ->
        {type, f} = split(source)

        if Enum.any?(history, fn {t, data} -> t == type and Map.get(data, f) == value end),
          do: [],
          else: [
            "is #{inspect(value)}, from(#{source}), and no #{type} line above it has that " <>
              "#{f}: carry the value, or mark it `derived(…)`"
          ]

      nil ->
        if Enum.any?(history, fn {_t, data} -> Map.get(data, field) == value end),
          do: [],
          else: [
            "is #{inspect(value)}, and no event line above it that the view reads has " <>
              "#{field}: #{inspect(value)}: carry the value, name it with `from(v, " <>
              "\"Event.field\")`, or mark it `derived(…)`"
          ]
    end
  end

  defp split(source) do
    case String.split(source, ".", parts: 2) do
      [type, field] -> {type, String.to_atom(field)}
      [type] -> {type, nil}
    end
  end
end
