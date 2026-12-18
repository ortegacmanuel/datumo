defmodule Datumo.Loop do
  @moduledoc """
  The loop, read off the model: after a person acts, they should land on a
  page that shows what their action did. That holds when some view they may
  read reads an event the action produced. This module works that out from
  the model alone, with nothing new in `model.ex`.

  `outcomes/2` gives the views that show a state change's result. It follows
  automations: when an automation's to-do view reads an event the change
  produced, the events the automation produces count too, and so on. An
  automation declares its own command, decider and `produces`, so the chain
  is exact. A state change that hands its work to an import automation is
  shown by the view that reads the import's events.

  `blind/1` gives the state changes a person may call whose result no view
  they may read shows: the `:loop` rule (`Datumo.Rules.Loop`) reports them.
  datumo_live uses `outcomes/2` to choose where a page lands after success.
  """

  alias Datumo.Model
  alias Datumo.Model.Slice

  @doc """
  The views (served state views, those with `access`) that read an event the
  state change `name` produces, directly or through automations, as
  `{chapter, slice}` in model order. `[]` for an unknown name or a slice
  that isn't a state change.
  """
  def outcomes(%Model{} = model, name) do
    slices = Model.slices(model)

    case Enum.find(slices, fn {_, s} -> s.name == name and s.type == :state_change end) do
      nil ->
        []

      {_, change} ->
        events = follow(slices, types(change.produces), MapSet.new())

        for {_, %Slice{type: :state_view, access: access} = view} = pair <- slices,
            access != nil,
            Enum.any?(view.reads, &(to_string(&1) in events)),
            do: pair
    end
  end

  @doc """
  The outcome views of `name` that `access` may read: see `visible?/2`.
  """
  def outcomes(%Model{} = model, name, access) do
    for {_, view} = pair <- outcomes(model, name), visible?(view.access, access), do: pair
  end

  @doc """
  Whether a view with access `view` can show an action's result to someone
  calling it with access `action`, read from the model only:

    * the same access, or a `:public` view;
    * a `:signed_in` view, for any actor but `:public`;
    * any view for an action whose access is `:signed_in`: such an action can
      give the account a role (accepting an invitation makes it an
      exporter), so a view for that role counts;
    * any view for `:system`.

  At runtime a page asks the real actor (`can?`); this is the model's
  answer, without one.
  """
  def visible?(view, action) when view == action, do: true
  def visible?(:public, _action), do: true
  def visible?(:signed_in, action), do: action != :public
  def visible?(_view, action) when action in [:signed_in, :system], do: true
  def visible?(_view, _action), do: false

  @doc """
  The state changes a person may call whose result no view they may read
  shows, as `{chapter, slice}`: blind actions. Left out are slices without
  `access` (not served), `:system` ones (the app's own code), and a pack's
  (the pack is headless; its app shows its results).
  """
  def blind(%Model{} = model) do
    for {_, %Slice{type: :state_change, access: access, pack: nil} = s} = pair <-
          Model.slices(model),
        access not in [nil, :system],
        outcomes(model, s.name, access) == [],
        do: pair
  end

  # The event types `events` lead to: themselves, plus what every automation
  # whose to-do view reads one of them produces, until nothing new.
  defp follow(slices, events, seen) do
    views = for {_, %Slice{type: :state_view} = v} <- slices, into: %{}, do: {v.name, v}

    next =
      for {_, %Slice{type: :automation, todo: todo} = a} <- slices,
          a.name not in seen,
          %Slice{reads: reads} <- [views[todo]],
          Enum.any?(reads, &(to_string(&1) in events)),
          do: a

    case next do
      [] ->
        events

      automations ->
        produced = automations |> Enum.flat_map(& &1.produces) |> types()

        follow(
          slices,
          MapSet.union(events, produced),
          MapSet.union(seen, MapSet.new(automations, & &1.name))
        )
    end
  end

  defp types(elements) when is_list(elements), do: MapSet.new(elements, &to_string(&1.name))
  defp types(%MapSet{} = set), do: set
end
