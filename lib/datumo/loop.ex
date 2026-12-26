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

  `landing/4` says where a person goes after a state change went through: a
  place in the model (a view and its values, where they came from, or the
  home). A renderer (datumo_live, MCP, HTTP, a CLI) turns that place into
  its own address; it tells `landing/4` which views it can show and which
  ones the place the person came from shows.

  `row_actions/4` gives the state changes a view's rows lead to; the `:loop`
  rule warns when one of them doesn't come back to a view that shows it.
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

  @doc """
  Commands offered in place on a screen that doesn't show their result
  (since 0.7.84, `Datumo.Model.screens/1`), as `{screen, command, lands_on}`:
  the command names a screen that has views, none of those views reads what
  it produces (directly or through automations), and none leads to it as a
  next step (`next_step:`, `module`'s scenarios). `lands_on` is the view the
  person is taken to instead (`landing_views/2`'s first). A command on a
  screen of its own (no views) is closed by its landing; a command no view
  shows at all is `blind/1`'s, not this.
  """
  def screen_gaps(%Model{} = model, module) when is_atom(module) do
    for screen <- Model.screens(model),
        screen.views != [],
        %{title: command} <- screen.commands,
        elsewhere = landing_views(model, command),
        elsewhere != [],
        not Enum.any?(elsewhere, &(&1.name in screen.views)),
        not Enum.any?(screen.views, &(command in next_steps(module, &1))),
        do: {screen.name, command, hd(elsewhere).name}
  end

  defp next_steps(module, view) do
    if function_exported?(module, :__datumo_model__, 0),
      do: Model.next_steps(module, view),
      else: []
  end

  @doc """
  Where a person lands after the state change `title` went through, as a
  place in the model:

    * `:origin`: back where they came from;
    * `{:view, "Title", values}`: that view, with `values`;
    * `:home`: the actor's home.

  `model` is the model module (`use Datumo.Model`), `actor` who acted.
  Options:

    * `:values`: the values the place is filled from, usually
      `values/2` of the events and the command's params (default `%{}`);
    * `:shows?`: `fn view_name -> boolean end`, whether the renderer can
      show that view with these values (datumo_live: it has a page whose
      route fills). Default: every view;
    * `:origin`: the names of the views the place the person came from
      shows, or `nil` when there is no such place (default);
    * `:story`: rank the told result frame first (`result_frames/2`), as
      the app's `landing: :story` does (default: the app's setting, see
      `story?/1`).

  In this order:

    1. `:origin`, when it shows one of the outcome views;
    2. the first outcome view (`landing_views/2`, or with `:story` the told
       result frames first) the renderer shows and the actor may read
       (`model.can?/2`);
    3. the first one the renderer shows that the model says the caller can
       come to read (`visible?/2`): an action can give the caller a role,
       as accepting an invitation does;
    4. `:origin`, even when it doesn't show the change;
    5. `:home`.
  """
  def landing(model, title, actor, opts \\ []) when is_atom(model) do
    %Model{} = m = model.__datumo_model__()

    slice =
      case Enum.find(Model.slices(m), fn {_, s} -> s.name == title end) do
        {_, %Slice{type: :state_change} = slice} -> slice
        _ -> raise ArgumentError, "#{inspect(model)} has no state change #{inspect(title)}"
      end

    values = Keyword.get(opts, :values, %{})
    shows? = Keyword.get(opts, :shows?, fn _ -> true end)
    origin = Keyword.get(opts, :origin)

    views =
      if Keyword.get_lazy(opts, :story, fn -> story?(model) end),
        do: story_views(m, title),
        else: landing_views(m, title)

    reachable = Enum.filter(views, &shows?.(&1.name))

    cond do
      origin != nil and Enum.any?(views, &(&1.name in origin)) ->
        :origin

      view = Enum.find(reachable, &model.can?(&1.name, actor)) ->
        {:view, view.name, values}

      view = Enum.find(reachable, &visible?(&1.access, slice.access)) ->
        {:view, view.name, values}

      origin != nil ->
        :origin

      true ->
        :home
    end
  end

  @doc """
  Whether the app lands on the story's result frames (since 0.7.98,
  experimental): `config :my_app, Datumo.Loop, landing: :story`. Off
  (`:derived`, `landing_views/2` alone) by default.
  """
  def story?(model) when is_atom(model) do
    app = Application.get_application(model)
    app != nil and Keyword.get(Application.get_env(app, __MODULE__, []), :landing) == :story
  end

  @doc """
  The told result frames of the state change `name` (since 0.7.98): the
  views the story shows right after its step, before the next state change
  or automation (a repeat counts as its original view), that show its
  result (`outcomes/2`), as slices in story order.
  """
  def result_frames(%Model{} = model, name) do
    views =
      for {_, %Slice{type: :state_view} = v} <- Model.slices(model), into: %{}, do: {v.name, v}

    outcomes = MapSet.new(outcomes(model, name), fn {_, v} -> v.name end)

    model
    |> Model.steps()
    |> Enum.drop_while(fn {_, s} -> s.name != name end)
    |> Enum.drop(1)
    |> Enum.map(fn
      {_, %Slice{type: :repeat, repeats: original}} -> Map.get(views, original, :stop)
      {_, %Slice{type: :state_view} = v} -> v
      _ -> :stop
    end)
    |> Enum.take_while(&(&1 != :stop))
    |> Enum.filter(&(&1.name in outcomes))
    |> Enum.uniq_by(& &1.name)
  end

  # The told result frames first, then the derived order.
  defp story_views(model, name) do
    Enum.uniq_by(result_frames(model, name) ++ landing_views(model, name), & &1.name)
  end

  @doc """
  The outcome views of the state change `name` (`outcomes/2`), as slices,
  the ones in its own chapter first, then the model's order. `[]` for an
  unknown name.
  """
  def landing_views(%Model{} = model, name) do
    chapter =
      Enum.find_value(Model.slices(model), fn {c, s} -> if s.name == name, do: c end)

    {own, rest} = model |> outcomes(name) |> Enum.split_with(fn {c, _} -> c == chapter end)
    Enum.map(own ++ rest, &elem(&1, 1))
  end

  @doc """
  The values a landing place is filled from: the command's `params`, then
  the fields of `events` on top, with string keys and no `nil` values.
  """
  def values(events, params) do
    from_events =
      for event <- List.wrap(events), reduce: %{} do
        acc -> Map.merge(acc, event |> fields() |> stringify())
      end

    params |> Kernel.||(%{}) |> stringify() |> Map.merge(from_events)
  end

  defp fields(%_{} = event), do: Map.from_struct(event)
  defp fields(%{} = event), do: event
  defp fields(_), do: %{}

  defp stringify(map),
    do: for({k, v} <- map, v != nil, into: %{}, do: {to_string(k), v})

  @doc """
  The state changes the rows of the view `view` lead to, as
  `%{title:, fields: [name], step: field | nil}`, for `actor` (`model.can?/2`;
  `:system` gets them all). A state change is a row's when its command takes
  ids (`Datumo.Menu.id?/1`, not `generated:`) and the rows have every one of
  them: `fields` are the names a row has (the view's fields, ids included).
  From the view's chapter, or, when the view declares a next step, from any
  chapter, the view's own first; `fields` are the command's the rows have.
  A next step (`next_step:` on the read model) counts as a row field, and
  the state changes its scenarios name as next steps carry `step:`, the
  field: each is offered only on the rows that lead to it.
  """
  def row_actions(model, view, fields, actor) when is_atom(model) do
    m = model.__datumo_model__()

    {chapter, slice} =
      case Enum.find(Model.slices(m), fn {_, s} -> s.name == view end) do
        {c, %Slice{type: :state_view} = s} -> {c, s}
        _ -> raise ArgumentError, "#{inspect(model)} has no state view #{inspect(view)}"
      end

    step = slice.read_model && slice.read_model.next_step
    names = MapSet.new(fields)
    names = if step, do: MapSet.put(names, step), else: names
    steps = if step, do: Model.next_steps(model, view), else: []

    # A view with a next step reaches across chapters; one without keeps to
    # its own, so it doesn't offer every chapter's actions on every row.
    slices =
      m
      |> Model.slices()
      |> Enum.filter(fn {c, _} -> step != nil or c == chapter end)
      |> Enum.sort_by(fn {c, _} -> c != chapter end)

    for {_, %Slice{type: :state_change, access: access} = s} <- slices,
        access != nil,
        model.can?(s.name, actor),
        input = input_fields(s),
        ids = Enum.filter(input, &Datumo.Menu.id?/1),
        ids != [] and Enum.all?(ids, &MapSet.member?(names, &1)) do
      %{
        title: s.name,
        fields: Enum.filter(input, &MapSet.member?(names, &1)),
        step: if(s.name in steps, do: step)
      }
    end
  end

  @doc """
  Which served views lead to which served state changes, read from the
  model alone (since 0.7.85), as `%{view:, command:, ids:, kind:}`: the
  hand-over from one screen to the next. A view leads to a state change
  when the state change takes ids (`Datumo.Menu.id?/1`, not `generated:`)
  and the view has every one of them, among its fields (`fields:`), its
  arguments (`args:`) or its next step (`next_step:`). From the view's own
  chapter, or from any chapter when the view declares a next step, as
  `row_actions/4`. `kind` is `:subject` when every id is one of the view's
  arguments (the action is the page's, «Close the lot» on «Lot»), `:row`
  otherwise (each row offers it, «Lend» on each book).

  `Datumo.Model.screens/1` takes a command's carried ids from here, and the
  model's pictures draw the arrows from one screen to the next with it.
  """
  def leads_to(%Model{} = model) do
    slices = Model.slices(model)

    for {chapter, %Slice{type: :state_view, access: access, read_model: rm} = view} <- slices,
        access != nil and rm != nil,
        args = names(rm.args),
        have = MapSet.new(names(rm.fields) ++ args ++ List.wrap(rm.next_step)),
        {c, %Slice{type: :state_change, access: served} = change} <- slices,
        served != nil,
        rm.next_step != nil or c == chapter,
        ids = change |> input_fields() |> Enum.filter(&Datumo.Menu.id?/1),
        ids != [] and Enum.all?(ids, &MapSet.member?(have, &1)) do
      %{
        view: view.name,
        command: change.name,
        ids: ids,
        kind: if(Enum.all?(ids, &(&1 in args)), do: :subject, else: :row)
      }
    end
  end

  defp names(list) when is_list(list),
    do:
      Enum.map(list, fn
        {name, _} -> name
        name -> name
      end)

  defp names(_), do: []

  @doc """
  The views whose rows lead to a state change that doesn't come back to
  them, as `{chapter, view, action}`: a row's action returns to its view,
  and when the view doesn't read what the action produces, directly or
  through automations, the person won't see the change. Views served
  (`access`) with their fields in the model (`fields:` on the read model).
  """
  def blind_rows(%Model{} = model, module) when is_atom(module) do
    for {chapter, %Slice{type: :state_view, access: access, pack: nil} = view} <-
          Model.slices(model),
        access != nil,
        fields = declared_fields(view),
        fields != [],
        action <- row_actions(module, view.name, fields, :system),
        view.name not in Enum.map(outcomes(model, action.title), fn {_, v} -> v.name end),
        do: {chapter, view, action.title}
  end

  defp declared_fields(%Slice{read_model: %{fields: fields}}) when is_list(fields),
    do: Enum.map(fields, fn {name, _} -> name end)

  defp declared_fields(_), do: []

  # The command fields a person or a row fills: all but the generated ones,
  # in the command's order.
  defp input_fields(%Slice{command: %{module: module} = command}) do
    loaded? = module != nil and Code.ensure_loaded?(module)

    generated =
      if loaded? and function_exported?(module, :__datumo_generated__, 0),
        do: module.__datumo_generated__(),
        else: command.generated || []

    # A model read back from JSON may have no module to ask.
    fields =
      case command do
        %{fields: fields} when is_list(fields) ->
          Keyword.keys(fields)

        _ ->
          if loaded? and function_exported?(module, :__schema__, 1),
            do: module.__schema__(:fields),
            else: []
      end

    fields -- generated
  end

  defp input_fields(_), do: []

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
