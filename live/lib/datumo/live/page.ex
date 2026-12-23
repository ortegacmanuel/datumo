defmodule Datumo.Live.Page do
  @moduledoc """
  A LiveView page over one slice of the model:

      use CoursesWeb, :live_view
      use Datumo.Live.Page, model: Courses.Model, slice: "Enroll student"

  or over one screen of it, its views and state changes together (`screen:
  "My courses"`, since datumo_live 0.1.25: see `Datumo.Live.Screen`).

  It does the plumbing every such page repeats, through the model's entry
  point and nothing else, and leaves `render/1` (the layout, the look) to
  the page. Who is calling is `socket.assigns.actor`, set by the app's
  `on_mount` (`mix datumo.live.install` writes one); a page never decides
  access itself, it asks the model (`can?`) and the model still refuses.

  ## A state change

    * `@form`: the command's form (`as: "command"`), filled in from the
      URL's query (`/enroll-student?course_id=c1`); generated fields never.
      An id filled in that way is `carried: true` in `@datumo.fields`
      (`Datumo.Live.carry/2`): the screen before chose it; the form keeps
      it hidden.
    * `"validate"`: `Model.validate/2` as the person types; errors in the
      model's words in `@datumo.errors`.
    * `"submit"`: the fields first: a form that isn't right says so on
      every field, also one it sent nothing for (a radio left unchosen).
      Then `Model.execute/3`. Done: `after_success/2`: a flash with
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

  ## A file

  A state change whose command carries a file it was given (a path, a
  fingerprint) declares the upload with the page:

      use Datumo.Live.Page, model: Namu.Model, slice: "Upload a document",
        uploads: [file: [accept: ~w(.pdf .jpg .png), max_file_size: 20_000_000,
                         fills: [:file, :fingerprint]]]

  Each upload is `Phoenix.LiveView.allow_upload/3` (one file; its options
  but `:fills`), set up on mount; the page draws it (`@uploads.file`, a
  `<.live_file_input>`, and a button that sends `"cancel-upload"` with
  `upload` and `ref` to drop the chosen file). `:fills` are the command's
  fields the file gives (by default the upload's name):

    * `"validate"`: a chosen file counts as given, so those fields don't
      say they're missing; what's wrong with the file itself (too large,
      not accepted) is in `@datumo.upload_errors[name]`, in the model's
      words (`message :too_large`, `:not_accepted`, `:too_many_files`)
      else Datumo's.
    * `"submit"`: when the rest of the form is right (else its errors,
      the file still chosen), the file goes to the page's
      `store(name, file, socket)` first (`file`: `%{path:, client_name:, client_type:}`, a temporary
      path), which keeps the bytes where the app keeps files and returns
      `{:ok, %{field => value}}`, the command's fields, or `{:error,
      reason}`, a refusal. No file: the fields are empty and say so, with
      the rest of the form's errors.

  `store/3` is a leaf like the others: write it in the page.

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
    * `store(name, file, socket)`: an upload's file, kept (see «A file»).

  They are leaves: write them in the page. `@datumo` also has `:model`,
  `:title`, `:label`, `:kind`, `:chapter`, `:nav` (`Datumo.Live.nav/3`),
  `:allowed?` (whether the actor may call the slice at all), `:fields`
  (a state change's, `Datumo.Live.fields/2`), `:caller` (who is calling,
  `socket.assigns.actor`) and `:here` (the page's path and query): what an
  app's shell needs to draw its own frame around the page, an account menu
  or the section it's in.
  """

  defmacro __using__(opts) do
    if Keyword.has_key?(opts, :screen) do
      quote do: use(Datumo.Live.Screen, unquote(opts))
    else
      slice_page(opts)
    end
  end

  defp slice_page(opts) do
    model = Keyword.fetch!(opts, :model)
    title = Keyword.fetch!(opts, :slice)
    uploads = Keyword.get(opts, :uploads, [])
    words = Keyword.take(opts, [:labels, :values])

    quote bind_quoted: [model: model, title: title, uploads: uploads, words: words] do
      @datumo_live_model model
      @datumo_live_slice title
      @datumo_live_uploads uploads
      @datumo_live_words Datumo.Live.Words.from_options(words)

      @doc false
      def __datumo_live__,
        do: %{
          model: @datumo_live_model,
          slice: @datumo_live_slice,
          uploads: @datumo_live_uploads,
          words: @datumo_live_words
        }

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

      @doc false
      def store(name, _file, _socket),
        do:
          raise(
            ArgumentError,
            "#{inspect(__MODULE__)} declares the upload #{inspect(name)} but has no store/3"
          )

      defoverridable mount: 3,
                     handle_params: 3,
                     handle_event: 3,
                     handle_info: 2,
                     landing: 2,
                     after_success: 2,
                     actions: 2,
                     store: 3
    end
  end

  import Phoenix.Component, only: [assign: 3, to_form: 2]

  require Logger

  alias Datumo.Live

  @upload_words [
    too_large: "The file is too large.",
    not_accepted: "That kind of file isn't accepted here.",
    too_many_files: "Choose one file.",
    external_client_failure: "The file couldn't be read. Try another one."
  ]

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
      errors: %{},
      words: Map.get(page.__datumo_live__(), :words)
    }

    uploads = Map.get(page.__datumo_live__(), :uploads, [])

    datumo =
      case slice.type do
        :state_change ->
          Map.merge(datumo, %{
            fields: Live.fields(model, title),
            submit: submit_label(model, title, datumo.label),
            uploads: Map.new(uploads, fn {name, opts} -> {name, fills(name, opts)} end),
            upload_errors: %{}
          })

        :state_view ->
          Map.merge(datumo, view_spec(model, title))
      end

    socket = Live.assign_datumo(socket, datumo)

    socket =
      if slice.type == :state_change,
        do: Enum.reduce(uploads, socket, &allow_upload/2),
        else: socket

    socket =
      if slice.type == :state_view and datumo.allowed? and Phoenix.LiveView.connected?(socket) do
        case model.watch(title, actor) do
          :ok -> socket
          {:error, reason} -> Live.assign_datumo(socket, refused(datumo, reason))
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
        actions = Live.try_rows(model, actor, actions_fun.(datumo), rows)
        %{datumo | actions: actions}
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
    if Live.message?(model, title, :submit),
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

    socket = Live.assign_datumo(socket, datumo)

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

    datumo = %{socket.assigns.datumo | fields: Live.carry(fields, given)}

    socket
    |> Live.assign_datumo(Map.put(datumo, :prefill, given))
    |> form(%{changeset | action: nil})
  end

  defp form(socket, changeset) do
    %{model: model, title: title} = datumo = socket.assigns.datumo

    socket
    |> assign(:form, to_form(changeset, as: "command"))
    |> Live.assign_datumo(%{datumo | errors: Live.errors(model, title, changeset)})
  end

  defp read(page, socket, params) do
    datumo =
      load(socket.assigns.datumo, params, socket.assigns[:actor], &page.actions(&1, socket))

    Live.assign_datumo(socket, datumo)
  end

  @doc false
  def refused(datumo, reason),
    do: %{datumo | refusal: Live.message(datumo.model, datumo.title, reason)}

  @doc false
  def handle_event(_page, "validate", %{"command" => params}, socket) do
    %{model: model, title: title} = socket.assigns.datumo
    {:ok, changeset} = model.validate(title, chosen(params, socket))
    {:noreply, socket |> form(changeset) |> upload_errors()}
  end

  # The fields first: a form that isn't right yet says so on every field it
  # lacks (a radio left unchosen sends nothing), keeps a file chosen and
  # nothing is kept; then the file, then the command.
  def handle_event(page, "submit", %{"command" => params}, socket) do
    %{model: model, title: title} = socket.assigns.datumo

    case model.validate(title, chosen(params, socket, "")) do
      {:ok, %{valid?: false} = changeset} ->
        {:noreply, socket |> form(submitted(%{changeset | action: :validate})) |> upload_errors()}

      _ ->
        case store(page, socket) do
          {:ok, given} -> execute(page, Map.merge(params, given), socket)
          {:error, reason} -> {:noreply, refuse(socket, params, reason)}
        end
    end
  end

  def handle_event(_page, "cancel-upload", %{"upload" => name, "ref" => ref}, socket) do
    case Enum.find(Map.keys(socket.assigns.datumo[:uploads] || %{}), &(to_string(&1) == name)) do
      nil ->
        {:noreply, socket}

      upload ->
        {:noreply, socket |> Phoenix.LiveView.cancel_upload(upload, ref) |> upload_errors()}
    end
  end

  def handle_event(_page, event, _params, _socket),
    do: raise(ArgumentError, "a Datumo.Live.Page has no event #{inspect(event)}")

  defp execute(page, params, socket) do
    %{model: model, title: title} = datumo = socket.assigns.datumo

    case model.execute(title, params, socket.assigns[:actor]) do
      {:ok, events} ->
        datumo = datumo |> Map.merge(%{refusal: nil, errors: %{}}) |> Map.put(:submitted, params)
        page.after_success(events, Live.assign_datumo(socket, datumo))

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, form(socket, submitted(%{changeset | action: :validate}))}

      {:error, reason} ->
        {:noreply, refuse(socket, params, reason)}
    end
  end

  # Submitted: every field counts as given, so one the form sent nothing for
  # (a radio or a checkbox left unchosen) says it's missing, as the rest do.
  defp submitted(%Ecto.Changeset{types: types, params: params} = changeset) do
    params = params || %{}

    missing =
      for {field, _} <- types,
          not Map.has_key?(params, to_string(field)),
          into: %{},
          do: {to_string(field), ""}

    %{changeset | params: Map.merge(missing, params)}
  end

  defp refuse(socket, params, reason) do
    %{model: model, title: title} = socket.assigns.datumo
    {:ok, changeset} = model.validate(title, params)

    socket
    |> form(%{changeset | action: nil})
    |> Live.assign_datumo(refused(socket.assigns.datumo, reason))
  end

  ## Uploads

  defp fills(name, opts), do: Keyword.get(opts, :fills, [name])

  defp allow_upload({name, opts}, socket) do
    opts = opts |> Keyword.drop([:fills]) |> Keyword.put(:max_entries, 1)
    Phoenix.LiveView.allow_upload(socket, name, opts)
  end

  # While choosing: a file chosen gives its fields (so they don't say
  # they're missing); the command gets their real values on submit. No file:
  # while choosing, the fields aren't there (not missing yet); on submit,
  # `missing` (empty), so they say they're missing with the rest.
  defp chosen(params, socket, missing \\ nil) do
    uploads = socket.assigns.datumo[:uploads] || %{}

    Enum.reduce(uploads, params, fn {name, fills}, params ->
      cond do
        Enum.any?(entries(socket, name), & &1.valid?) ->
          Map.merge(params, Map.new(fills, &{to_string(&1), "chosen"}))

        missing ->
          Map.merge(params, Map.new(fills, &{to_string(&1), missing}))

        true ->
          params
      end
    end)
  end

  defp entries(socket, name) do
    case socket.assigns[:uploads] do
      %{^name => conf} -> conf.entries
      _ -> []
    end
  end

  defp upload_errors(socket) do
    %{model: model, title: title} = datumo = socket.assigns.datumo

    errors =
      for {name, _} <- datumo[:uploads] || %{},
          conf = socket.assigns[:uploads][name],
          conf != nil,
          into: %{} do
        reasons =
          Phoenix.Component.upload_errors(conf) ++
            Enum.flat_map(conf.entries, &Phoenix.Component.upload_errors(conf, &1))

        {name, reasons |> Enum.uniq() |> Enum.map(&upload_word(model, title, &1))}
      end

    Live.assign_datumo(socket, Map.put(datumo, :upload_errors, errors))
  end

  @doc false
  def upload_word(model, title, reason) do
    if Live.message?(model, title, reason),
      do: Live.message(model, title, reason),
      else: @upload_words[reason] || Live.message(model, title, reason)
  end

  # Each upload's file kept by the page's store/3: its fields, or a refusal.
  # No file: its fields empty, so the command says they're missing.
  defp store(page, socket) do
    uploads = socket.assigns.datumo[:uploads] || %{}

    Enum.reduce_while(uploads, {:ok, %{}}, fn {name, fills}, {:ok, acc} ->
      case store_one(page, socket, name, fills) do
        {:ok, given} -> {:cont, {:ok, Map.merge(acc, given)}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp store_one(page, socket, name, fills) do
    case Phoenix.LiveView.uploaded_entries(socket, name) do
      {[entry | _], _} ->
        result =
          Phoenix.LiveView.consume_uploaded_entry(socket, entry, fn %{path: path} ->
            file = %{path: path, client_name: entry.client_name, client_type: entry.client_type}
            {:ok, page.store(name, file, socket)}
          end)

        case result do
          {:ok, given} when is_map(given) ->
            {:ok, Map.new(given, fn {k, v} -> {to_string(k), v} end)}

          {:error, reason} ->
            {:error, reason}
        end

      _ ->
        {:ok, Map.new(fills, &{to_string(&1), ""})}
    end
  rescue
    error ->
      Logger.error(
        "#{inspect(page)} couldn't keep the file #{inspect(name)}: " <> Exception.message(error)
      )

      {:error, :store_unavailable}
  end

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
