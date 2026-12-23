defmodule Datumo.Live.Screen do
  @moduledoc """
  A page over one screen of the model (`screen "…"` on its slices, since
  datumo_live 0.1.25): every view on it and every state change on it,
  together, as the person sees them.

      use CoursesWeb, :live_view
      use Datumo.Live.Page, model: Courses.Model, screen: "My courses"

  A screen is the page a person sees, not a channel: every served slice is
  still on the API, MCP and the CLI whatever its screen.

  ## What it holds

    * `@datumo.sections`: each view on the screen the actor may read, read
      for the URL's query as a view's page reads it (`Datumo.Live.Page`):
      `:title`, `:label`, `:rows`, `:view`, `:columns`, `:actions`, …
      A row's action is offered when its state change is on this screen
      (`in_place: true`) or is a form on its own screen (a link there);
      one offered only on another screen's rows is that screen's. An
      in-place one: sends `"act"` (`phx-value-slice`, `phx-value-row`:
      `Datumo.Live.Screen.row/2`) instead of going to another page.
    * `@datumo.page_actions`: the state changes the views lead to through
      their arguments alone (`Datumo.Live.subject_actions/4`), once for the
      page, filled from the URL's query.
    * `@datumo.forms`: each state change on the screen that no view on it
      leads to, as a form (`:title`, `:label`, `:fields`, `:form`,
      `:errors`, `:refusal`, `:submit`), filled in from the URL's query.
      An id it was handed is `carried: true` (`Datumo.Live.carry/2`): kept
      in the form, hidden, not typed.
    * `@datumo.open`: a form opened in place from a row (see «In place»),
      the same keys as a form, or nil.

  ## In place

  `"act"` with a state change and a row's values: when the row gives every
  field the person would fill (the ids carried, the rest generated:
  «Leave course» on a row of «My courses»), it runs at once; otherwise its
  form opens on the page (`@datumo.open`), prefilled with the row's ids.
  `"close"` closes it. A form sends `"validate"` and `"submit"` with a
  hidden `slice` (its title) beside the `command` fields.

  After a state change went through: the `:done` flash, and the landing the
  model derives (`Datumo.Live.Landing`) with the page the person came from
  as the origin (`?return_to=/…`), else this page. When
  that is this page, it stays and reads its views again; otherwise it goes
  there. Refused: the refusal's message on the form (or in the flash for a
  state change run at once).

  A state change that takes a file keeps its own page (`slice:`, `uploads:`).
  """

  import Phoenix.Component, only: [to_form: 2]

  alias Datumo.Live
  alias Datumo.Live.Page

  defmacro __using__(opts) do
    model = Keyword.fetch!(opts, :model)
    screen = Keyword.fetch!(opts, :screen)
    words = Keyword.take(opts, [:labels, :values])

    quote bind_quoted: [model: model, screen: screen, words: words] do
      @datumo_live_model model
      @datumo_live_screen screen
      @datumo_live_words Datumo.Live.Words.from_options(words)

      @doc false
      def __datumo_live__,
        do: %{model: @datumo_live_model, screen: @datumo_live_screen, words: @datumo_live_words}

      @impl true
      def mount(params, session, socket),
        do: Datumo.Live.Screen.mount(__MODULE__, params, session, socket)

      @impl true
      def handle_params(params, uri, socket),
        do: Datumo.Live.Screen.handle_params(__MODULE__, params, uri, socket)

      @impl true
      def handle_event(event, params, socket),
        do: Datumo.Live.Screen.handle_event(__MODULE__, event, params, socket)

      @impl true
      def handle_info(message, socket),
        do: Datumo.Live.Screen.handle_info(__MODULE__, message, socket)

      defoverridable mount: 3, handle_params: 3, handle_event: 3, handle_info: 2
    end
  end

  @doc "A row's values for `phx-value-row`: what `\"act\"` reads back."
  def row(action, row) do
    for f <- action.fields, (v = Live.value(row, f)) != nil, into: %{}, do: {to_string(f), v}
  end

  @doc "`row/2`, encoded for `phx-value-row`."
  def encode(action, row), do: action |> row(row) |> URI.encode_query()

  @doc false
  def mount(page, _params, _session, socket) do
    %{model: model, screen: name} = page.__datumo_live__()
    screen = Live.screen!(model, name)
    actor = socket.assigns[:actor]
    commands = Enum.map(screen.commands, & &1.title)

    views = for v <- screen.views, model.can?(v, actor), do: v
    led = led(model, screen)

    sections =
      for title <- views do
        {chapter, slice} = Live.slice!(model, title)

        Map.merge(
          %{
            model: model,
            title: title,
            label: Live.label(slice),
            chapter: Live.chapter_label(model, chapter),
            refusal: nil
          },
          Page.view_spec(model, title)
        )
      end

    forms =
      for title <- commands,
          title not in led,
          model.can?(title, actor),
          do: form_spec(model, title)

    chapter = hd(screen.steps).chapter

    datumo = %{
      model: model,
      title: {:screen, name},
      screen: name,
      commands: commands,
      formed: formed(model),
      label: name,
      kind: :screen,
      chapter: Live.chapter_label(model, chapter),
      caller: actor,
      nav: Live.nav(socket.router, model, actor),
      allowed?: sections != [] or forms != [] or Enum.any?(commands, &model.can?(&1, actor)),
      forbidden: Live.message(model, hd(commands ++ screen.views), :forbidden),
      refusal: nil,
      errors: %{},
      sections: sections,
      forms: forms,
      page_actions: [],
      open: nil,
      here: nil,
      return_to: nil,
      args: %{},
      words: Map.get(page.__datumo_live__(), :words)
    }

    if Phoenix.LiveView.connected?(socket) do
      for s <- sections, do: model.watch(s.title, actor)
    end

    {:ok, Live.assign_datumo(socket, datumo)}
  end

  # The state changes the screen's views lead to: offered on them, not as forms.
  defp led(model, screen) do
    for %{view: v, command: c} <- Datumo.Loop.leads_to(model.__datumo_model__()),
        v in screen.views,
        c in Enum.map(screen.commands, & &1.title),
        do: c
  end

  # The state changes some screen shows as a form: where another screen's
  # link may go. One offered on its screen's rows only is that screen's.
  defp formed(model) do
    for s <- Datumo.Model.screens(model.__datumo_model__()),
        %{title: c} <- s.commands,
        c not in led(model, s),
        into: MapSet.new(),
        do: c
  end

  # An action this screen offers: run here, or a link to a screen whose form it is.
  defp offered(actions, datumo) do
    for a <- actions,
        a.title in datumo.commands or MapSet.member?(datumo.formed, a.title) do
      a
      |> Map.put(:in_place, a.title in datumo.commands)
      |> Map.put(:return_to, datumo.here)
    end
  end

  defp form_spec(model, title) do
    {_, slice} = Live.slice!(model, title)
    {:ok, changeset} = model.validate(title, %{})

    %{
      title: title,
      label: Live.label(slice),
      fields: Live.fields(model, title),
      submit: submit_label(model, title, Live.label(slice)),
      form: to_form(%{changeset | action: nil}, as: "command", id: "form-" <> Live.slug(title)),
      errors: %{},
      refusal: nil
    }
  end

  defp submit_label(model, title, label) do
    if Live.message?(model, title, :submit),
      do: Live.message(model, title, :submit),
      else: label
  end

  @doc false
  def handle_params(_page, params, uri, socket) do
    %URI{path: path, query: query} = URI.parse(uri)
    here = if query, do: path <> "?" <> query, else: path
    args = Map.drop(params, ["_csrf_token", "return_to"])
    datumo = %{socket.assigns.datumo | here: here, args: args, return_to: Page.return_to(params)}

    datumo =
      if datumo.allowed? do
        forms = Enum.map(datumo.forms, &prefill(datumo.model, &1, args))
        read(%{datumo | forms: forms}, socket)
      else
        datumo
      end

    {:noreply, Live.assign_datumo(socket, datumo)}
  end

  # A form filled in from `given`: only the fields a person fills; the ids
  # it was handed are carried.
  defp prefill(model, form, given) do
    names = MapSet.new(form.fields, &to_string(&1.name))
    given = Map.filter(given, fn {k, _} -> MapSet.member?(names, k) end)
    {:ok, changeset} = model.validate(form.title, given)

    %{
      form
      | fields: Live.carry(form.fields, given),
        form:
          to_form(%{changeset | action: nil}, as: "command", id: "form-" <> Live.slug(form.title))
    }
  end

  defp read(datumo, socket) do
    sections = Enum.map(datumo.sections, &load(&1, datumo, socket))
    %{datumo | sections: sections, page_actions: page_actions(datumo, socket)}
  end

  defp load(section, datumo, socket) do
    actor = socket.assigns[:actor]
    pages = Live.pages(socket.router, datumo.model)

    Page.load(section, datumo.args, actor, fn s ->
      if s.list? do
        s.model |> Live.actions(s.title, s.view_fields, actor, pages) |> offered(datumo)
      else
        []
      end
    end)
  end

  # The views' own actions, once for the page, when the URL gives their ids.
  defp page_actions(datumo, socket) do
    pages = Live.pages(socket.router, datumo.model)

    datumo.sections
    |> Enum.flat_map(&Live.subject_actions(datumo.model, &1.title, socket.assigns[:actor], pages))
    |> Enum.uniq_by(& &1.title)
    |> Enum.filter(fn a ->
      Enum.all?(a.fields, &(datumo.args[to_string(&1)] not in [nil, ""]))
    end)
    |> offered(datumo)
  end

  @doc false
  def handle_event(_page, "act", %{"slice" => title} = params, socket) do
    %{model: model} = datumo = socket.assigns.datumo

    unless title in datumo.commands,
      do: raise(ArgumentError, "#{inspect(title)} isn't on this screen")

    values = URI.decode_query(params["row"] || "")
    fields = Live.fields(model, title)
    typed = for f <- fields, not Map.has_key?(values, to_string(f.name)), do: f

    if typed == [] do
      case model.execute(title, values, socket.assigns[:actor]) do
        {:ok, events} ->
          done(socket, title, events, values)

        {:error, %Ecto.Changeset{}} ->
          {:noreply, open(socket, title, values)}

        {:error, reason} ->
          {:noreply,
           Phoenix.LiveView.put_flash(socket, :error, Live.message(model, title, reason))}
      end
    else
      {:noreply, open(socket, title, values)}
    end
  end

  def handle_event(_page, "close", _params, socket),
    do: {:noreply, update(socket, &%{&1 | open: nil})}

  def handle_event(_page, "validate", %{"slice" => title, "command" => params}, socket) do
    model = socket.assigns.datumo.model
    {:ok, changeset} = model.validate(title, params)
    {:noreply, put_form(socket, title, &with_changeset(&1, model, changeset))}
  end

  def handle_event(_page, "submit", %{"slice" => title, "command" => params}, socket) do
    model = socket.assigns.datumo.model

    case model.validate(title, params) do
      {:ok, %{valid?: false} = changeset} ->
        {:noreply,
         put_form(socket, title, &with_changeset(&1, model, %{changeset | action: :validate}))}

      _ ->
        case model.execute(title, params, socket.assigns[:actor]) do
          {:ok, events} ->
            done(socket, title, events, params)

          {:error, %Ecto.Changeset{} = changeset} ->
            {:noreply,
             put_form(socket, title, &with_changeset(&1, model, %{changeset | action: :validate}))}

          {:error, reason} ->
            {:noreply,
             put_form(socket, title, &%{&1 | refusal: Live.message(model, title, reason)})}
        end
    end
  end

  def handle_event(_page, event, _params, _socket),
    do: raise(ArgumentError, "a Datumo.Live screen page has no event #{inspect(event)}")

  # A form opened in place, filled in with a row's values.
  defp open(socket, title, values) do
    model = socket.assigns.datumo.model
    form = prefill(model, form_spec(model, title), values)
    update(socket, &%{&1 | open: form})
  end

  defp with_changeset(form, model, changeset) do
    %{
      form
      | form: to_form(changeset, as: "command", id: "form-" <> Live.slug(form.title)),
        errors: Live.errors(model, form.title, changeset)
    }
  end

  # The form `title`: the one open in place, else the screen's own.
  defp put_form(socket, title, fun) do
    update(socket, fn datumo ->
      case datumo.open do
        %{title: ^title} = open ->
          %{datumo | open: fun.(open)}

        _ ->
          %{
            datumo
            | forms: Enum.map(datumo.forms, &if(&1.title == title, do: fun.(&1), else: &1))
          }
      end
    end)
  end

  defp update(socket, fun), do: Live.assign_datumo(socket, fun.(socket.assigns.datumo))

  # Went through: the flash, then where the model lands, staying when that's here.
  defp done(socket, title, events, params) do
    %{model: model} = datumo = socket.assigns.datumo
    socket = Phoenix.LiveView.put_flash(socket, :info, Live.message(model, title, :done))

    ctx =
      Datumo.Live.Landing.context(
        %{model: model, title: title, return_to: datumo.return_to || datumo.here},
        socket.assigns[:actor],
        events,
        params,
        Live.places(socket.router, model)
      )

    path = Datumo.Live.Landing.path(Datumo.Live.Landing.derive(ctx), ctx)

    if URI.parse(path).path == URI.parse(datumo.here).path do
      forms = for f <- datumo.forms, do: prefill(model, form_spec(model, f.title), datumo.args)
      datumo = %{datumo | open: nil, forms: forms}
      {:noreply, Live.assign_datumo(socket, read(datumo, socket))}
    else
      {:noreply, Phoenix.LiveView.push_navigate(socket, to: path)}
    end
  end

  @doc false
  def handle_info(_page, {:datumo_view_changed, title}, socket) do
    datumo = socket.assigns.datumo

    sections =
      for s <- datumo.sections do
        if s.title == title, do: load(s, datumo, socket), else: s
      end

    {:noreply, Live.assign_datumo(socket, %{datumo | sections: sections})}
  end

  def handle_info(_page, _message, socket), do: {:noreply, socket}
end
