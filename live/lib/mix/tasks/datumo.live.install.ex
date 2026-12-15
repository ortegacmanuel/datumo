defmodule Mix.Tasks.Datumo.Live.Install do
  @shortdoc "Writes the design system and the pages' plumbing into a Phoenix app"
  @moduledoc """
  Gives the app the model's pages, and a design system it owns:

      mix datumo.live.install [--pages]

    * `assets/css/app.css`: the design tokens (`@theme`: colours, fonts,
      radii), appended. Change them and every page follows.
    * `lib/<app>_web/ui.ex`, `<App>Web.UI`: the app's components (header,
      card, notice, empty, button, field, table, facts, flash, nav). The
      pages use only these.
    * `lib/<app>_web/model_components.ex`, `<App>Web.ModelComponents`: the
      page shell (navigation by chapter), a state change's form, a view's
      table or facts, laid out with `UI`.
    * `lib/<app>_web/actor.ex`, `<App>Web.Actor`: who is calling, as an
      `on_mount`. Its `actor/1` is the app's to write.
    * The router: a `live_session` for the pages.

  Every file is the app's once written: running it again keeps them.
  `--pages` then writes the home and a page for every slice the model
  serves (`mix datumo.live.gen.page --all`).
  """
  use Mix.Task

  alias Datumo.Live.{App, Templates}

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [pages: :boolean])
    info = App.info()

    App.write_new(Path.join(info.web_dir, "ui.ex"), Templates.ui(info.web))

    App.write_new(
      Path.join(info.web_dir, "model_components.ex"),
      Templates.model_components(info.web)
    )

    App.write_new(Path.join(info.web_dir, "actor.ex"), Templates.actor(info.web, info.app))

    App.update("assets/css/app.css", fn css ->
      if css =~ "mix datumo.live.install",
        do: css,
        else: String.trim_trailing(css) <> "\n" <> Templates.tokens()
    end)

    App.update(info.router, fn router ->
      if router =~ Templates.router_marker() do
        router
      else
        [head, tail] = split_last_end(router)
        head <> Templates.router_block(info.web) <> tail
      end
    end)

    Mix.shell().info("""

    The pages' plumbing is in, and its look is yours (assets/css/app.css,
    #{info.web}.UI). Next:

      * who is calling: #{info.web}.Actor.actor/1 (in development, set
        `config :#{info.app}, #{info.web}.Actor, dev_actor: …`);
      * the home and the pages: mix datumo.live.gen.page --all
    """)

    if opts[:pages], do: Mix.Task.run("datumo.live.gen.page", ["--all"])
  end

  # The router's source split before the module's last `end`.
  defp split_last_end(source) do
    case Regex.run(~r/\nend\s*\z/, source, return: :index) do
      [{at, _}] -> [binary_part(source, 0, at), binary_part(source, at, byte_size(source) - at)]
      nil -> Mix.raise("can't find the end of the router's module")
    end
  end
end
