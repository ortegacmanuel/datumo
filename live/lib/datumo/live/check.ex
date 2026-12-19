defmodule Datumo.Live.Check do
  @moduledoc """
  What `mix datumo.live.check` holds the pages to, besides "every served
  slice has a page": the loop and the fields. All of it is warnings.

    * **The loop** (`loop_warnings/3`). For each state change's page it
      takes the first of the slice's scenarios that succeeds, asks the
      page's `landing/2` where those events land, and warns when the
      landing isn't a page showing what the action did (`Datumo.Loop`):
      the home, a `{:path, …}` nothing can check, or a view that doesn't
      read the events. A page with an `after_success/2` of its own can't be
      checked either. A view's row actions come back to the view: it warns
      when the view doesn't show what the action did.
    * **The fields** (`field_warnings/2`). A page that picks its fields by
      hand (`@form[:name]`, `Datumo.Live.value(row, :name)`,
      `@datumo.view.name`) rather than going over the model's
      (`@datumo.fields`, `@datumo.columns`, the generated `<.command_form>`
      and `<.view>`) is held to
      them: an input the command doesn't have, a command field it never
      asks for, a view field it shows that the view doesn't have, or one it
      leaves out. It reads the page's source: a heuristic, so a warning.
    * **`without_page`** (`without_page/1`): `[api: […], legacy: […]]`. The
      `legacy` ones are hand-built screens not moved to pages yet: the loop
      debt. A flat list still works, with a warning to say why.
  """

  alias Datumo.Live

  @doc """
  `without_page` read: `%{titles: all, api: […], legacy: […], flat?: bool}`.
  """
  def without_page(nil), do: %{titles: [], api: [], legacy: [], flat?: false}

  def without_page(config) when is_list(config) do
    if Keyword.keyword?(config) and config != [] do
      unknown = Keyword.keys(config) -- [:api, :legacy]

      if unknown != [],
        do:
          raise(
            ArgumentError,
            "without_page takes api: and legacy:, not #{inspect(unknown)}"
          )

      api = Keyword.get(config, :api, [])
      legacy = Keyword.get(config, :legacy, [])
      %{titles: api ++ legacy, api: api, legacy: legacy, flat?: false}
    else
      %{titles: config, api: [], legacy: [], flat?: config != []}
    end
  end

  @doc """
  The loop's warnings for `pages` (`[{title, module}]`) over `router`.
  """
  def loop_warnings(model, router, pages) do
    paths = Live.pages(router, model)
    # Landing goes to the views' places: their pages and the pages composing them.
    places = Live.places(router, model)
    m = model.__datumo_model__()

    landing =
      for {title, page} <- pages,
          {_, %{type: :state_change}} <- [Live.slice!(model, title)],
          warning <- landing_warning(model, m, router, places, title, page),
          do: warning

    rows =
      for {title, _page} <- pages,
          {_, %{type: :state_view}} <- [Live.slice!(model, title)],
          action <- Live.actions(model, title, Live.view_fields(model, title), :system, paths),
          title not in Enum.map(Datumo.Loop.outcomes(m, action.title), fn {_, v} -> v.name end) do
        "#{inspect(title)}: its rows offer #{inspect(action.title)} and come back here, " <>
          "but this view doesn't read what it produces; the person won't see the change"
      end

    landing ++ rows
  end

  defp landing_warning(model, m, router, paths, title, page) do
    cond do
      defines?(page, :after_success) ->
        [
          "#{inspect(title)}: #{inspect(page)} has its own after_success/2; where it lands " <>
            "can't be checked (return a place from landing/2 instead)"
        ]

      events = succeeding_events(m, title) ->
        {events, params} = events
        outcomes = Enum.map(Datumo.Loop.outcomes(m, title), fn {_, v} -> v.name end)

        socket = %Phoenix.LiveView.Socket{
          router: router,
          assigns: %{
            __changed__: %{},
            flash: %{},
            actor: :system,
            datumo: %{model: model, title: title, return_to: nil, submitted: params, page: page}
          }
        }

        case safely(fn -> page.landing(events, socket) end) do
          {:path, path} ->
            ["#{inspect(title)}: lands on #{path}, a path nothing can check shows the change"]

          :home ->
            [
              "#{inspect(title)}: lands on the home; no page the router has shows what it " <>
                "produces#{if outcomes == [], do: " (no view reads it)", else: " (#{Enum.map_join(outcomes, ", ", &inspect/1)} have no page, or need a value it doesn't carry)"}"
            ]

          {:view, view, _} ->
            if view in outcomes and paths[view] != nil,
              do: [],
              else: [
                "#{inspect(title)}: lands on #{inspect(view)}, which doesn't show what it produces"
              ]

          :origin ->
            []

          {:raised, message} ->
            ["#{inspect(title)}: its landing/2 raised: #{message}"]
        end

      true ->
        []
    end
  end

  # The events and command params of the slice's first scenario that passes
  # and succeeds, or nil. It runs as the model's tests run it
  # (`Datumo.Model.Test.check/4`), unique values and all.
  defp succeeding_events(m, title) do
    {_, slice} = Enum.find(Datumo.Model.slices(m), fn {_, s} -> s.name == title end)

    Enum.find_value(slice.scenarios || [], fn summary ->
      with nil <- summary.error,
           false <- summary.draft,
           module when module != nil <- slice.scenarios_module,
           scenario = module.__datumo_scenario__(summary.name),
           :decide <- scenario.action,
           {:ok, {:ok, [_ | _] = events}} <-
             safely(fn -> Datumo.Model.Test.check(m, slice, summary.name) end) do
        {events, params(scenario.input)}
      else
        _ -> nil
      end
    end)
  end

  defp params(%_{} = input), do: Map.from_struct(input)
  defp params(%{} = input), do: input
  defp params(_), do: %{}

  defp safely(fun) do
    fun.()
  rescue
    error -> {:raised, Exception.message(error)}
  end

  @doc """
  The field warnings for `pages` (`[{title, module}]`): see the moduledoc.
  """
  def field_warnings(model, pages) do
    for {title, page} <- pages,
        source = source(page),
        source != nil,
        warning <- fields_of(model, title, page, source),
        do: warning
  end

  defp fields_of(model, title, page, source) do
    case Live.slice!(model, title) do
      {_, %{type: :state_change}} ->
        if generic?(source, ["@datumo.fields", "<.command_form"]) do
          []
        else
          # An upload's fields are asked by its file (`uploads:`, `fills:`).
          filled =
            for {name, opts} <- Map.get(page.__datumo_live__(), :uploads, []),
                field <- Keyword.get(opts, :fills, [name]),
                do: to_string(field)

          used = Enum.uniq(names(source, [~r/@form\[:(\w+)\]/]) ++ filled)
          inputs = Enum.map(Live.fields(model, title), &to_string(&1.name))
          compare(title, page, used, inputs, "an input", "the command")
        end

      {_, %{type: :state_view}} ->
        if generic?(source, ["@datumo.columns", "<.view "]) do
          []
        else
          used =
            names(source, [
              ~r/Datumo\.Live\.value\([^,]+,\s*:(\w+)\)/,
              ~r/@datumo\.view\.(\w+)/,
              ~r/@datumo\.view\[:(\w+)\]/
            ])

          shown = Enum.map(Live.columns(model, title), &to_string(&1.name))
          all = Enum.map(Live.view_fields(model, title), &to_string(&1.name))
          compare_view(title, page, used, shown, all)
        end
    end
  end

  defp compare(_title, _page, [], _fields, _what, _whose), do: []

  defp compare(title, page, used, fields, what, whose) do
    extra = used -- fields
    missing = fields -- used

    Enum.map(
      extra,
      &"#{inspect(title)}: #{inspect(page)} has #{what} #{&1} #{whose} doesn't have"
    ) ++
      Enum.map(
        missing,
        &"#{inspect(title)}: #{inspect(page)} never asks for #{&1}, a field of #{whose}"
      )
  end

  defp compare_view(_title, _page, [], _shown, _all), do: []

  defp compare_view(title, page, used, shown, all) do
    Enum.map(
      used -- all,
      &"#{inspect(title)}: #{inspect(page)} shows #{&1}, which the view doesn't have"
    ) ++
      Enum.map(
        shown -- used,
        &"#{inspect(title)}: #{inspect(page)} leaves out #{&1}, a field of the view"
      )
  end

  defp generic?(source, markers), do: Enum.any?(markers, &String.contains?(source, &1))

  defp names(source, regexes) do
    regexes
    |> Enum.flat_map(&Regex.scan(&1, source, capture: :all_but_first))
    |> List.flatten()
    |> Enum.uniq()
  end

  defp source(page) do
    with file when is_list(file) <- page.module_info(:compile)[:source],
         {:ok, text} <- File.read(to_string(file)) do
      text
    else
      _ -> nil
    end
  end

  # Whether the page's own source defines `name` (rather than the default
  # `use Datumo.Live.Page` gives it).
  defp defines?(page, name) do
    case source(page) do
      nil -> false
      text -> text =~ ~r/^\s*def #{name}\(/m
    end
  end
end
