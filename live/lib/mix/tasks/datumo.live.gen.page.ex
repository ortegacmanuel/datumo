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
  """
  use Mix.Task

  alias Datumo.Live.{App, Templates}

  @impl true
  def run(args) do
    {opts, titles} = OptionParser.parse!(args, strict: [all: :boolean, home: :boolean])
    info = App.info()
    router = File.read!(info.router)

    unless router =~ Templates.router_marker(),
      do: Mix.raise("the router has no datumo_live block: run mix datumo.live.install first")

    served = Map.new(Datumo.Live.served(info.model), fn {_, s} -> {s.name, s} end)

    if opts[:home] || opts[:all], do: home(info)

    titles =
      cond do
        opts[:all] -> for {_, s} <- Datumo.Live.served(info.model), do: s.name
        titles != [] or opts[:home] -> titles
        true -> Mix.raise(~s|mix datumo.live.gen.page "Slice title" (or --home, --all)|)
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

      route(info, title, module)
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

  defp route(info, title, module), do: add_route(info, Datumo.Live.path(title), module)

  defp add_route(info, path, module) do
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
