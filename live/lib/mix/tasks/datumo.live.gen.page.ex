defmodule Mix.Tasks.Datumo.Live.Gen.Page do
  @shortdoc "Writes the page of a slice: a thin LiveView and its route"
  @moduledoc """
  Writes the page of a state change or a state view the model serves (one
  with `access`), and its route in the `live_session` that
  `mix datumo.live.install` added:

      mix datumo.live.gen.page "Enroll student"
      mix datumo.live.gen.page --home
      mix datumo.live.gen.page --all

  The page is `<App>Web.Pages.EnrollStudent` in
  `lib/<app>_web/pages/enroll_student.ex`, at `/enroll-student`. It's the
  app's: its layout and anything special; its fields, columns and words come
  from the model at runtime. An existing page is kept.

  `--home` writes the home, `<App>Web.Pages.Home` at `/`: where each actor
  starts and comes back to after a choice, and the landing for nobody signed
  in (`Datumo.Live.Home`). The router's stock `get "/", PageController,
  :home` is commented out, so `/` is the home.

  `--all` writes the home and the pages of every served slice that has
  none.

  In a model that says its screens (`screen "…"` on its slices), a page is a
  screen's:

      mix datumo.live.gen.page --screen "My courses"

  writes `<App>Web.Pages.MyCourses` at `/my-courses`, `use Datumo.Live.Page,
  screen: "My courses"` (`Datumo.Live.Screen`): its views and its state
  changes together. `--all` then writes the home and a page per screen; a
  served slice on no screen gets none (it's still served on the API, MCP
  and the CLI).

  An app with areas (a signed-in panel, an admin area, each its own
  `live_session` with its own checks) puts a page in one of them:

      mix datumo.live.gen.page "Withdraw member" --in admin --path "/companies/:company_id"

  `--in` names the `live_session` the route goes in (`live_session :admin`),
  at the end of its block; the route is then relative to the scope around it
  (`scope "/admin", AppWeb`), and the page's module to that scope's alias.
  `--path` is the route, `/withdraw-member` when omitted. The page's links
  find it there: `Datumo.Live.pages/2` reads the router.

  ## An actor's area

  Without `--in`, a page goes in its actor's area when the app has one: the
  `live_session` named after the slice's `access` (`live_session :admin`
  for a slice with `access :admin`), whatever scope wraps it (`scope
  "/admin"`), at the end of its block as with `--in`. An area is an actor's
  part of the app: its home at the scope's root, its pages under it, and
  its own checks on the way in (`Datumo.Live.Area`, the door that lets in
  only that actor). The router says which actors have one; pages of the
  others go in the installer's block.
  """
  use Mix.Task

  alias Datumo.Live.{App, Templates}

  @impl true
  def run(args) do
    {opts, titles} =
      OptionParser.parse!(args,
        strict: [
          all: :boolean,
          home: :boolean,
          in: :string,
          path: :string,
          screen: :keep
        ]
      )

    info = App.info()
    router = File.read!(info.router)

    served = Map.new(Datumo.Live.served(info.model), fn {_, s} -> {s.name, s} end)
    screens = Datumo.Model.screens(info.model.__datumo_model__())

    if opts[:home] || opts[:all], do: home(info)

    names =
      cond do
        opts[:all] and screens != [] -> Enum.map(screens, & &1.name)
        true -> Keyword.get_values(opts, :screen)
      end

    if (opts[:in] || opts[:path]) && length(names) + length(titles) > 1,
      do: Mix.raise("--in and --path place one page: give one slice title or one screen")

    for name <- names do
      screen =
        Enum.find(screens, &(&1.name == name)) ||
          Mix.raise(
            "#{inspect(name)} isn't a screen of the model; its screens: " <>
              Enum.map_join(screens, ", ", &inspect(&1.name))
          )

      module = App.page_module(info.web, name)

      App.write_new(
        App.page_file(info, name),
        Templates.page(info.web, module, info.model, name, :screen)
      )

      route(info, router, %{name: name, access: List.first(screen.access)}, module, opts)
    end

    titles =
      cond do
        opts[:all] and screens != [] ->
          []

        opts[:all] ->
          for {_, s} <- Datumo.Live.served(info.model), do: s.name

        names != [] ->
          titles

        titles != [] or opts[:home] ->
          titles

        true ->
          Mix.raise(
            ~s|mix datumo.live.gen.page "Slice title" (or --screen "Name", --home, --all)|
          )
      end

    for title <- titles do
      slice =
        served[title] ||
          Mix.raise(
            "#{inspect(title)} isn't a state change or a state view the model serves " <>
              "(it needs `access`); served: #{served |> Map.keys() |> Enum.map_join(", ", &inspect/1)}"
          )

      module = App.page_module(info.web, title)

      App.write_new(
        App.page_file(info, title),
        Templates.page(info.web, module, info.model, title, slice.type)
      )

      route(info, router, slice, module, opts)
    end

    App.format_touched()
  end

  defp home(info) do
    module = info.web <> ".Pages.Home"

    App.write_new(
      Path.join([info.web_dir, "pages", "home.ex"]),
      Templates.home_page(info.web, module, info.model)
    )

    App.update(info.router, fn router ->
      Regex.replace(
        ~r/^(\s*)(get "\/", PageController, :home)$/m,
        router,
        "\\1# \\2 (the home is datumo_live's: Pages.Home)",
        global: false
      )
    end)

    add_route(info, "/", module)
  end

  defp route(info, router, slice, module, opts) do
    path = opts[:path] || Datumo.Live.path(slice.name)

    case opts[:in] || area(router, slice.access) do
      nil -> add_route(info, path, module)
      session -> add_route_in(info, session, path, module)
    end
  end

  @doc false
  # The area of the actor `access` names: the router's `live_session`
  # named after it (`live_session :exportador`), as a session name, or nil.
  def area(_router, nil), do: nil

  def area(router, access) do
    name = to_string(access)
    if router =~ ~r/^\s*live_session\s+:#{Regex.escape(name)}\b/mu, do: name
  end

  defp add_route_in(info, session, path, module),
    do: App.update(info.router, &insert_in(&1, session, path, module))

  @doc false
  # The router with `live path, module` at the end of `live_session
  # :<session>`'s block, relative to the scope around it. The block's end is
  # the first `end` after it indented as its opening line. Kept as it is when
  # the block already has the path.
  def insert_in(router, session, path, module) do
    lines = String.split(router, "\n")
    opening = ~r/^(\s*)live_session\s+:#{Regex.escape(session)}\b/

    start =
      Enum.find_index(lines, &(&1 =~ opening)) ||
        Mix.raise("the router has no `live_session :#{session}` block")

    [_, indent] = Regex.run(opening, Enum.at(lines, start))

    # The opening may run over several lines, as `mix format` wraps a long
    # one (`live_session :admin,\n  on_mount: [...] do`): the block starts
    # after its `do`.
    body =
      Enum.find_index(Enum.drop(lines, start), &(&1 =~ ~r/\bdo\s*$/)) ||
        Mix.raise("can't find the `do` of `live_session :#{session}`")

    body = start + 1 + body

    finish =
      Enum.find_index(Enum.drop(lines, body), &(&1 == indent <> "end")) ||
        Mix.raise("can't find the end of `live_session :#{session}`")

    finish = body + finish
    block = Enum.slice(lines, start..finish)
    line = ~s(#{indent}  live "#{path}", #{relative(module, scope_alias(lines, start))})

    if Enum.any?(block, &(&1 =~ ~s(live "#{path}",))),
      do: router,
      else: lines |> List.insert_at(finish, line) |> Enum.join("\n")
  end

  # The alias of the nearest `scope` opened above line `at` (nil without one).
  defp scope_alias(lines, at) do
    lines
    |> Enum.take(at)
    |> Enum.reverse()
    |> Enum.find_value({:scope, nil}, fn l ->
      case Regex.run(~r/^\s*scope\s+"[^"]*"(?:\s*,\s*([A-Z][\w.]*))?/, l) do
        [_, alias] -> {:scope, alias}
        [_] -> {:scope, nil}
        nil -> nil
      end
    end)
    |> elem(1)
  end

  defp relative(module, nil), do: module

  defp relative(module, scope_alias) do
    if String.starts_with?(module, scope_alias <> "."),
      do: String.replace_prefix(module, scope_alias <> ".", ""),
      else: Mix.raise("the page #{module} isn't under the scope's alias #{scope_alias}")
  end

  defp add_route(info, path, module) do
    # A page in no area goes in the block the installer adds.
    unless File.read!(info.router) =~ Templates.router_marker(),
      do:
        Mix.raise(
          "the router has no datumo_live block: run mix datumo.live.install first, " <>
            "or give the page's actor an area (a `live_session` named after it), " <>
            "or place it in one of your live_sessions with --in"
        )

    relative = String.replace_prefix(module, info.web <> ".", "")
    line = ~s(live "#{path}", #{relative})

    App.update(info.router, fn router ->
      if router =~ ~s(live "#{path}",) do
        router
      else
        String.replace(
          router,
          Templates.router_marker(),
          line <> "\n      " <> Templates.router_marker(),
          global: false
        )
      end
    end)
  end
end
