defmodule Datumo.Available do
  @moduledoc """
  What an actor can do now (since 0.7.79, experimental): every state change
  the actor may call, each tried without writing anything
  (`Datumo.Entry.try/6`) with only what the actor provides.

      Courses.Model.available(student)
      #=> [%{title: "Enrol", status: :available, reason: nil, says: nil},
      #    %{title: "Leave course", status: :unknown, reason: nil, says: nil},
      #    %{title: "Ask for a refund", status: :refused,
      #      reason: :nothing_paid, says: "You haven't paid for anything yet."}]

  The list is in `model.ex` order, and it has every state change the actor's
  access allows, whatever its status, so each renderer chooses:

    * `:available`: the decider would write events;
    * `:nothing_to_do`: it would accept and write nothing;
    * `:refused`: it refuses; `reason` is the decider's, `says` the model's
      words for it (a slice's `refusals` or the vocabulary's `message`) when
      it has some, else `nil`;
    * `:unknown`: it can't tell yet (fields the person hasn't said, a
      decider that raised), or the data couldn't be read (`reason`
      `:store_unavailable`). Worth offering: the real run decides.

  It's advice: what only the real run checks (uniqueness, races) can still
  refuse. datumo_live keeps the available and unknown ones on a home and on
  a list's rows, drops the others, and shows the refused ones greyed only
  with `show_refused:`. MCP, HTTP and the CLI return them all. The guide
  «What a person can do now» puts it all together.

  Options:

    * `values:` a row's values, the params each one is tried with (string or
      atom keys), so a row offers only what makes sense for it;
    * `only:` the titles to try, when not all of them.

  ## The switch

  The functions always work. Whether a screen shows the list is the app's
  choice, in its config, off unless it says so:

      config :courses, Datumo.Available,
        enabled: true,       # default false
        actors: [:student],  # default :all
        show_refused: false, # greyed out, with the words, when true
        row_cap: 20          # the most rows of one view to try

  `config/1` reads it, from the app the model's module belongs to, and
  `on?/2` says whether it's on for an actor.

  ## Kept up to date (since 0.7.81)

  With the switch on, `Datumo.App` runs one `Datumo.Available.Server` per
  actor someone is watching (`watch/3`, `Model.watch_available/2`). It keeps
  the list, works it out again after the events its dry runs read (a burst
  of them gives one recompute), and tells its watchers when it changed. It
  stops a while after its last watcher is gone. One node only.

  Each recompute emits `[:datumo, :available, :recompute]` (`:telemetry`):
  measurements `duration` (native units), `actions` and `folds`; metadata
  `model` and `types` (the event types it now waits for).
  """

  alias Datumo.Model
  alias Datumo.Model.Slice

  @defaults [enabled: false, actors: :all, show_refused: false, row_cap: 20]

  @doc "The app's settings for the model, over the defaults. See the moduledoc."
  def config(model) when is_atom(model) do
    app = Application.get_application(model)
    Keyword.merge(@defaults, if(app, do: Application.get_env(app, __MODULE__, []), else: []))
  end

  @doc """
  Whether a screen shows `actor` what it can do: the app has it `enabled`,
  and `actors` is `:all` or names one the identity says `actor` is.
  `config` is `config(model)` unless given.
  """
  def on?(model, actor, config \\ nil) when is_atom(model) do
    config = if config, do: Keyword.merge(@defaults, config), else: config(model)

    config[:enabled] == true and
      case config[:actors] do
        :all ->
          true

        actors when is_list(actors) ->
          identity = model.__datumo_identity__()
          identity != nil and Enum.any?(actors, &(identity.allowed?(actor, &1) == true))
      end
  end

  @doc "What `actor` can do now. See the moduledoc."
  def list(%Model{} = model, store, identity, actor, opts \\ []) do
    model |> compute(store, identity, actor, opts) |> elem(0)
  end

  @doc """
  The list, with what it took: `{list, types, folds}`. `types` are the event
  types its dry runs read (`:all` when one read every type): an event of one
  of them may change the list, and no other can. `folds` counts the folds
  run. Two state changes with the same decider and the same query share one
  fold: the state only depends on those.
  """
  def compute(%Model{} = model, store, identity, actor, opts \\ []) do
    only = Keyword.get(opts, :only)
    params = opts |> Keyword.get(:values, %{}) |> Map.new(fn {k, v} -> {to_string(k), v} end)
    memo = make_ref()
    Process.put(memo, {%{}, MapSet.new(), 0})

    fold = fn decider, command, read ->
      key = {decider, List.wrap(decider.query(command))}
      {folds, types, count} = Process.get(memo)

      case folds do
        %{^key => result} ->
          result

        _ ->
          {_, _, _, items} = result = Datumo.Decide.fold(decider, command, read)
          Process.put(memo, {Map.put(folds, key, result), read_types(items, types), count + 1})
          result
      end
    end

    list =
      for {_, %Slice{type: :state_change} = slice} <- Model.slices(model),
          only == nil or slice.name in only,
          Datumo.Entry.allowed?(identity, slice, actor) do
        model
        |> Datumo.Entry.try(store, identity, slice.name, params, actor, fold: fold)
        |> entry(model, slice)
      end

    {_, types, count} = Process.delete(memo)
    {list, if(MapSet.member?(types, :all), do: :all, else: types), count}
  end

  # A query item with no types reads every type (by its tags).
  defp read_types(items, types) do
    Enum.reduce(items, types, fn
      %Datumo.Query{types: []}, acc -> MapSet.put(acc, :all)
      %Datumo.Query{types: t}, acc -> MapSet.union(acc, MapSet.new(t))
      :none, acc -> acc
      _, acc -> MapSet.put(acc, :all)
    end)
  end

  @doc """
  The state changes `actor`'s homes offer (since 0.7.83): the actions of
  each of its homes (`Datumo.Menu`, `as:` each one), together. What the
  server keeps up to date and the transports answer: what a person finds
  on a home, not every state change access allows (those about one record
  are reached through a view's rows).
  """
  def home_actions(model, actor) when is_atom(model) do
    menu = model.menu(actor)

    homes =
      if menu.homes == [], do: [menu], else: Enum.map(menu.homes, &model.menu(actor, as: &1))

    homes |> Enum.flat_map(& &1.actions) |> Enum.uniq()
  end

  @doc """
  Tells the calling process what `actor` can do now, and again each time it
  changes (since 0.7.81, experimental): `{:ok, list}` now, then
  `{:datumo_available, list}` messages, as long as the caller lives. One
  `Datumo.Available.Server` per actor serves every caller, so two tabs cost
  one. `{:error, :disabled}` when the switch is off for `actor`,
  `{:error, :not_started}` when the app's `Datumo.App` isn't running it.
  `opts`: `config:` instead of the app's (`on?/3`).
  """
  def watch(model, actor, opts \\ []) when is_atom(model) do
    if on?(model, actor, opts[:config]),
      do: Datumo.Available.Server.watch(model, actor, opts),
      else: {:error, :disabled}
  end

  @doc """
  The processes `Datumo.App` starts for `model` when the switch is on: the
  registry of the actors' servers and their supervisor. None when it's off.
  """
  def children(model, config \\ nil) when is_atom(model) do
    if (config || config(model))[:enabled] == true,
      do: [
        {Registry, keys: :unique, name: registry(model)},
        {DynamicSupervisor, strategy: :one_for_one, name: supervisor(model)}
      ],
      else: []
  end

  @doc false
  def registry(model), do: Module.concat([model, Datumo.Available.Registry])

  @doc false
  def supervisor(model), do: Module.concat([model, Datumo.Available.Supervisor])

  defp entry(:available, _model, slice), do: entry(slice, :available, nil, nil)
  defp entry(:nothing_to_do, _model, slice), do: entry(slice, :nothing_to_do, nil, nil)
  defp entry(:unknown, _model, slice), do: entry(slice, :unknown, nil, nil)

  defp entry({:refused, reason}, model, slice),
    do: entry(slice, :refused, reason, says(model, slice, reason))

  defp entry({:error, %Ecto.Changeset{}}, _model, slice),
    do: entry(slice, :unknown, :invalid_values, nil)

  defp entry({:error, reason}, _model, slice), do: entry(slice, :unknown, reason, nil)

  defp entry(%Slice{name: name}, status, reason, says),
    do: %{title: name, status: status, reason: reason, says: says}

  defp says(model, slice, reason) when is_atom(reason) do
    if Datumo.Vocabulary.message?(model, slice, reason),
      do: Datumo.Vocabulary.message(model, slice, reason)
  end

  defp says(_model, _slice, _reason), do: nil
end
