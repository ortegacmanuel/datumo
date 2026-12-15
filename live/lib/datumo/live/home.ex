defmodule Datumo.Live.Home do
  @moduledoc """
  The page an actor starts from: the state of the world as that actor sees
  it, and the choices it opens. Like the page of a choose-your-own-adventure
  book: you read where things stand, you choose, and you come back to it
  changed.

      use CoursesWeb, :live_view
      use Datumo.Live.Home, model: Courses.Model

  `@datumo.sections` are its views, each read for the actor and kept up to
  date (`Model.watch`), each with the actions its rows lead to (back here
  after); `@datumo.actions` the state changes that aren't about a row
  ("Open course"). Nobody signed in: the `:public` slices, the app's
  landing.

  ## What's on it

  By default, `Datumo.Live.home/3`. A home says its own with `home/2`, a
  leaf: given the actor and the default, the views and actions to show, in
  order:

      def home(%{role: :admin}, _default),
        do: %{views: ["Courses at a glance"], actions: ["Open course"]}

      def home(_actor, default), do: default

  What it names still has to be a page the actor may use (`can?`): the
  model decides access, the home only chooses.
  """

  defmacro __using__(opts) do
    model = Keyword.fetch!(opts, :model)

    quote bind_quoted: [model: model] do
      @datumo_live_model model

      @doc false
      def __datumo_live__, do: %{model: @datumo_live_model}

      @doc "What's on this home for `actor`. See `Datumo.Live.Home`."
      def home(_actor, default), do: default

      @impl true
      def mount(params, session, socket),
        do: Datumo.Live.Home.mount(__MODULE__, params, session, socket)

      @impl true
      def handle_params(params, uri, socket),
        do: Datumo.Live.Home.handle_params(__MODULE__, params, uri, socket)

      @impl true
      def handle_info(message, socket),
        do: Datumo.Live.Home.handle_info(__MODULE__, message, socket)

      defoverridable home: 2, mount: 3, handle_params: 3, handle_info: 2
    end
  end

  import Phoenix.Component, only: [assign: 3]

  alias Datumo.Live
  alias Datumo.Live.Page

  @doc false
  def mount(page, _params, _session, socket) do
    %{model: model} = page.__datumo_live__()
    actor = socket.assigns[:actor]
    router = socket.router
    pages = Live.pages(router, model)
    chosen = page.home(actor, Live.home(router, model, actor))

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
      title: :home,
      label: Live.home_label(model),
      kind: :home,
      chapter: nil,
      nav: Live.nav(router, model, actor),
      allowed?: true,
      forbidden: nil,
      sections: sections,
      nothing: Live.words(model, :home_empty, "Nothing here for you yet."),
      open: Live.words(model, :open, "Open"),
      actions:
        for title <- actions do
          {_, slice} = Live.slice!(model, title)
          %{title: title, label: Live.label(slice), path: pages[title], fields: []}
        end,
      here: pages[:home]
    }

    if Phoenix.LiveView.connected?(socket) do
      for s <- sections, do: model.watch(s.title, actor)
    end

    {:ok, assign(socket, :datumo, datumo)}
  end

  @doc false
  def handle_params(_page, _params, uri, socket) do
    %URI{path: path} = URI.parse(uri)
    datumo = %{socket.assigns.datumo | here: path}

    datumo = %{
      datumo
      | sections: Enum.map(datumo.sections, &load(&1, socket.assigns[:actor], path)),
        actions: Enum.map(datumo.actions, &Map.put(&1, :return_to, path))
    }

    {:noreply, assign(socket, :datumo, datumo)}
  end

  @doc false
  def handle_info(_page, {:datumo_view_changed, title}, socket) do
    datumo = socket.assigns.datumo

    sections =
      for s <- datumo.sections do
        if s.title == title, do: load(s, socket.assigns[:actor], datumo.here), else: s
      end

    {:noreply, assign(socket, :datumo, %{datumo | sections: sections})}
  end

  def handle_info(_page, _message, socket), do: {:noreply, socket}

  defp load(section, actor, here) do
    Page.load(section, %{}, actor, fn s ->
      if s.list?,
        do:
          Live.actions(s.model, s.title, s.columns, actor)
          |> Enum.map(&Map.put(&1, :return_to, here)),
        else: []
    end)
  end
end
