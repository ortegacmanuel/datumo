defmodule Datumo.Live.Landing do
  @moduledoc """
  Where a page goes after a state change went through: a page that shows
  what the action did (the loop, see `Datumo.Loop`). Never the form again.

  A page's `landing/2` returns a **target**, a place in the model:

    * `{:view, "Title", values}`: that view's page, its route filled in by
      name from `values` (the events' fields and the command's);
    * `:origin`: the page the person came from (`return_to`), else what
      `derive/1` finds;
    * `:home`: the router's `Datumo.Live.Home` page, else `/`;
    * `{:path, "/…"}`: a path of the app's own. It works, but nothing can
      check it shows the change: `mix datumo.live.check` warns.

  `derive/1` is the default, in this order:

    1. `return_to`, when its page shows one of the action's outcome views
       (the home counts when one of its views does);
    2. the first outcome view's page the actor may read, with its route
       filled: the slice's own chapter first, then the model's order (a
       page that composes the view and lists it in
       `__datumo_live_slices__/0` counts as its page);
    3. the first one the model says the action's caller can come to read
       (`Datumo.Loop.visible?/2`): an action can give the caller a role, as
       accepting an invitation does, and the page it lands on mounts with
       the actor read again;
    4. `return_to`, even when its page doesn't show the change: it's where
       the person came from;
    5. the home.
  """

  alias Datumo.Live

  @doc """
  What a landing works from: the page's `@datumo` (`:model`, `:title`,
  `:return_to`), the actor, the events, the command's params and the
  router's places (`Datumo.Live.places/2`: its pages, and the views a
  page composes).
  """
  def context(datumo, actor, events, params, pages) do
    %{
      model: datumo.model,
      title: datumo.title,
      return_to: datumo[:return_to],
      actor: actor,
      values: values(events, params),
      pages: pages
    }
  end

  @doc "The default target: see the moduledoc."
  def derive(%{model: model, title: title} = ctx) do
    outcomes = outcomes(model, title)
    {_, slice} = Live.slice!(model, title)

    reachable =
      for view <- outcomes,
          path = fill(ctx.pages[view.name], ctx.values),
          path != nil,
          do: {view, path}

    cond do
      ctx.return_to &&
          (shows?(ctx.return_to, outcomes, ctx.pages) or home_shows?(ctx, outcomes)) ->
        :origin

      found = Enum.find(reachable, fn {view, _} -> model.can?(view.name, ctx.actor) end) ->
        {:view, elem(found, 0).name, ctx.values}

      found =
          Enum.find(reachable, fn {view, _} ->
            Datumo.Loop.visible?(view.access, slice.access)
          end) ->
        {:view, elem(found, 0).name, ctx.values}

      ctx.return_to ->
        :origin

      true ->
        :home
    end
  end

  @doc "The path a target leads to."
  def path({:path, path}, _ctx), do: path
  def path(:home, ctx), do: ctx.pages[:home] || "/"

  def path(:origin, ctx),
    do: ctx.return_to || ctx |> Map.put(:return_to, nil) |> derive() |> path(ctx)

  def path({:view, title, values}, ctx) do
    case fill(ctx.pages[title], Map.merge(ctx.values, stringify(values || %{}))) do
      nil ->
        raise ArgumentError,
              "landing on #{inspect(title)}: the router has no page for it, " <>
                "or its route needs a value the events and the command don't carry"

      path ->
        path
    end
  end

  @doc """
  The views that show what the state change `title` did, as slices: the
  model's outcomes (`Datumo.Loop.outcomes/2`), the slice's own chapter first.
  """
  def outcomes(model, title) do
    {chapter, _} = Live.slice!(model, title)
    pairs = Datumo.Loop.outcomes(model.__datumo_model__(), title)
    {own, rest} = Enum.split_with(pairs, fn {c, _} -> c == chapter end)
    Enum.map(own ++ rest, &elem(&1, 1))
  end

  @doc "Whether `path` is the page of one of `views` (its route, any values)."
  def shows?(path, views, pages) do
    path = path |> URI.parse() |> Map.get(:path)
    Enum.any?(views, fn view -> matches?(pages[view.name], path) end)
  end

  @doc """
  A route with its segments (`:name`) filled from `values`; nil without a
  route or a value for one of them.
  """
  def fill(nil, _values), do: nil

  def fill(route, values) do
    route
    |> String.split("/")
    |> Enum.reduce_while([], fn
      ":" <> name, acc ->
        case values[name] do
          v when v in [nil, ""] -> {:halt, nil}
          v -> {:cont, [URI.encode(to_string(v), &URI.char_unreserved?/1) | acc]}
        end

      part, acc ->
        {:cont, [part | acc]}
    end)
    |> case do
      nil -> nil
      parts -> parts |> Enum.reverse() |> Enum.join("/")
    end
  end

  # `return_to` is the home, and a view on the actor's home shows the change.
  defp home_shows?(%{pages: pages, return_to: return_to} = ctx, outcomes) do
    home = pages[:home]

    home != nil and URI.parse(return_to).path == home and
      Enum.any?(ctx.model.menu(ctx.actor).views, fn view ->
        Enum.any?(outcomes, &(&1.name == view))
      end)
  end

  defp matches?(nil, _path), do: false

  defp matches?(route, path) do
    r = String.split(route, "/")
    p = String.split(path || "", "/")

    length(r) == length(p) and
      Enum.all?(Enum.zip(r, p), fn
        {":" <> _, value} -> value != ""
        {same, same} -> true
        _ -> false
      end)
  end

  # The command's params, then the events' fields on top: string keys.
  defp values(events, params) do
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
end
