defmodule Mix.Tasks.Datumo.Live.Install do
  @shortdoc "Writes the design system and the pages' plumbing into a Phoenix app"
  @moduledoc """
  Gives the app the model's pages, and a design system it owns:

      mix datumo.live.install [--auth] [--pages]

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

  `--auth` (with datumo_auth in the model, `mix datumo.pack.install
  Datumo.Auth`): people sign in. `<App>Web.Actor` is the session's account,
  and the app gets the sign-in page (`SessionController`, `SessionHTML`),
  `Datumo.Auth.Plug` in the `:browser` pipeline, the bar at the top
  (`AccountBar`, in the root layout: sign in or out), and in development an
  account per role in `config/dev.exs`, real accounts of the model a click
  away (`/dev/as/<name>`, `DevSessionController`). The pack line gets
  `session: "auth_token"` when it has no `session:` (LiveView reads the
  token from the session).

  Every file is the app's once written: running it again keeps them.
  `--pages` then writes the home and a page for every slice the model
  serves (`mix datumo.live.gen.page --all`).
  """
  use Mix.Task

  alias Datumo.Live.{App, AuthTemplates, Templates}

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [pages: :boolean, auth: :boolean])
    info = App.info()
    auth = if opts[:auth], do: auth_setup(info)

    App.write_new(Path.join(info.web_dir, "ui.ex"), Templates.ui(info.web))

    App.write_new(
      Path.join(info.web_dir, "model_components.ex"),
      Templates.model_components(info.web)
    )

    actor =
      if auth,
        do: AuthTemplates.actor(info.web, auth.key),
        else: Templates.actor(info.web, info.app)

    if (App.write_new(Path.join(info.web_dir, "actor.ex"), actor) == :kept and auth) &&
         not (File.read!(Path.join(info.web_dir, "actor.ex")) =~ "Datumo.Auth") do
      Mix.shell().info([
        :yellow,
        "  #{info.web}.Actor is yours and doesn't read the session's account yet: ",
        :reset,
        "its actor/1 is `Datumo.Auth.Identity.from_session(session[#{inspect(auth.key)}])`"
      ])
    end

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

    if auth, do: install_auth(info, auth)

    Mix.shell().info("""

    The pages' plumbing is in, and its look is yours (assets/css/app.css,
    #{info.web}.UI). Next:

      * who is calling: #{if auth, do: "the session's account (#{info.web}.Actor)", else: "#{info.web}.Actor.actor/1 (in development, set\n    `config :#{info.app}, #{info.web}.Actor, dev_actor: …`)"};
      * the home and the pages: mix datumo.live.gen.page --all
    """)

    if opts[:pages], do: Mix.Task.run("datumo.live.gen.page", ["--all"])
  end

  # datumo_auth in the model, and where its session token lives (`session:`
  # on the pack line; set to "auth_token" when there's none).
  defp auth_setup(info) do
    model = info.model.__datumo_model__()

    use =
      Enum.find(model.packs, &(&1.module == Datumo.Auth)) ||
        Mix.raise("""
        --auth needs datumo_auth in the model: add {:datumo_auth, "~> 0.1"} to
        mix.exs, then `mix datumo.pack.install Datumo.Auth --set roles=…`
        """)

    key =
      case use.settings[:session] do
        key when is_binary(key) and key != "" ->
          key

        _ ->
          file = info.model.module_info(:compile)[:source] |> to_string()

          App.update(file, fn source ->
            {:ok, source} =
              Datumo.Gen.Edit.update_pack(source, Datumo.Auth, fn opts ->
                {:ok, opts ++ [session: Datumo.Gen.Edit.quoted(~s("auth_token"))]}
              end)

            source
          end)

          "auth_token"
      end

    # A development account per actor that is one of the pack's roles, or
    # per role when the model declares no such actor.
    roles = use.settings[:roles] || []
    named = for a <- model.actors, a.name in roles, do: a.name
    accounts = for role <- if(named == [], do: roles, else: named), do: {to_string(role), [role]}

    %{key: key, accounts: accounts}
  end

  defp install_auth(info, auth) do
    controllers = Path.join(info.web_dir, "controllers")

    App.write_new(
      Path.join(controllers, "session_controller.ex"),
      AuthTemplates.session_controller(info.web)
    )

    App.write_new(Path.join(controllers, "session_html.ex"), AuthTemplates.session_html(info.web))

    App.write_new(
      Path.join(controllers, "dev_session_controller.ex"),
      AuthTemplates.dev_session_controller(info.web, info.app, info.model)
    )

    App.write_new(
      Path.join(info.web_dir, "account_bar.ex"),
      AuthTemplates.account_bar(info.web, info.app)
    )

    App.update(info.router, fn router ->
      router =
        if router =~ "Datumo.Auth.Plug",
          do: router,
          else:
            String.replace(
              router,
              ~r/(pipeline :browser do\n(?:.*\n)*?\s*plug :fetch_session\n)/,
              "\\1" <> AuthTemplates.plug_line() <> "\n",
              global: false
            )

      if router =~ AuthTemplates.router_marker() do
        router
      else
        [head, tail] = split_last_end(router)
        head <> AuthTemplates.router_block(info.web, info.app) <> tail
      end
    end)

    root = Path.join([info.web_dir, "components", "layouts", "root.html.heex"])

    if File.exists?(root) do
      App.update(root, fn html ->
        if html =~ "AccountBar",
          do: html,
          else:
            String.replace(
              html,
              ~r/(<body[^>]*>\n)/,
              "\\1    <#{info.web}.AccountBar.bar actor={assigns[:actor]} dev_as={assigns[:dev_as]} />\n",
              global: false
            )
      end)
    end

    App.update("config/dev.exs", fn config ->
      if config =~ "DevSessionController",
        do: config,
        else:
          String.trim_trailing(config) <>
            "\n" <> AuthTemplates.dev_config(info.web, info.app, auth.accounts)
    end)

    Mix.shell().info("""

    People sign in at /sign-in; in development, as #{Enum.map_join(auth.accounts, ", ", &elem(&1, 0))} at
    /dev/as/<name> or from the bar at the top. If the router has no
    `plug Datumo.Auth.Plug` after `plug :fetch_session`, put it there.
    """)
  end

  # The router's source split before the module's last `end`.
  defp split_last_end(source) do
    case Regex.run(~r/\nend\s*\z/, source, return: :index) do
      [{at, _}] -> [binary_part(source, 0, at), binary_part(source, at, byte_size(source) - at)]
      nil -> Mix.raise("can't find the end of the router's module")
    end
  end
end
