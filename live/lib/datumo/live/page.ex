defmodule Datumo.Live.Page do
  @moduledoc """
  A LiveView page over one slice of the model:

      use CoursesWeb, :live_view
      use Datumo.Live.Page, model: Courses.Model, slice: "Enroll student"

  It does the plumbing every such page repeats, through the model's entry
  point and nothing else, and leaves `render/1` (the layout, the look) to
  the page. Who is calling is `socket.assigns.actor`, set by the app's
  `on_mount` (`mix datumo.live.install` writes one); a page never decides
  access itself, it asks the model (`can?`) and the model still refuses.

  ## A state change

    * `@form`: the command's form (`as: "command"`), filled in from the
      URL's query (`/enroll-student?course_id=c1`); generated fields never.
    * `"validate"`: `Model.validate/2` as the person types; errors in the
      model's words in `@datumo.errors`.
    * `"submit"`: `Model.execute/3`. Done: `after_success/2`: a flash with
      the `:done` message, then to where `landing/2` says: by default a
      page that shows what the action did (`Datumo.Live.Landing`): the page
      the person came from (`?return_to=/…`, what a view's row actions and
      a home's actions add) when it shows the change, else the first page
      that does, else back where they came from, else the home. Never the
      form again. Refused: the refusal's message in `@datumo.refusal`, on
      the form. Invalid: the errors.

  ## A state view

    * `@datumo.view`: what the view returns for the URL's query
      (`Datumo.Transport.view_args/2`, as the web API reads it), with
      `@datumo.columns` (what a person reads: its fields but the ids),
      `@datumo.view_fields` (all of them, ids included), `@datumo.rows` (a list view) and `@datumo.actions`
      (the state changes its rows lead to, `Datumo.Live.actions/4`).
    * It watches the view (`Model.watch/2`) and reads it again when the
      events it reads are appended; no timers.

  ## What a page may override

    * `landing(events, socket)`: where to go after a state change went
      through, as a place in the model: `{:view, "Title", values}`,
      `:origin`, `:home`, or `{:path, "/…"}` (works, but
      `mix datumo.live.check` can't check it shows the change). See
      `Datumo.Live.Landing`.
    * `after_success(events, socket)`: everything after a state change went
      through (the flash, then `landing/2`). Prefer `landing/2`: an
      `after_success/2` of the page's own can't be checked.
    * `actions(datumo, socket)`: a view's actions (`[]` for none).

  They are leaves: write them in the page. `@datumo` also has `:model`,
  `:title`, `:label`, `:kind`, `:chapter`, `:nav` (`Datumo.Live.nav/3`),
  `:allowed?` (whether the actor may call the slice at all), `:fields`
  (a state change's, `Datumo.Live.fields/2`), `:caller` (who is calling,
  `socket.assigns.actor`) and `:here` (the page's path and query): what an
  app's shell needs to draw its own frame around the page, an account menu
  or the section it's in.
  """

  defmacro __using__(opts) do
    model = Keyword.fetch!(opts, :model)
    title = Keyword.fetch!(opts, :slice)

    quote bind_quoted: [model: model, title: title] do
      @datumo_live_model model
      @datumo_live_slice title

      @doc false
      def __datumo_live__, do: %{model: @datumo_live_model, slice: @datumo_live_slice}

      @impl true
      def mount(params, session, socket),
        do: Datumo.Live.Page.mount(__MODULE__, params, session, socket)

      @impl true
      def handle_params(params, uri, socket),
        do: Datumo.Live.Page.handle_params(__MODULE__, params, uri, socket)

      @impl true
      def handle_event(event, params, socket),
        do: Datumo.Live.Page.handle_event(__MODULE__, event, params, socket)

      @impl true
      def handle_info(message, socket),
        do: Datumo.Live.Page.handle_info(__MODULE__, message, socket)

      @doc false
      def landing(events, socket), do: Datumo.Live.Page.landing(events, socket)

      @doc false
      def after_success(events, socket),
        do: Datumo.Live.Page.after_success(events, socket)

      @doc false
      def actions(datumo, socket), do: Datumo.Live.Page.actions(datumo, socket)

      defoverridable mount: 3,
                     handle_params: 3,
                     handle_event: 3,
                     handle_info: 2,
                     landing: 2,
                     after_success: 2,
                     actions: 2
    end
  end

  import Phoenix.Component, only: [assign: 3, to_form: 2]

  alias Datumo.Live

  @doc false
  def mount(page, _params, _session, socket) do
    %{model: model, slice: title} = page.__datumo_live__()
    {chapter, slice} = Live.slice!(model, title)
    actor = socket.assigns[:actor]

    datumo = %{
      model: model,
      title: title,
      page: page,
      label: Live.label(slice),
      kind: slice.type,
      chapter: Live.chapter_label(model, chapter),
      caller: actor,
      nav: Live.nav(socket.router, model, actor),
      allowed?: model.can?(title, actor),
      forbidden: Live.message(model, title, :forbidden),
      refusal: nil,
      errors: %{}
    }

    datumo =
      case slice.type do
        :state_change ->
          Map.merge(datumo, %{
            fields: Live.fields(model, title),
            submit: submit_label(model, title, datumo.label)
          })

        :state_view ->
          Map.merge(datumo, view_spec(model, title))
      end

    socket = assign(socket, :datumo, datumo)

    socket =
      if slice.type == :state_view and datumo.allowed? and Phoenix.LiveView.connected?(socket) do
        case model.watch(title, actor) do
          :ok -> socket
          {:error, reason} -> assign(socket, :datumo, refused(datumo, reason))
        end
      else
        socket
      end

    {:ok, socket}
  end

  @doc """
  What a view's page (or a home's section) holds before it's read: the
  `:view`, `:rows`, `:view_fields`, `:columns`, `:actions`, `:empty` and `:list?` keys of
  `@datumo`.
  """
  def view_spec(model, title) do
    {_, slice} = Live.slice!(model, title)

    %{
      view: nil,
      rows: [],
      view_fields: Live.view_fields(model, title),
      columns: Live.columns(model, title),
      actions: [],
      empty: Live.message(model, title, :empty),
      list?: slice.read_model.returns != :one
    }
  end

  @doc """
  `datumo` (a view's `@datumo`) with the view read for `actor` and `params`
  (the URL's query), its columns and its rows' actions (`actions_fun`, given
  the read `datumo`). A refusal (`:forbidden`, `:store_unavailable`) goes in
  `:refusal`, in the model's words.
  """
  def load(datumo, params, actor, actions_fun) do
    %{model: model, title: title} = datumo
    {_, slice} = Live.slice!(model, title)
    params = Map.drop(params || %{}, ["_csrf_token", "return_to"])
    args = Datumo.Transport.view_args(slice, params)

    case model.read(title, args, actor) do
      {:error, reason} ->
        datumo |> refused(reason) |> Map.put(:args, params)

      view ->
        rows = if datumo.list?, do: List.wrap(view), else: []
        shown = if(datumo.list?, do: rows, else: view)
        view_fields = Live.view_fields(model, title, shown)
        columns = Live.columns(model, title, shown)

        datumo = %{
          datumo
          | view: view,
            rows: rows,
            view_fields: view_fields,
            columns: columns,
            refusal: nil
        }

        datumo = Map.put(datumo, :args, params)
        %{datumo | actions: actions_fun.(datumo)}
    end
  end

  @doc """
  A path the page may send the person back to after an action: one of this
  app's (`/…`, never `//host`), or nil.
  """
  def return_to(%{"return_to" => "/" <> rest = path}) when is_binary(rest) do
    if String.starts_with?(rest, ["/", "\\"]), do: nil, else: path
  end

  def return_to(_params), do: nil

  defp submit_label(model, title, label) do
    if Datumo.Vocabulary.message?(model, title, :submit),
      do: Live.message(model, title, :submit),
      else: label
  end

  @doc false
  def handle_params(page, params, uri, socket) do
    %URI{path: path, query: query} = URI.parse(uri)

    datumo =
      socket.assigns.datumo
      |> Map.put(:here, if(query, do: path <> "?" <> query, else: path))
      |> Map.put(:return_to, return_to(params))

    socket = assign(socket, :datumo, datumo)

    cond do
      not datumo.allowed? -> {:noreply, socket}
      datumo.kind == :state_change -> {:noreply, prefill(socket, params)}
      true -> {:noreply, read(page, socket, params)}
    end
  end

  # The form, filled in from the URL's query: only the fields a person fills.
  defp prefill(socket, params) do
    %{model: model, title: title, fields: fields} = socket.assigns.datumo
    names = MapSet.new(fields, &to_string(&1.name))
    given = Map.filter(params, fn {k, _} -> MapSet.member?(names, k) end)
    {:ok, changeset} = model.validate(title, given)

    socket
    |> assign(:datumo, Map.put(socket.assigns.datumo, :prefill, given))
    |> form(%{changeset | action: nil})
  end

  defp form(socket, changeset) do
    %{model: model, title: title} = datumo = socket.assigns.datumo

    socket
    |> assign(:form, to_form(changeset, as: "command"))
    |> assign(:datumo, %{datumo | errors: Live.errors(model, title, changeset)})
  end

  defp read(page, socket, params) do
    datumo =
      load(socket.assigns.datumo, params, socket.assigns[:actor], &page.actions(&1, socket))

    assign(socket, :datumo, datumo)
  end

  @doc false
  def refused(datumo, reason),
    do: %{datumo | refusal: Live.message(datumo.model, datumo.title, reason)}

  @doc false
  def handle_event(_page, "validate", %{"command" => params}, socket) do
    %{model: model, title: title} = socket.assigns.datumo
    {:ok, changeset} = model.validate(title, params)
    {:noreply, form(socket, changeset)}
  end

  def handle_event(page, "submit", %{"command" => params}, socket) do
    %{model: model, title: title} = datumo = socket.assigns.datumo

    case model.execute(title, params, socket.assigns[:actor]) do
      {:ok, events} ->
        datumo = datumo |> Map.merge(%{refusal: nil, errors: %{}}) |> Map.put(:submitted, params)
        page.after_success(events, assign(socket, :datumo, datumo))

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, form(socket, %{changeset | action: :validate})}

      {:error, reason} ->
        {:ok, changeset} = model.validate(title, params)

        {:noreply,
         socket
         |> form(%{changeset | action: nil})
         |> assign(:datumo, refused(socket.assigns.datumo, reason))}
    end
  end

  def handle_event(_page, event, _params, _socket),
    do: raise(ArgumentError, "a Datumo.Live.Page has no event #{inspect(event)}")

  @doc false
  def handle_info(page, {:datumo_view_changed, _view}, socket),
    do: {:noreply, read(page, socket, socket.assigns.datumo[:args] || %{})}

  def handle_info(_page, _message, socket), do: {:noreply, socket}

  @doc false
  def after_success(events, socket) do
    %{model: model, title: title} = datumo = socket.assigns.datumo
    socket = Phoenix.LiveView.put_flash(socket, :info, Live.message(model, title, :done))
    page = datumo[:page]
    target = if page, do: page.landing(events, socket), else: landing(events, socket)
    path = Datumo.Live.Landing.path(target, landing_context(events, socket))
    {:noreply, Phoenix.LiveView.push_navigate(socket, to: path)}
  end

  @doc false
  def landing(events, socket),
    do: Datumo.Live.Landing.derive(landing_context(events, socket))

  defp landing_context(events, socket) do
    datumo = socket.assigns.datumo

    Datumo.Live.Landing.context(
      datumo,
      socket.assigns[:actor],
      events,
      datumo[:submitted],
      Live.places(socket.router, datumo.model)
    )
  end

  @doc false
  def actions(%{list?: true} = datumo, socket),
    do:
      Live.actions(
        datumo.model,
        datumo.title,
        datumo.view_fields,
        socket.assigns[:actor],
        Live.pages(socket.router, datumo.model)
      )
      |> Enum.map(&Map.put(&1, :return_to, datumo[:here]))

  def actions(_datumo, _socket), do: []
end
