defmodule Datumo.Live do
  @moduledoc """
  LiveView pages for a Datumo model. What follows mechanically from
  `model.ex` is worked out here, at runtime, so a change to the model
  reaches the pages with no edit: a command's fields, their labels and
  input types, a view's columns and rows, the words of a refusal, who may
  see which action, and the navigation by chapter.

  How it looks is the app's: `mix datumo.live.install` writes the design
  system into the app (Tailwind tokens in `app.css`, the `UI` component
  module, the `ModelComponents` that render what this module works out),
  and each page is a thin LiveView the app owns
  (`mix datumo.live.gen.page`). Nothing here renders HTML.

  ## A page

      defmodule CoursesWeb.Pages.EnrollStudent do
        use CoursesWeb, :live_view
        use Datumo.Live.Page, model: Courses.Model, slice: "Enroll student"
        import CoursesWeb.ModelComponents

        @impl true
        def render(assigns) do
          ~H\"\"\"
          <.shell flash={@flash} datumo={@datumo}>
            <.command_form datumo={@datumo} form={@form} />
          </.shell>
          \"\"\"
        end
      end

  See `Datumo.Live.Page` for what a page does and what it may override.

  ## The words

  Every word on a page comes from the model (`Datumo.Vocabulary`): a slice's
  `label` (the chapter's too), a field's label and its values' labels, a
  refusal's message. Besides the slices' own refusals, a page says:

    * `:done`: after a state change went through (default "Done").
    * `:empty`: a view with nothing in it (default "Empty").
    * `:yes`, `:no`: a boolean in a table.
    * `:submit`: the button of a form, when the slice says no other
      (default the slice's label).
    * `:home`: the home's name (default "Home"); `:home_empty`, a home
      with nothing for the actor; `:open`, the link from a home's section
      to its page.

  Say them in the app's config: `config :datumo_live, words: [done:
  "Hecho."]` (the model's old `vocabulary` still comes first while it
  has one). The entry point's errors (`:forbidden`, `:store_unavailable`,
  …) are Datumo's: `config :datumo, words: [...]` says them for every
  transport, pages included.
  """

  alias Datumo.Model
  alias Datumo.Model.Slice
  alias Datumo.Vocabulary

  @doc "A page's path for a slice's title: `\"Enroll student\"` → `\"/enroll-student\"`."
  def path(title) do
    "/" <>
      (title
       |> String.split("/")
       |> Enum.map_join("/", &slug/1))
  end

  @doc false
  def slug(text) do
    text
    |> String.normalize(:nfd)
    |> String.replace(~r/[^A-Za-z0-9\s-]/u, "")
    |> String.downcase()
    |> String.trim()
    |> String.replace(~r/[\s-]+/, "-")
  end

  @doc "The live slice named `title` of the model module, with its chapter's name."
  def slice!(model, title) do
    case Enum.find(Model.slices(model.__datumo_model__()), fn {_, s} -> s.name == title end) do
      {chapter, %Slice{} = slice} -> {chapter, slice}
      nil -> raise ArgumentError, "#{inspect(model)} has no live slice #{inspect(title)}"
    end
  end

  @doc "What a person reads for a slice: its `label`, else its name."
  def label(%Slice{label: label}) when is_binary(label), do: label
  def label(%Slice{name: name}), do: name |> String.split("/") |> List.last()

  @doc "What a person reads for a chapter."
  def chapter_label(model, name) do
    case Enum.find(model.__datumo_model__().chapters, &(&1.name == name)) do
      %{label: label} when is_binary(label) -> label
      _ -> name
    end
  end

  @doc """
  The words for `reason` on a page: the slice's own (a scenario's `says:`,
  or the model's old `vocabulary`), else the app's screen words
  (`config :datumo_live, words: [done: "Saved.", empty: "Nothing yet."]`,
  since 0.1.27), else Datumo's (`Datumo.Vocabulary.message/3`, which
  reads `config :datumo, words:` for the entry point's errors).

  The screen's own words go in that config: `:done`, `:empty`, `:yes`,
  `:no`, `:submit`, an upload's `:too_large`, `:not_accepted`, `:too_many_files`, and the home's and
  areas' `:home_empty`, `:open`, `:refused`, `:error`, `:area_sign_in`,
  `:area_elsewhere`.
  """
  def message(model, title, reason) do
    if Vocabulary.message?(model, title, reason),
      do: Vocabulary.message(model, title, reason),
      else: screen_word(reason) || Vocabulary.message(model, title, reason)
  end

  @doc "Whether the slice, the model or the app's screen words say `reason`."
  def message?(model, title, reason),
    do: Vocabulary.message?(model, title, reason) or screen_word(reason) != nil

  defp screen_word(reason) when is_atom(reason),
    do: :datumo_live |> Application.get_env(:words, []) |> Keyword.get(reason)

  defp screen_word(_reason), do: nil

  @doc """
  `@datumo` assigned with the page's own words on it (`Datumo.Live.Words`,
  since 0.1.27): what `Datumo.Live.Page` and `Datumo.Live.Screen` assign.
  """
  def assign_datumo(socket, datumo),
    do: Phoenix.Component.assign(socket, :datumo, Datumo.Live.Words.apply(datumo, datumo[:words]))

  ## A state change's form

  @doc """
  The fields a person fills in for the state change `title`: every field of
  its command but the `generated:` ones, in the command's order, each
  `%{name:, label:, type:, input:, options:, required:, carried:}`. `input` is the
  HTML input type (`"text"`, `"number"`, `"checkbox"`, `"date"`,
  `"datetime-local"`, `"time"`, `"select"`, `"textarea"`); `options` a
  select's `[{text, value}]`. `carried` is false here; a page sets it on an
  id it was handed (`carry/2`).
  """
  def fields(model, title) do
    {_, slice} = slice!(model, title)
    command = slice.command
    module = command.module
    Code.ensure_loaded(module)

    generated = exported(module, :__datumo_generated__) || command.generated || []
    optional = exported(module, :__datumo_optional__) || command.optional || []

    for {name, type} <- command_fields(command), name not in generated do
      options = for {v, text} <- Vocabulary.values(model, title, name), do: {text, to_string(v)}

      %{
        name: name,
        label: Vocabulary.label(model, title, name),
        type: type,
        input: if(options != [], do: "select", else: input(type)),
        options: options,
        required: name not in optional,
        carried: false
      }
    end
  end

  defp command_fields(%{fields: fields}) when is_list(fields), do: fields

  defp command_fields(%{module: module}) do
    for f <- module.__schema__(:fields), do: {f, module.__schema__(:type, f)}
  end

  defp exported(module, fun) do
    if function_exported?(module, fun, 0), do: apply(module, fun, [])
  end

  defp input(:integer), do: "number"
  defp input(:float), do: "number"
  defp input(:decimal), do: "number"
  defp input(:boolean), do: "checkbox"
  defp input(:date), do: "date"
  defp input(:time), do: "time"
  defp input(:utc_datetime), do: "datetime-local"
  defp input(:naive_datetime), do: "datetime-local"
  defp input(:map), do: "textarea"
  defp input({:array, _}), do: "textarea"
  defp input(_), do: "text"

  @doc """
  `fields` with the ids a page was handed (`given`, the URL's query or a
  row's values) marked `carried: true`: an id (`id`, `*_id`) the person
  doesn't type, because the screen before chose it. The page keeps it in
  the form, hidden; it isn't drawn (the model's pictures don't draw it either).
  """
  def carry(fields, given) do
    for f <- fields do
      v = Map.get(given, to_string(f.name))
      %{f | carried: id?(f.name) and v not in [nil, ""]}
    end
  end

  @doc """
  A form's errors in the model's words, by field (`Datumo.Vocabulary.errors/3`),
  or `%{}` while the form hasn't been checked yet.
  """
  def errors(_model, _title, %Ecto.Changeset{action: nil}), do: %{}
  def errors(model, title, changeset), do: Vocabulary.errors(model, title, changeset)

  ## A state view's table

  @doc """
  A view's fields, `%{name:, label:, type:}`: the read model's `fields:` in
  the model, or, when the model doesn't say them, the keys of the first row
  (sorted). Say them (`mix datumo.gen.shape`) and they never depend on
  what happens to be in the store. A list's next step isn't one: it's each
  row's action. Ids are: they're what a row's actions are about
  (`actions/5`), though not what a person reads (`columns/3`).
  """
  def view_fields(model, title, rows \\ []) do
    {_, slice} = slice!(model, title)

    fields =
      case slice.read_model do
        %{fields: fields} when is_list(fields) and fields != [] ->
          fields

        _ ->
          case rows do
            [row | _] when is_map(row) -> row |> Map.keys() |> Enum.sort() |> Enum.map(&{&1, nil})
            row when is_map(row) -> row |> Map.keys() |> Enum.sort() |> Enum.map(&{&1, nil})
            _ -> []
          end
      end

    # A list's next step is each row's action, not a field to show.
    step = if slice.read_model.returns == :list, do: slice.read_model.next_step

    for {name, type} <- fields,
        name != step,
        do: %{name: name, label: Vocabulary.label(model, title, name), type: type}
  end

  @doc """
  A view's columns: its `view_fields/3` a person reads, so not its ids (`id`,
  `*_id`). An id names a thing for the system; a row's actions still use
  it (`actions/5`), and its link carries it. A view whose rows need a
  reference a person can read says one in its shape (a name, a code).
  """
  def columns(model, title, rows \\ []) do
    for field <- view_fields(model, title, rows), not id?(field.name), do: field
  end

  @doc """
  What a cell shows for `value` in `column` of a page's view (since
  0.1.27): the page's words for the value (`Datumo.Live.Words`), else
  `cell/4`'s.
  """
  def cell(datumo, column, value) do
    words = Map.get(column, :values, %{})

    case value do
      nil -> nil
      v -> Map.get(words, to_string(v)) || cell(datumo.model, datumo.title, column.name, v)
    end
  end

  @doc """
  What a cell shows for `value` in the column `name`: an enum value's
  label, `:yes`/`:no` for a boolean, a date as ISO 8601, `nil` for nothing
  (the component decides how nothing looks; never a made-up `"-"`).
  """
  def cell(_model, _title, _name, nil), do: nil
  def cell(model, title, _name, true), do: message(model, title, :yes)
  def cell(model, title, _name, false), do: message(model, title, :no)

  def cell(model, title, name, value) when is_atom(value),
    do: Vocabulary.value(model, title, name, value)

  def cell(_model, _title, _name, %struct{} = value)
      when struct in [Date, Time, DateTime, NaiveDateTime, Decimal],
      do: to_string(value)

  def cell(model, _title, name, value) when is_binary(value),
    do: said(model, name, value) || value

  def cell(_model, _title, _name, value) when is_number(value), do: to_string(value)

  def cell(_model, _title, _name, value) when is_list(value),
    do: Enum.map_join(value, ", ", &to_string/1)

  def cell(_model, _title, _name, value), do: inspect(value)

  # The vocabulary's words for a view's string value (`label :status, …,
  # values: [waitlisted: "On the waitlist"]`), when it says any.
  defp said(model, name, value) do
    with words when is_list(words) <-
           Keyword.get(model.__datumo_model__().vocabulary.values, name),
         {_, text} <- Enum.find(words, fn {v, _} -> Atom.to_string(v) == value end) do
      text
    else
      _ -> nil
    end
  end

  @doc "A row's value for a column, by atom or string key."
  def value(row, name) when is_map(row),
    do: Map.get(row, name, Map.get(row, to_string(name)))

  ## Actions and navigation

  @doc """
  The state changes a view's rows lead to: those `actor` may call (`can?`)
  whose command takes ids (`course_id`: a field named `id` or ending in
  `_id`, not generated) and the rows have every one of them (`fields`, the
  view's `view_fields/3`, ids included; its `columns/3` leave the ids out): from
  the view's chapter, or, when the view declares a next step, from any chapter,
  the view's own first. The rule is the model's (`Datumo.Loop.row_actions/4`);
  this adds each one's label and path.

  Each is `%{title:, label:, path:, fields: [name], step: field | nil}`;
  `link/2` gives a row's link, the form filled in from the row. When the
  view declares a next step (`next_step:` on its read model), the state
  changes its scenarios name as next steps carry `step:`, the field: each
  is offered only on the rows that lead to it (`offered?/2`).

  `pages` (`pages/2`: the router's pages) gives each action's path: the
  route of its page wherever the app put it (`/admin/products/:product_id/order`),
  or, for a slice the router has no page for, the slice's default path
  (`path/1`).

  In a model with screens (`screens?/1`), a state change the view leads to
  through its arguments alone is the page's, not each row's
  (`subject_actions/5`): «Close the lot» on «Lot» shows once.
  """
  def actions(model, title, fields, actor, pages \\ %{}) do
    slice!(model, title)
    subject = if screens?(model), do: subject_titles(model, title), else: []

    for action <- Datumo.Loop.row_actions(model, title, Enum.map(fields, & &1.name), actor),
        action.title not in subject do
      {_, s} = slice!(model, action.title)
      Map.merge(action, %{label: label(s), path: Map.get(pages, s.name, path(s.name))})
    end
  end

  @doc """
  The state changes the view `title` leads to through its arguments alone
  (`Datumo.Loop.leads_to/1`, `kind: :subject`): the page's own actions, not
  a row's, each `%{title:, label:, path:, fields: [id]}` as `actions/5`, for
  `actor`. `link/2` fills one from the view's arguments (the URL's query).
  """
  def subject_actions(model, title, actor, pages \\ %{}) do
    for name <- subject_titles(model, title),
        model.can?(name, actor) do
      {_, s} = slice!(model, name)
      ids = for(%{view: ^title, command: ^name, ids: ids} <- leads(model), do: ids) |> hd()

      %{
        title: name,
        label: label(s),
        path: Map.get(pages, name, path(name)),
        fields: ids,
        step: nil
      }
    end
  end

  defp subject_titles(model, title),
    do: for(%{view: ^title, kind: :subject, command: c} <- leads(model), do: c)

  defp leads(model), do: Datumo.Loop.leads_to(model.__datumo_model__())

  ## Screens

  @doc """
  Whether the model says its screens (`screen "…"` on a slice): then a
  screen is a page (`use Datumo.Live.Page, screen: "…"`), and a served slice
  on no screen has none: it's still served on the API, MCP and the CLI. A
  model with no `screen` line has a page per served slice, as before.
  """
  def screens?(model), do: Model.screens(model.__datumo_model__()) != []

  @doc "The screen `name` of the model (`Datumo.Model.screens/1`), or raises."
  def screen!(model, name) do
    Enum.find(Model.screens(model.__datumo_model__()), &(&1.name == name)) ||
      raise ArgumentError, "#{inspect(model)} has no screen #{inspect(name)}"
  end

  @doc "The router's screen pages: `%{screen name => path}`."
  def screen_pages(router, model) do
    for {%{screen: name}, path} <- live_pages(router, model), into: %{}, do: {name, path}
  end

  # The router's pages for the model: `{__datumo_live__ map, path}`.
  defp live_pages(router, model) do
    for %{plug: Phoenix.LiveView.Plug, metadata: %{phoenix_live_view: {mod, _, _, _}}} = route <-
          Phoenix.Router.routes(router),
        Code.ensure_loaded?(mod) and function_exported?(mod, :__datumo_live__, 0),
        %{model: ^model} = page <- [mod.__datumo_live__()],
        do: {page, route.path}
  end

  @doc """
  Whether a row offers `action`: always, unless it's one of the view's next
  steps (`step:`), offered only on the rows whose next step it is, or the
  row's dry run hid it (`try_rows/4`).
  """
  def offered?(%{step: field, title: title} = action, row) when field != nil,
    do: value(row, field) == title and not hidden?(action, row)

  def offered?(action, row), do: not hidden?(action, row)

  defp hidden?(%{hidden: hidden, fields: fields}, row),
    do: MapSet.member?(hidden, row_key(fields, row))

  defp hidden?(_action, _row), do: false

  # What a row fills an action's form with: rows that fill it alike get
  # the same answer.
  defp row_key(fields, row), do: Enum.map(fields, &value(row, &1))

  @doc """
  `actions` (a view's, `actions/5`) with each row tried first, when the app
  has `Datumo.Available` on for `actor` (since datumo_live 0.1.24): for each
  of the first `row_cap` rows, the actions it offers are tried
  (`Model.available/2`) with what the row fills their form with. One the
  decider would refuse, or that has nothing to do, gets the row in its
  `:hidden`, and `offered?/2` leaves it out there. One it can't tell about
  stays, and so do the rows past the cap: the real run decides.
  """
  def try_rows(model, actor, actions, rows) do
    config = Datumo.Available.config(model)

    if actions == [] or rows == [] or not Datumo.Available.on?(model, actor, config) do
      actions
    else
      tried =
        for row <- Enum.take(rows, config[:row_cap]),
            {fields, group} <- Enum.group_by(rowed(actions, row), & &1.fields),
            values = for(f <- fields, (v = value(row, f)) != nil, into: %{}, do: {f, v}),
            %{status: status} = entry <-
              model.available(actor, values: values, only: Enum.map(group, & &1.title)),
            status in [:refused, :nothing_to_do],
            do: {entry.title, row_key(fields, row)}

      hidden = Enum.group_by(tried, &elem(&1, 0), &elem(&1, 1))

      for action <- actions do
        case Map.fetch(hidden, action[:title]) do
          {:ok, keys} -> Map.put(action, :hidden, MapSet.new(keys))
          :error -> action
        end
      end
    end
  end

  # The actions a row offers that can be tried: ours (a title and the
  # fields a row fills), not an app's own.
  defp rowed(actions, row) do
    for %{title: title, fields: fields} = a <- actions,
        is_binary(title) and is_list(fields),
        offered?(a, row),
        do: a
  end

  # A field that names a thing (`course_id`, `id`): what makes a row's
  # action about that row rather than about something alike.
  defp id?(field), do: field |> to_string() |> String.match?(~r/(^|_)id$/)

  @doc """
  An action's path for a row: its form filled in with the row's values, and
  the page to come back to after it (`:return_to`, when the action has one).
  """
  def link(%{path: path, fields: fields} = action, row) do
    {path, in_path} = fill(path, row)

    query =
      for f <- fields,
          to_string(f) not in in_path,
          (v = value(row, f)) != nil,
          do: {to_string(f), to_string(v)}

    query = if back = action[:return_to], do: query ++ [{"return_to", back}], else: query
    if query == [], do: path, else: path <> "?" <> URI.encode_query(query)
  end

  # A row's value for a route parameter: rows are keyed by atoms or strings.
  defp param(row, name) do
    Map.get(row, name) ||
      Enum.find_value(row, fn {k, v} -> is_atom(k) and Atom.to_string(k) == name and v end)
  end

  # A route's parameters (`:product_id`) filled in from the row's values,
  # and the names filled: those don't go in the query too.
  defp fill(path, row) do
    segments =
      for segment <- String.split(path, "/") do
        with ":" <> name <- segment,
             v when v != nil <- param(row, name) do
          {URI.encode(to_string(v), &URI.char_unreserved?/1), name}
        else
          _ -> {segment, nil}
        end
      end

    {Enum.map_join(segments, "/", &elem(&1, 0)), for({_, n} <- segments, n, do: n)}
  end

  ## A home

  @doc """
  What `actor` finds on its home (`Datumo.Live.Home`): where it starts
  (`Model.menu/2`, `Datumo.Menu`), as much of it as the app chose to show
  (`Datumo.Live.Home.chosen/2`, in that order), only the slices `router`
  has a page for. `%{actor:, label:, views: [title], actions: [title],
  homes: [actor]}`; `opts`: `as:` one of the actor's homes (an atom or its
  name). Nobody signed in finds the `:public` one, the app's landing.
  """
  def home(router, model, actor, opts \\ []) do
    pages = pages(router, model)
    menu = model.menu(actor, as: as(opts[:as], model))

    {views, actions} =
      case Datumo.Live.Home.chosen(model, menu.actor) do
        nil ->
          {menu.views, menu.actions}

        chosen ->
          {Enum.filter(chosen.views, &(&1 in menu.views)),
           Enum.filter(chosen.actions, &(&1 in menu.actions))}
      end

    paged = &Map.has_key?(pages, &1)
    %{menu | views: Enum.filter(views, paged), actions: Enum.filter(actions, paged)}
  end

  # One of the model's actors, by atom or name; nil for anything else.
  defp as(nil, _model), do: nil
  defp as(name, model) when is_atom(name), do: as(to_string(name), model)

  defp as(name, model) when is_binary(name),
    do: Enum.find_value(model.actors(), &(to_string(&1.name) == name && &1.name))

  @doc """
  The pages `router` has for the model's slices: `%{title => path}`, and
  `:home => path` when it has a home (`Datumo.Live.Home`). A screen page
  (`use Datumo.Live.Page, screen: "…"`) is the page of each slice on its
  screen; a slice's own page, if it has one too, comes first.
  """
  def pages(router, model) do
    pages = live_pages(router, model)

    on_screens =
      for {%{screen: name}, path} <- pages,
          s = screen!(model, name),
          title <- s.views ++ Enum.map(s.commands, & &1.title),
          into: %{},
          do: {title, path}

    own =
      for {page, path} <- pages,
          not Map.has_key?(page, :screen),
          into: %{},
          do: {Map.get(page, :slice, :home), path}

    Map.merge(on_screens, own)
  end

  @doc """
  Where the router shows each of the model's views, for landing: `pages/2`,
  and the views a page composes and lists in `__datumo_live_slices__/0` (a
  LiveView, not a controller: a print sheet or a file isn't a place to land).
  A view's own page comes first.

  The navigation and the row actions keep to `pages/2`: a composed view
  isn't an entry of its own.
  """
  def places(router, model) do
    composed =
      for %{plug: Phoenix.LiveView.Plug, metadata: %{phoenix_live_view: {mod, _, _, _}}} = route <-
            Phoenix.Router.routes(router),
          Code.ensure_loaded?(mod) and function_exported?(mod, :__datumo_live_slices__, 0),
          %{model: ^model, slices: titles} <- [mod.__datumo_live_slices__()],
          title <- titles,
          into: %{},
          do: {title, route.path}

    Map.merge(composed, pages(router, model))
  end

  @doc """
  The navigation for `actor`: its home (one per actor it is, when it's
  several), then the model's chapters in order, each with the
  pages the router has for its slices that the actor may call. A page is a
  route to a LiveView that uses `Datumo.Live.Page`; a slice without a page,
  or one the actor can't call, isn't shown.

      [%{chapter: "Enrollment", pages: [%{title:, label:, path:, kind:}]}]
  """
  def nav(router, model, actor) do
    pages = pages(router, model)
    screens = Map.new(screen_pages(router, model), fn {name, path} -> {path, name} end)

    home =
      case pages[:home] do
        nil ->
          []

        path ->
          [%{chapter: nil, pages: home_entries(model, actor, path)}]
      end

    home ++
      for chapter <- model.__datumo_model__().chapters,
          entries =
            for(
              {chapter_name, s} <- Model.slices(model.__datumo_model__()),
              chapter_name == chapter.name,
              path = pages[s.name],
              path != nil,
              model.can?(s.name, actor),
              do: entry(screens, s, path)
            )
            |> Enum.uniq_by(& &1.path),
          entries != [] do
        %{chapter: chapter_label(model, chapter.name), pages: entries}
      end
  end

  # A slice's entry, or its screen's when its page is a screen page.
  defp entry(screens, s, path) do
    case screens[path] do
      nil -> %{title: s.name, label: label(s), path: path, kind: s.type}
      name -> %{title: {:screen, name}, label: name, path: path, kind: :screen}
    end
  end

  # The home, or one per actor the actor is: `/?as=admin`, named for it.
  defp home_entries(model, actor, path) do
    case model.menu(actor).homes do
      [_, _ | _] = homes ->
        labels = Map.new(model.actors(), &{&1.name, &1.label})

        for name <- homes,
            do: %{
              title: {:home, name},
              label: labels[name],
              path: path <> "?" <> URI.encode_query(as: name),
              kind: :home
            }

      _ ->
        [%{title: :home, label: home_label(model), path: path, kind: :home}]
    end
  end

  @doc "What the home is called: the model's `message :home`, else \"Home\"."
  def home_label(model), do: words(model, :home, "Home")

  @doc "The vocabulary's `message` for `reason`, else `default`."
  def words(model, reason, default) do
    if Vocabulary.message?(model, nil, reason),
      do: Vocabulary.message(model, nil, reason),
      else: screen_word(reason) || default
  end

  @doc """
  The slices the model serves (those with `access`) that a page could show:
  state changes and state views. Automations are never served.
  """
  def served(model) do
    for {chapter, %Slice{type: type, access: access} = s} <-
          Model.slices(model.__datumo_model__()),
        type in [:state_change, :state_view],
        access != nil,
        do: {chapter, s}
  end
end
