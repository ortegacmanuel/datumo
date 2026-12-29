defmodule Datumo.Model.Story do
  @moduledoc """
  The model's story (since 0.7.92): the steps of the timeline written with
  their example values (`Datumo.Model.Line`), told in `model.ex` order.

  A step's **given** is its place: every event line above it, across
  chapters, as its values say it. Nobody writes it. Retired slices, a pack's
  slices (their story is the pack's), a chapter's contract events and steps
  without values add nothing.

  `mix test` (`Datumo.Model.Test`) **checks** each told step:

    * a **state change** (or a repeat of one): its decider reads the given
      with its production queries, decides the command line's values, and
      must produce exactly its event lines, in order. A value the server
      fills (`generated(v)`) is the line's, as if the server had filled it;
    * a **view** (or a repeat of one, since 0.7.94): its read model reads
      the given with its production queries, with the line's `args:`, and
      must show exactly the line's rows (`rows:`, in order) or record
      (`row:`);
    * an **automation** (since 0.7.94): its to-do view, read just before the
      step, shows the line's to-do row (`todo "View", row: […]`); the
      processor's `work/1` turns that row into the command line; the
      decider turns that into the event lines.

  What each view's code read while the story was told (`observed/1`) is
  checked against what its steps say they read (`Datumo.Rules.ViewReads`).
  """

  alias Datumo.Model
  alias Datumo.Model.{Element, Slice}

  defmodule Step do
    @moduledoc """
    One step of the story: its chapter, its title, the slice it is (a
    repeat's original), and its lines: the command and the events; a view's
    read model line and the events it says it reads (`reads`); an
    automation's to-do row.
    """
    defstruct [
      :chapter,
      :title,
      :slice,
      :command,
      :read_model,
      :todo_row,
      events: [],
      reads: [],
      repeat: false
    ]
  end

  @doc """
  The steps of the story, in order: the live slices of the app (not a
  pack's) and the repeats.
  """
  def steps(%Model{} = model) do
    originals = for {_, s} <- Model.all_slices(model), into: %{}, do: {s.name, s}

    for {chapter, step} <- Model.steps(model),
        slice = original(step, originals),
        slice != nil,
        slice.pack == nil,
        slice.status != :retired,
        not match?({:retired, _}, slice.status),
        do: %Step{
          chapter: chapter,
          title: step.name,
          slice: slice,
          command: step.command,
          events: step_events(step),
          read_model: if(slice.type == :state_view, do: step.read_model),
          reads: (step.story && step.story[:reads]) || [],
          todo_row: step.story && step.story[:todo_row],
          repeat: step.type == :repeat
        }
  end

  # The step's event lines: on the original, not the outcomes a repeat tells
  # (`Element.outcome_of`, since 0.7.111); they are the repeat's.
  defp step_events(%Slice{type: :repeat, produces: produces}), do: List.wrap(produces)

  defp step_events(%Slice{produces: produces}),
    do: Enum.reject(List.wrap(produces), &Map.get(&1, :outcome_of))

  defp original(%Slice{type: :repeat, repeats: title}, originals), do: Map.get(originals, title)
  defp original(%Slice{} = slice, _originals), do: slice

  @doc """
  Whether a step is written with its values: a state change's command line
  and every event line; a view's read model line with its rows; an
  automation's to-do row (unless it has no to-do view) and its lines.
  """
  def told?(%Step{slice: %Slice{type: :state_view}, read_model: read_model}),
    do: match?(%Element{story: %{}}, read_model)

  def told?(%Step{slice: %Slice{type: :automation, todo: todo}, todo_row: row} = step),
    do: (todo == :none or row != nil) and lines?(step)

  def told?(%Step{} = step), do: lines?(step)

  defp lines?(%Step{command: %Element{story: %{}}, events: [_ | _] = events}),
    do: Enum.all?(events, &match?(%Element{story: %{}}, &1))

  defp lines?(%Step{}), do: false

  @doc "The steps `mix test` checks: the told steps of state changes, views and automations."
  def checked(%Model{} = model), do: Enum.filter(steps(model), &told?/1)

  @doc "A step's given: the events of the told steps above it, as structs."
  def given(%Model{} = model, title) do
    model
    |> steps()
    |> Enum.take_while(&(&1.title != title))
    |> history()
  end

  defp history(steps) do
    Enum.flat_map(steps, fn step ->
      if step.slice.type in [:state_change, :automation] and lines?(step),
        do: events(step),
        else: []
    end)
  end

  @doc "A step's command, from its line's values."
  def command(%Step{command: %Element{module: module, story: %{values: values}}}),
    do: struct!(module, values)

  @doc "A step's events, from its lines' values."
  def events(%Step{events: events}),
    do:
      for(
        %Element{module: module, story: %{values: values}} <- events,
        is_atom(module),
        do: struct!(module, values)
      )

  @doc "A view step's rows (`rows:`) or record (`row:`), as the line says them."
  def shown(%Step{read_model: %Element{story: %{one: true, row: row}}}), do: row
  def shown(%Step{read_model: %Element{story: %{rows: rows}}}), do: rows

  @doc """
  Checks one step: `{:ok, value}` when it does what its lines say (the
  events decided, the rows shown); `{:error, message}` otherwise.
  """
  def check(model, title) do
    case result(model, title) do
      {:error, message, _computed} -> {:error, message}
      ok -> ok
    end
  end

  @doc """
  As `check/2`, with what the step computed when it isn't its lines
  (since 0.7.96, for the IDE to show it beside them): `{:ok, value}` or
  `{:error, message, computed}`, `computed` `nil` when nothing was.
  """
  def result(model, title) do
    model = model(model)

    case Enum.find(steps(model), &(&1.title == title)) do
      nil ->
        {:error, "no step #{inspect(title)} in the model's story", nil}

      step ->
        case run(model, step, given(model, title)) do
          {:error, message} -> {:error, message, nil}
          other -> other
        end
    end
  rescue
    error ->
      {:error,
       "story: #{title}\nthe slice raised:\n" <> Exception.format(:error, error, __STACKTRACE__),
       nil}
  end

  defp run(_model, %Step{slice: %Slice{type: :state_view}} = step, given) do
    %Element{module: module, story: story} = step.read_model
    expected = shown(step)
    run = Datumo.Scenario.read(Datumo.Scenario.given(given), module, story.args)

    if run.value == expected,
      do: {:ok, expected},
      else:
        {:error,
         header(step, given) <>
           "the view isn't the step's #{if story.one, do: "row", else: "rows"}\n" <>
           "expected: #{inspect(expected, pretty: true)}\n" <>
           "result: #{inspect(run.value, pretty: true)}" <> Datumo.Scenario.unread(run),
         run.value}
  end

  defp run(model, %Step{slice: %Slice{type: :automation} = slice} = step, given) do
    with :ok <- todo_shows(model, step, given),
         :ok <- worked(slice, step) do
      decided(model, step, given)
    end
  end

  defp run(model, step, given), do: decided(model, step, given)

  defp decided(model, step, given) do
    expected = events(step)

    run =
      Datumo.Scenario.decide(
        Datumo.Scenario.given(given),
        step.slice.decider,
        command(step),
        personal: Model.personal(model)
      )

    if run.value == {:ok, expected} do
      {:ok, expected}
    else
      {:error,
       header(step, given) <>
         "the decision isn't the step's event lines\n" <>
         "expected: #{inspect({:ok, expected}, pretty: true)}\n" <>
         "result: #{inspect(run.value, pretty: true)}" <> Datumo.Scenario.unread(run), run.value}
    end
  end

  # The to-do view, read just before the step, shows the row it works.
  defp todo_shows(_model, %Step{slice: %Slice{todo: :none}}, _given), do: :ok

  defp todo_shows(model, %Step{slice: slice, todo_row: row} = step, given) do
    case todo_view(model, slice) do
      nil ->
        {:error, header(step, given) <> "its to-do view #{inspect(slice.todo)} has no read model"}

      module ->
        run = Datumo.Scenario.read(Datumo.Scenario.given(given), module, todo_args(slice))

        if row in List.wrap(run.value),
          do: :ok,
          else:
            {:error,
             header(step, given) <>
               "its to-do view #{inspect(slice.todo)} doesn't show the row it works\n" <>
               "row: #{inspect(row, pretty: true)}\n" <>
               "the view: #{inspect(run.value, pretty: true)}" <> Datumo.Scenario.unread(run)}
    end
  end

  defp todo_view(model, %Slice{todo: name}) do
    Enum.find_value(Model.all_slices(model), fn
      {_, %Slice{type: :state_view, name: ^name, read_model: %Element{module: m}}} -> m
      _ -> nil
    end)
  end

  defp todo_args(%Slice{processor: %Element{module: processor}}) do
    Code.ensure_loaded(processor)
    if function_exported?(processor, :todo_args, 0), do: processor.todo_args(), else: nil
  end

  defp todo_args(_slice), do: nil

  # The processor turns the row into the command line. A processor with
  # `work/2` needs its pass's value, which the story doesn't have: its
  # command line stands as written.
  defp worked(%Slice{todo: :none}, _step), do: :ok

  defp worked(%Slice{processor: %Element{module: processor}} = slice, step) do
    Code.ensure_loaded(processor)

    if function_exported?(processor, :work, 1) do
      expected = command(step)
      generated = generated(slice)

      case processor.work(step.todo_row) do
        {:ok, %_{} = command} ->
          if drop(command, generated) == drop(expected, generated),
            do: :ok,
            else:
              {:error,
               header(step, nil) <>
                 "the processor's work/1 doesn't turn the to-do row into the command line\n" <>
                 "expected: #{inspect(expected, pretty: true)}\n" <>
                 "work/1: #{inspect(command, pretty: true)}"}

        other ->
          {:error,
           header(step, nil) <>
             "the processor's work/1 on the to-do row: #{inspect(other, pretty: true)}"}
      end
    else
      :ok
    end
  end

  defp worked(_slice, _step), do: :ok

  defp generated(%Slice{command: %Element{generated: generated}}), do: generated || []
  defp generated(_slice), do: []

  defp drop(struct, fields), do: struct |> Map.from_struct() |> Map.drop(fields)

  defp header(step, given) do
    "story: #{step.title}#{if step.repeat, do: " (repeats #{inspect(step.slice.name)})"}\n" <>
      if(given, do: "given (the event lines above it): #{length(given)} event(s)\n", else: "")
  end

  @doc """
  What each view's code read while the story was told: `%{view => types}`,
  the event types its queries selected at its steps (and as a to-do view,
  at its automations' steps), or `:all` when a query selects any type.
  Only the views with told steps.
  """
  def observed(model) do
    model = model(model)
    steps = steps(model)

    for {step, i} <- Enum.with_index(steps),
        {view, module, args} <- reading(model, step),
        reduce: %{} do
      acc ->
        given = history(Enum.take(steps, i))
        store = Datumo.Scenario.given(given).store

        types =
          try do
            {_value, items} = Datumo.StateView.view(module, args, &select(store, &1))
            selected(items)
          rescue
            _ -> MapSet.new()
          end

        Map.update(acc, view, types, &union(&1, types))
    end
  end

  defp reading(_model, %Step{slice: %Slice{type: :state_view} = view} = step) do
    if told?(step),
      do: [{view.name, step.read_model.module, step.read_model.story.args}],
      else: []
  end

  defp reading(model, %Step{slice: %Slice{type: :automation, todo: todo} = slice} = step)
       when is_binary(todo) do
    case {told?(step), todo_view(model, slice)} do
      {true, module} when module != nil -> [{todo, module, todo_args(slice)}]
      _ -> []
    end
  end

  defp reading(_model, _step), do: []

  defp select(store, query), do: Enum.filter(store, &Datumo.Query.selects?(query, &1))

  defp selected(items) do
    if Enum.any?(items, &(&1 == :all or match?(%Datumo.Query{types: []}, &1))),
      do: :all,
      else: MapSet.new(for(%Datumo.Query{types: types} <- items, t <- types, do: t))
  end

  defp union(:all, _), do: :all
  defp union(_, :all), do: :all
  defp union(a, b), do: MapSet.union(a, b)

  defp model(%Model{} = model), do: model
  defp model(module) when is_atom(module), do: module.__datumo_model__()
end
