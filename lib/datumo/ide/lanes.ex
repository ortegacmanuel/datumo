defmodule Datumo.IDE.Lanes do
  @moduledoc false
  # The top lanes, the same in the overview and the chapter pages: Event
  # Modeling's upper band. Since 0.7.105 a lane per person (Adam's USR,
  # `Bo (Student)`) for the steps `by` them, then their role's lane for its
  # steps that name no one, actor by actor in the model's order; undeclared
  # roles after; `System (Automation)` last.
  #
  # A lane key: `{:person, "Bo"}`, a role (`:student`) or `:system`.

  alias Datumo.Model.Slice

  @doc "The lanes a step's top sits in: its people's, else its role's; none when nobody sees it."
  def of(%Slice{by: [_ | _] = by}, _original), do: Enum.map(by, &{:person, &1})
  def of(_step, %Slice{type: :automation}), do: [:system]
  def of(_step, %Slice{access: access}) when access != nil, do: [access]
  def of(_step, _original), do: []

  @doc "The lanes in order, `[{key, label}]`, of those `used`."
  def ordered(actors, used) do
    used = MapSet.new(used)

    declared =
      Enum.flat_map(actors || [], fn a ->
        label = a.label || to_string(a.name)
        people = for p <- a.people || [], do: {{:person, p}, "#{p} (#{label})"}
        people ++ [{a.name, label}]
      end)

    known = MapSet.new(declared, &elem(&1, 0))

    others =
      for k <- used, is_atom(k), k != :system, not MapSet.member?(known, k), do: {k, to_string(k)}

    # a person no actor declares (the model refuses it; an imported one may)
    strangers =
      for {:person, p} = k <- used, not MapSet.member?(known, k), do: {k, p}

    Enum.filter(declared, &MapSet.member?(used, elem(&1, 0))) ++
      Enum.sort(others) ++
      Enum.sort(strangers) ++
      if(MapSet.member?(used, :system), do: [{:system, "System (Automation)"}], else: [])
  end
end
