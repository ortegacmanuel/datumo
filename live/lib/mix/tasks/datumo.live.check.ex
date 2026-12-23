defmodule Mix.Tasks.Datumo.Live.Check do
  @shortdoc "Checks the pages against the model"
  @moduledoc """
  Holds the app's pages to its model:

    * every page (`use Datumo.Live.Page`) names a live slice the model
      serves, of a kind a page shows;
    * every slice the model serves has a page (a LiveView, or a controller
      that lists it in `__datumo_live_slices__/0`, like the account pages
      `install --auth` writes), unless it's listed in
      `config :<app>, Datumo.Live, without_page: [api: ["Title", …], legacy: […]]`:
      `api`, served only through the API, MCP or code; `legacy`, a screen
      of the app's own not moved to a page yet. The `legacy` count is the
      **loop debt**. A flat list still works, with a warning;
    * the loop (warnings): each state change's page lands, after its
      first scenario that succeeds, on a page showing what it did; a view's
      row actions come back to a view that shows theirs
      (`Datumo.Live.Check`);
    * the fields (warnings): a page that picks its fields by hand has the
      command's inputs and the view's fields, no more, no fewer;
    * a view's page reads a view that says its shape (`returns:`), so its
      columns never depend on what's in the store (a warning);
    * when a view has a next step (`next_step:`), the app's
      `ModelComponents` offers each row only its own (`Datumo.Live.offered?/2`,
      written since datumo_live 0.1.5; a warning).

      mix datumo.live.check

  In a model that says its screens (`screen "…"`, `Datumo.Live.screens?/1`),
  a screen is a page (`use Datumo.Live.Page, screen: "…"`): every screen
  wants one, and a served slice on no screen has none, said in one line
  (`"Title": no page (still served on API, MCP, CLI)`), not a problem.

  A home that the app chooses (`config :<app>, Datumo.Live.Home, homes:`)
  names a declared actor and only what it starts from (`Datumo.Menu`): it
  may leave out and reorder, never add. An actor's `home:` in the model is
  retired: a warning, with the config line to write.

  It exits non-zero when a home names what its actor doesn't start from,
  when a page names a slice the model doesn't serve or a
  screen it doesn't have, or a served slice (a screen, in a model with
  screens) has no page.
  """
  use Mix.Task

  alias Datumo.Live.App

  @impl true
  def run(_args) do
    info = App.info()
    served = Map.new(Datumo.Live.served(info.model), fn {_, s} -> {s.name, s} end)

    without_page =
      Datumo.Live.Check.without_page(
        Application.get_env(String.to_atom(info.app), Datumo.Live, [])[:without_page]
      )

    without = without_page.titles

    {:ok, modules} = :application.get_key(String.to_atom(info.app), :modules)

    pages =
      for m <- modules,
          Code.ensure_loaded?(m) and function_exported?(m, :__datumo_live__, 0),
          %{model: model, slice: title} <- [m.__datumo_live__()],
          model == info.model,
          do: {title, m}

    controllers =
      for m <- modules,
          Code.ensure_loaded?(m) and function_exported?(m, :__datumo_live_slices__, 0),
          %{model: model, slices: titles} <- [m.__datumo_live_slices__()],
          model == info.model,
          title <- titles,
          do: title

    screen_pages =
      for m <- modules,
          Code.ensure_loaded?(m) and function_exported?(m, :__datumo_live__, 0),
          %{model: model, screen: name} <- [m.__datumo_live__()],
          model == info.model,
          do: {name, m}

    screens = Datumo.Model.screens(info.model.__datumo_model__())
    screens? = screens != []
    names = Enum.map(screens, & &1.name)

    # In a model with screens, a screen page is the page of each slice on it.
    on_screen_pages =
      for {name, _} <- screen_pages,
          s <- screens,
          s.name == name,
          title <- s.views ++ Enum.map(s.commands, & &1.title),
          do: title

    screen_of =
      for s <- screens,
          title <- s.views ++ Enum.map(s.commands, & &1.title),
          into: %{},
          do: {title, s.name}

    paged = Enum.map(pages, &elem(&1, 0)) ++ controllers ++ on_screen_pages
    missing = for title <- Map.keys(served) -- paged, title not in without, do: title

    errors =
      for {title, m} <- pages, not Map.has_key?(served, title) do
        "#{inspect(m)}: #{inspect(title)} isn't a slice the model serves (retired, renamed, or no `access`)"
      end ++
        for {name, m} <- screen_pages, name not in names do
          "#{inspect(m)}: #{inspect(name)} isn't a screen of the model (no slice says `screen #{inspect(name)}`)"
        end ++
        if screens? do
          for name <- missing |> Enum.map(&screen_of[&1]) |> Enum.reject(&is_nil/1) |> Enum.uniq() do
            "the screen #{inspect(name)} has no page: mix datumo.live.gen.page --screen #{inspect(name)}"
          end
        else
          for title <- missing do
            "#{inspect(title)} has no page: mix datumo.live.gen.page #{inspect(title)}"
          end
        end

    # A served slice on no screen: no page, by the model's say.
    no_page = if screens?, do: Enum.filter(missing, &is_nil(screen_of[&1])), else: []

    for title <- Enum.sort(no_page),
        do: Mix.shell().info("#{inspect(title)}: no page (still served on API, MCP, CLI)")

    {home_problems, home_warnings} = Datumo.Live.Home.check(info.model)
    errors = errors ++ home_problems

    warnings =
      home_warnings ++
        for {title, _} <- pages,
            %{type: :state_view, read_model: %{returns: nil}} <- [served[title]] do
          "#{inspect(title)}: its view doesn't say its shape; columns come from its first row (mix datumo.gen.shape)"
        end ++
        next_step_warnings(info, pages, served) ++
        without_page_warnings(without_page, served) ++
        Datumo.Live.Check.loop_warnings(info.model, router(info), pages) ++
        Datumo.Live.Check.field_warnings(info.model, pages)

    Enum.each(warnings, &Mix.shell().info([:yellow, "warning: ", :reset, &1]))

    if without_page.legacy != [],
      do:
        Mix.shell().info(
          "loop debt: #{length(without_page.legacy)} slice(s) still on screens of the app's own (without_page legacy:)"
        )

    case errors do
      [] ->
        Mix.shell().info(
          "datumo.live.check: #{length(pages) + length(screen_pages)} page(s), " <>
            if(screens?, do: "every screen has one", else: "every served slice has one")
        )

      errors ->
        Enum.each(errors, &Mix.shell().error/1)
        Mix.raise("datumo.live.check: #{length(errors)} problem(s)")
    end
  end

  defp router(info) do
    router = Module.concat([info.web, "Router"])
    Code.ensure_loaded!(router)
    router
  end

  defp without_page_warnings(%{flat?: true, titles: titles}, _served),
    do: [
      "without_page is a flat list (#{length(titles)}): say why for each, " <>
        "`[api: [...], legacy: [...]]` (api: served only through the API, MCP or code; " <>
        "legacy: a screen of the app's own, not a page yet)"
    ]

  defp without_page_warnings(%{titles: titles}, served) do
    for title <- titles, not Map.has_key?(served, title) do
      "without_page names #{inspect(title)}, which the model doesn't serve; take it out"
    end
  end

  # A view with a next step, and components from before `offered?/2`: every
  # row would offer every next step.
  defp next_step_warnings(info, pages, served) do
    components = Path.join(info.web_dir, "model_components.ex")

    stepped =
      for {title, _} <- pages,
          %{type: :state_view, read_model: %{next_step: step}} when step != nil <- [served[title]],
          do: title

    if stepped != [] and File.exists?(components) and
         not (File.read!(components) =~ "Datumo.Live.offered?") do
      [
        "#{components}: #{Enum.map_join(stepped, ", ", &inspect/1)} " <>
          "#{if length(stepped) == 1, do: "has a next step", else: "have next steps"}, and " <>
          "its rows' actions offer every one; add `:if={Datumo.Live.offered?(a, row)}` to the " <>
          "row action's button (see datumo_live's CHANGELOG, 0.1.5)"
      ]
    else
      []
    end
  end
end
