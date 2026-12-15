defmodule Datumo.Model.Actor do
  @moduledoc """
  Who uses the system, as `actors do … end` declares it (since 0.7.61): an
  actor is the `access` its slices name (`:student`), the words a person
  reads for it (`"Student"`), the board's lanes it stands for (`lanes:`, the
  model's record of where it came from) and, when the model says so, what its
  home shows (`home: [views: [...], actions: [...]]`, slice titles; without
  it the home is the default, `Datumo.Menu`).

  The order is the order a person is matched in: someone who is several
  actors lands on the first one's home. `:public` (nobody signed in) may be
  declared to name it or to say its home; `:system` can't be.
  """

  defstruct name: nil, label: nil, lanes: [], home: nil

  @type t :: %__MODULE__{
          name: atom(),
          label: String.t(),
          lanes: [String.t()],
          home: %{views: [String.t()], actions: [String.t()]} | nil
        }

  @doc false
  # The `actors` block's entries as actors, and their problems against the
  # model's slices (a home names served views and state changes).
  def build(entries, slices) do
    served = Map.new(slices, fn {_chapter, s} -> {s.name, s} end)

    Enum.reduce(entries, {[], []}, fn {name, label, opts}, {actors, problems} ->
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

          not Keyword.keyword?(opts) or Keyword.keys(opts) -- [:lanes, :home] != [] ->
            [say.("takes only `lanes:` and `home:`, not #{inspect(opts)}")]

          not strings?(opts[:lanes] || []) ->
            [say.("`lanes:` is a list of the board's lane names (strings)")]

          true ->
            home_problems(opts[:home], served, say)
        end

      if found == [] do
        actor = %__MODULE__{
          name: name,
          label: label,
          lanes: opts[:lanes] || [],
          home: home(opts[:home])
        }

        {actors ++ [actor], problems}
      else
        {actors, problems ++ found}
      end
    end)
  end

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
