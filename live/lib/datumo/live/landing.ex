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

  `derive/1` is the default, the model's rule (`Datumo.Loop.landing/4`) with
  the router's pages, in this order:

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

  @doc """
  The default target: see the moduledoc. The rule is the model's
  (`Datumo.Loop.landing/4`); this says which views have a page whose route
  fills, and which ones the `return_to` page shows.
  """
  def derive(%{model: model, title: title} = ctx) do
    Datumo.Loop.landing(model, title, ctx.actor,
      values: ctx.values,
      shows?: fn view -> fill(ctx.pages[view], ctx.values) != nil end,
      origin: origin(ctx)
    )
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
    Live.slice!(model, title)
    Datumo.Loop.landing_views(model.__datumo_model__(), title)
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

  # The views the `return_to` page shows: those whose page it is, and the
  # views on the actor's home when it is the home. nil without a return_to.
  defp origin(%{return_to: nil}), do: nil

  defp origin(%{return_to: return_to, pages: pages} = ctx) do
    path = URI.parse(return_to).path

    own =
      for {view, route} <- pages, is_binary(view), matches?(route, path), do: view

    home =
      if pages[:home] != nil and path == pages[:home],
        do: ctx.model.menu(ctx.actor).views,
        else: []

    own ++ home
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
  defp values(events, params), do: Datumo.Loop.values(events, params)

  defp stringify(map),
    do: for({k, v} <- map, v != nil, into: %{}, do: {to_string(k), v})
end
