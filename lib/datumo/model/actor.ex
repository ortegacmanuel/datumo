defmodule Datumo.Model.Actor do
  @moduledoc """
  Who uses the system, as `actors do … end` declares it (since 0.7.61): the
  legend of the `access` names the slices use. A slice's `access :student`
  is who the slice is for (on the board, the lane it sits in); the actor
  says that name in the words a person reads (`"Student"`; without them,
  the name made readable), the board's lanes it stands for (`lanes:`, the
  model's record of where it came from) and, by its place in the block,
  the order a person is matched in: someone who is several actors starts
  from the first one's start (`Datumo.Menu`). Declaring an actor grants
  nothing: the app's identity says who the caller is (`allowed?/2`).

  `people:` (since 0.7.105) names the actor's people, Event Modeling's
  users (Adam's USR, an instance of a role: `Bo (Student)`), in the order
  their lanes are drawn; a step says who with `by`. Notation only: the IDE
  draws a lane per person, nothing grants by it.

  `:public` (nobody signed in) may be declared to name it; `:system` can't
  be. `home:` (before 0.7.90) is still read, but no longer by the model:
  where an actor starts is derived (`Datumo.Menu.start/2`), and what a home
  page shows of it is the page's (`datumo_live`'s config).
  """

  defstruct name: nil, label: nil, lanes: [], people: [], home: nil

  @type t :: %__MODULE__{
          name: atom(),
          label: String.t(),
          lanes: [String.t()],
          people: [String.t()],
          home: %{views: [String.t()], actions: [String.t()]} | nil
        }

  @doc false
  # The `actors` block's entries as actors, and their problems against the
  # model's slices (a home names served views and state changes).
  def build(entries, slices) do
    served = Map.new(slices, fn {_chapter, s} -> {s.name, s} end)

    Enum.reduce(entries, {[], []}, fn {name, label, opts}, {actors, problems} ->
      # `actor :student, lanes: [...]`: no words, only options.
      {label, opts} = if is_list(label), do: {nil, label ++ opts}, else: {label, opts}
      label = label || words(name)
      say = &"actors: #{inspect(name)} #{&1}"

      found =
        cond do
          not is_atom(name) or name in [nil, true, false] ->
            ["actors: an actor is the access its slices name (an atom), not #{inspect(name)}"]

          name == :system ->
            [say.("is the app's own code, not someone: it can't be declared")]

          Enum.any?(actors, &(&1.name == name)) ->
            [say.("is declared twice")]

          not is_binary(label) ->
            [say.("is named with words (a string), not #{inspect(label)}")]

          not Keyword.keyword?(opts) or Keyword.keys(opts) -- [:lanes, :people, :home] != [] ->
            [say.("takes only `lanes:`, `people:` and `home:`, not #{inspect(opts)}")]

          not strings?(opts[:lanes] || []) ->
            [say.("`lanes:` is a list of the board's lane names (strings)")]

          not strings?(opts[:people] || []) or
              Enum.any?(opts[:people] || [], &(String.trim(&1) == "")) ->
            [say.("`people:` is a list of names (strings), as a person reads them")]

          dup = duplicate(opts[:people] || [], Enum.flat_map(actors, & &1.people)) ->
            [say.("names #{inspect(dup)} twice: one person, one name in the model")]

          true ->
            home_problems(opts[:home], served, say)
        end

      if found == [] do
        actor = %__MODULE__{
          name: name,
          label: label,
          lanes: opts[:lanes] || [],
          people: opts[:people] || [],
          home: home(opts[:home])
        }

        {actors ++ [actor], problems}
      else
        {actors, problems ++ found}
      end
    end)
  end

  defp duplicate(people, taken) do
    Enum.find(people, &(&1 in taken)) || Enum.find(people -- Enum.uniq(people), & &1)
  end

  @doc false
  # Each step's `by` against the actors' people (since 0.7.105): a declared
  # person, of the step's role. A step open to everyone (`:public`,
  # `:signed_in`) and an automation take anyone; a step nobody sees, no one.
  def by_problems(%Datumo.Model{actors: actors} = model) do
    role_of = for a <- actors, p <- a.people, into: %{}, do: {p, a.name}

    originals =
      for {_, s} <- Datumo.Model.all_slices(model), into: %{}, do: {s.name, s}

    for {chapter, step} <- Datumo.Model.steps(model),
        step.by != [],
        original = if(step.type == :repeat, do: originals[step.repeats], else: step),
        original != nil,
        problem <- step_by(step, original, role_of),
        do: "#{chapter} / #{step.name}: #{problem}"
  end

  defp step_by(step, original, role_of) do
    Enum.flat_map(step.by, fn person ->
      role = role_of[person]

      cond do
        role == nil ->
          ["by #{inspect(person)}: no actor's `people:` names them"]

        original.type == :automation ->
          []

        original.access == nil ->
          ["by #{inspect(person)}: nobody sees this step (it has no `access`)"]

        original.access in [:public, :signed_in] ->
          []

        role != original.access ->
          [
            "by #{inspect(person)}: #{person} is #{inspect(role)}, the step is #{inspect(original.access)}'s" <>
              if(step.type == :repeat, do: " (its original's access)", else: "")
          ]

        true ->
          []
      end
    end)
  end

  # `:student` → "Student", `:signed_in` → "Signed in".
  defp words(name) when is_atom(name) and name not in [nil, true, false],
    do: name |> to_string() |> String.replace("_", " ") |> String.capitalize()

  defp words(_name), do: nil

  defp home(nil), do: nil
  defp home(home), do: %{views: home[:views] || [], actions: home[:actions] || []}

  defp home_problems(nil, _served, _say), do: []

  defp home_problems(home, served, say) do
    if not Keyword.keyword?(home) or Keyword.keys(home) -- [:views, :actions] != [] or
         not strings?(home[:views] || []) or not strings?(home[:actions] || []) do
      [
        say.(
          "`home:` is `[views: [\"…\"], actions: [\"…\"]]`, slice titles, not #{inspect(home)}"
        )
      ]
    else
      for {key, kind} <- [views: :state_view, actions: :state_change],
          title <- home[key] || [],
          problem = slice_problem(served[title], title, kind),
          problem != nil,
          do: say.("home: #{problem}")
    end
  end

  defp slice_problem(nil, title, _kind), do: "#{inspect(title)} isn't a slice of the model"

  defp slice_problem(%{type: type}, title, kind) when type != kind,
    do: "#{inspect(title)} is a #{type}, not a #{kind}"

  defp slice_problem(%{access: nil}, title, _kind),
    do: "#{inspect(title)} has no `access`: nobody may call it"

  defp slice_problem(_slice, _title, _kind), do: nil

  defp strings?(list), do: is_list(list) and Enum.all?(list, &is_binary/1)
end
