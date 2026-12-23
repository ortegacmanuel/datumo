defmodule Datumo.Live.Home do
  @moduledoc """
  The page an actor starts from: the state of the world as that actor sees
  it, and the choices it opens. Like the page of a choose-your-own-adventure
  book: you read where things stand, you choose, and you come back to it
  changed.

      use CoursesWeb, :live_view
      use Datumo.Live.Home, model: Courses.Model

  Its sections' fields read as the model says, or as the home says them
  (`labels:`, `values:`, as on a page: `Datumo.Live.Words`).

  Who it's for is the model's (`Model.menu/2`): the first of its `actors`
  the person is, or the one `?as=admin` names when they're several (the
  navigation links each); nobody signed in, the `:public` home.

  `@datumo.sections` are its views, each read for the actor and kept up to
  date (`Model.watch`), each with the actions its rows lead to (back here
  after); `@datumo.actions` the state changes that aren't about a row
  ("Open course"). Nobody signed in: the `:public` slices, the app's
  landing. `@datumo.actor` is who the home is for (`:clerk`);
  `@datumo.caller` who is calling and `@datumo.here` the home's path, as on
  a page (`Datumo.Live.Page`).

  ## What's on it

  Where the actor starts, as the model derives it (`Model.menu/2`,
  `Datumo.Menu`): the same on this page, the API, MCP or a CLI. The app may
  choose to show fewer of them here, per actor, in its config:

      config :courses, Datumo.Live.Home,
        homes: [admin: [views: ["Courses at a glance"], actions: ["Open course"]]]

  A home shows what it names, in its order, of what the actor starts from:
  it can leave out and reorder, never add (`mix datumo.live.check` says
  when it names one that isn't there). Without one, the whole start. An
  actor's `home:` in the model (before Datumo 0.7.90) is read the same way
  until the config says one. `home/2` on the page (before 0.1.28) still
  works, with a warning when the page compiles: say it in the config.

  ## Available now (experimental, since 0.1.23)

  With the app's `Datumo.Available` switch on for the actor, each of
  `@datumo.actions` is tried first (`Model.available/2`) and kept up to date
  while the page is open (`Model.watch_available/2`): what the decider
  would refuse or has nothing to do for goes; what it would accept, or
  can't tell yet, stays. With `show_refused: true` the refused ones are in
  `@datumo.refused`, each with `says` (the model's words for why, or
  `message :refused` in its vocabulary): a home shows them greyed out.
  With the switch off the home is as it always was.

  A section's rows are tried too (since 0.1.24, `Datumo.Live.try_rows/4`):
  a row doesn't offer an action the decider would refuse for it, or that
  has nothing to do there. They're tried again when the view changes.
  """

  defmacro __using__(opts) do
    model = Keyword.fetch!(opts, :model)
    words = Keyword.take(opts, [:labels, :values])

    quote bind_quoted: [model: model, words: words] do
      @datumo_live_model model
      @datumo_live_words Datumo.Live.Words.from_options(words)

      @doc false
      def __datumo_live__, do: %{model: @datumo_live_model, words: @datumo_live_words}

      @impl true
      def mount(params, session, socket),
        do: Datumo.Live.Home.mount(__MODULE__, params, session, socket)

      @impl true
      def handle_params(params, uri, socket),
        do: Datumo.Live.Home.handle_params(__MODULE__, params, uri, socket)

      @impl true
      def handle_info(message, socket),
        do: Datumo.Live.Home.handle_info(__MODULE__, message, socket)

      defoverridable mount: 3, handle_params: 3, handle_info: 2

      @before_compile Datumo.Live.Home
    end
  end

  @doc false
  defmacro __before_compile__(env) do
    if Module.defines?(env.module, {:home, 2}) do
      IO.warn(
        "#{inspect(env.module)}.home/2 is retired (datumo_live 0.1.28): say the home in the " <>
          "app's config, `config :my_app, Datumo.Live.Home, homes: [actor: [views: [...], " <>
          "actions: [...]]]`",
        Macro.Env.stacktrace(env)
      )
    end

    :ok
  end

  @doc """
  What the app chose to show on `actor_name`'s home, or `nil` for the whole
  start: its config's `homes:` entry, else the actor's `home:` in the model
  (before Datumo 0.7.90). `%{views: [title], actions: [title]}`.
  """
  def chosen(model, actor_name) do
    homes = config(model)[:homes] || []

    case Keyword.fetch(homes, actor_name || :public) do
      {:ok, home} ->
        %{views: home[:views] || [], actions: home[:actions] || []}

      :error ->
        Enum.find_value(model.actors(), &(&1.name == actor_name && &1.home))
    end
  end

  @doc false
  def config(model) do
    case Application.get_application(model) do
      nil -> []
      app -> Application.get_env(app, __MODULE__, [])
    end
  end

  @doc """
  What `mix datumo.live.check` holds a chosen home to: `{problems,
  warnings}`. A config home names a declared actor (or `:public`) and only
  what that actor starts from; a `home:` in the model is retired.
  """
  def check(model) do
    m = model.__datumo_model__()
    names = [:public | Enum.map(m.actors, & &1.name)]

    problems =
      for {actor, home} <- config(model)[:homes] || [],
          problem <- home_problems(m, names, actor, home),
          do: "config #{inspect(__MODULE__)} homes: #{inspect(actor)} #{problem}"

    warnings =
      for a <- m.actors, a.home do
        "actor #{inspect(a.name)}: `home:` in the model is retired (Datumo 0.7.90); say it in " <>
          "config: config :my_app, #{inspect(__MODULE__)}, homes: [#{a.name}: " <>
          "[views: #{inspect(a.home.views)}, actions: #{inspect(a.home.actions)}]]"
      end

    {problems, warnings}
  end

  defp home_problems(m, names, actor, home) do
    cond do
      actor not in names ->
        ["isn't a declared actor"]

      not Keyword.keyword?(home) or Keyword.keys(home) -- [:views, :actions] != [] ->
        ["is `[views: [\"…\"], actions: [\"…\"]]`, not #{inspect(home)}"]

      true ->
        start = Datumo.Menu.start(m, actor)

        for {key, have} <- [views: start.views, actions: start.actions],
            title <- home[key] || [],
            title not in have,
            do: "#{inspect(title)} isn't one of its start's #{key} (Model.menu: #{inspect(have)})"
    end
  end

  alias Datumo.Live
  alias Datumo.Live.Page

  @doc false
  def mount(page, params, _session, socket) do
    %{model: model} = page.__datumo_live__()
    actor = socket.assigns[:actor]
    router = socket.router
    pages = Live.pages(router, model)
    menu = Live.home(router, model, actor, as: params["as"])
    chosen = if function_exported?(page, :home, 2), do: page.home(actor, menu), else: menu

    usable = fn title -> Map.has_key?(pages, title) and model.can?(title, actor) end
    views = chosen |> Map.get(:views, []) |> Enum.filter(usable)
    actions = chosen |> Map.get(:actions, []) |> Enum.filter(usable)

    sections =
      for title <- views do
        {chapter, slice} = Live.slice!(model, title)

        Map.merge(
          %{
            model: model,
            title: title,
            label: Live.label(slice),
            chapter: Live.chapter_label(model, chapter),
            path: pages[title],
            refusal: nil
          },
          Page.view_spec(model, title)
        )
      end

    datumo = %{
      model: model,
      title: if(length(menu.homes) > 1, do: {:home, menu.actor}, else: :home),
      label: Live.home_label(model),
      kind: :home,
      chapter: menu.label,
      actor: menu.actor,
      caller: actor,
      nav: Live.nav(router, model, actor),
      allowed?: true,
      forbidden: nil,
      sections: sections,
      nothing: Live.words(model, :home_empty, "Nothing here for you yet."),
      open: Live.words(model, :open, "Open"),
      offers:
        for title <- actions do
          {_, slice} = Live.slice!(model, title)
          %{title: title, label: Live.label(slice), path: pages[title], fields: []}
        end,
      here: pages[:home],
      words: Map.get(page.__datumo_live__(), :words)
    }

    connected? = Phoenix.LiveView.connected?(socket)

    if connected? do
      for s <- sections, do: model.watch(s.title, actor)
    end

    available = available(model, actor, actions, connected?)
    {:ok, Live.assign_datumo(socket, offer(datumo, available))}
  end

  # What the actor can do now, when the switch is on for it: kept up to date
  # once connected (the server's list, the homes' actions); worked out here
  # for the first render, so nothing comes and goes as the page connects.
  defp available(model, actor, actions, connected?) do
    cond do
      not Datumo.Available.on?(model, actor) ->
        nil

      connected? ->
        case model.watch_available(actor) do
          {:ok, list} -> list
          {:error, _} -> model.available(actor, only: actions)
        end

      true ->
        model.available(actor, only: actions)
    end
  end

  # The offers, as the list says: available or unknown stay; nothing to do
  # goes; refused goes, or into `refused` with `show_refused`. An offer the
  # list doesn't have (a home that chose it) stays.
  defp offer(datumo, nil), do: Map.merge(datumo, %{actions: datumo.offers, refused: []})

  defp offer(%{model: model} = datumo, list) do
    status = Map.new(list, &{&1.title, &1})
    show_refused? = Datumo.Available.config(model)[:show_refused] == true
    says = Live.words(model, :refused, "Not possible right now.")

    {actions, refused} =
      Enum.reduce(Enum.reverse(datumo.offers), {[], []}, fn offer, {actions, refused} ->
        case status[offer.title] do
          %{status: :nothing_to_do} ->
            {actions, refused}

          %{status: :refused} = entry when show_refused? ->
            {actions, [Map.put(offer, :says, entry.says || says) | refused]}

          %{status: :refused} ->
            {actions, refused}

          _ ->
            {[offer | actions], refused}
        end
      end)

    Map.merge(datumo, %{actions: actions, refused: refused})
  end

  @doc false
  def handle_params(_page, _params, uri, socket) do
    %URI{path: path, query: query} = URI.parse(uri)
    path = if query, do: path <> "?" <> query, else: path
    datumo = %{socket.assigns.datumo | here: path}

    datumo = %{
      datumo
      | sections:
          Enum.map(datumo.sections, &load(&1, socket.assigns[:actor], path, socket.router)),
        actions: Enum.map(datumo.actions, &Map.put(&1, :return_to, path)),
        offers: Enum.map(datumo.offers, &Map.put(&1, :return_to, path)),
        refused: Enum.map(datumo.refused, &Map.put(&1, :return_to, path))
    }

    {:noreply, Live.assign_datumo(socket, datumo)}
  end

  @doc false
  def handle_info(_page, {:datumo_view_changed, title}, socket) do
    datumo = socket.assigns.datumo

    sections =
      for s <- datumo.sections do
        if s.title == title,
          do: load(s, socket.assigns[:actor], datumo.here, socket.router),
          else: s
      end

    {:noreply, Live.assign_datumo(socket, %{datumo | sections: sections})}
  end

  def handle_info(_page, {:datumo_available, list}, socket),
    do: {:noreply, Live.assign_datumo(socket, offer(socket.assigns.datumo, list))}

  def handle_info(_page, _message, socket), do: {:noreply, socket}

  defp load(section, actor, here, router) do
    Page.load(section, %{}, actor, fn s ->
      if s.list?,
        do:
          Live.actions(s.model, s.title, s.view_fields, actor, Live.pages(router, s.model))
          |> Enum.map(&Map.put(&1, :return_to, here)),
        else: []
    end)
  end
end
