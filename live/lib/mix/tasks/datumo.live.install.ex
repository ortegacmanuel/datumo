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
    * Who is calling, an account `%{account_id:, roles:}`:
      `lib/<app>_web/actor.ex` (`<App>Web.Actor`, an `on_mount`), and in
      development fake accounts a click away: one per access the model
      names (`Datumo.Live.Dev`), from the bar at the top (`AccountBar`, in
      the root layout) or `/dev/as/<name>` (`DevSessionController`).
    * The router: a `live_session` for the pages, and the development route.

  `--auth`, once datumo_auth is in the model (`mix datumo.pack.install
  Datumo.Auth`): people sign in, and nothing that reads the actor changes.
  `Actor`, `DevSessionController` and `AccountBar` become their signed-in
  versions (replaced while they're as written; otherwise kept, and it says
  what to change), and the app gets the sign-in page (`SessionController`,
  `SessionHTML`), `Datumo.Auth.Plug` in the `:browser` pipeline, sign-in
  and sign-out routes, and in development an account per role in
  `config/dev.exs`: real accounts of the model, registered the first time
  they're chosen. The pack line gets `session: "auth_token"` when it has no
  `session:` (LiveView reads the token from the session). See the guide
  «People and sign-in».

  Every other file is the app's once written: running it again keeps it.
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

    people(info, auth)
    actor_mounts(info)

    App.update("assets/css/app.css", fn css ->
      if css =~ "mix datumo.live.install",
        do: css,
        else: String.trim_trailing(css) <> "\n" <> Templates.tokens(defined_properties(css))
    end)

    App.update(info.router, fn router ->
      router
      |> add_block(Templates.router_marker(), Templates.router_block(info.web))
      |> add_block(
        AuthTemplates.dev_router_marker(),
        AuthTemplates.dev_router_block(info.web, info.app)
      )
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
              "\\1    <#{info.web}.AccountBar.bar actor={assigns[:actor] || assigns[:datumo_auth]} dev_as={assigns[:dev_as]} />\n",
              global: false
            )
      end)
    end

    if auth, do: install_auth(info, auth)

    Mix.shell().info("""

    The pages' plumbing is in, and its look is yours (assets/css/app.css,
    #{info.web}.UI). Next:

      * who is calling: #{if auth, do: "the account signed in (#{info.web}.Actor)", else: "in development, a fake account chosen in the bar at the top;\n    people sign in once datumo_auth is in (mix datumo.live.install --auth)"};
      * the home and the pages: mix datumo.live.gen.page --all
    """)

    App.format_touched()
    if opts[:pages], do: Mix.Task.run("datumo.live.gen.page", ["--all"])
  end

  # The pages' live_session mounts `<App>Web.Actor`: an app that already had
  # one (kept) needs it to be an `on_mount` that assigns `:actor`.
  defp actor_mounts(info) do
    actor = Module.concat([info.web, "Actor"])

    if Code.ensure_loaded?(actor) and not function_exported?(actor, :on_mount, 4) do
      Mix.shell().error("""
      #{inspect(actor)} is yours and has no on_mount/4: the pages' live_session
      mounts it to know who is calling. Add one that assigns :actor, e.g.
        def on_mount(:default, _params, session, socket),
          do: {:cont, Phoenix.Component.assign(socket, :actor, ...)}
      """)
    end
  end

  # The custom properties the app's CSS already defines (`--font-sans: …`):
  # its theme wins, so the tokens leave them out rather than override them.
  defp defined_properties(css) do
    ~r/^\s*(--[\w-]+)\s*:/m
    |> Regex.scan(css, capture: :all_but_first)
    |> List.flatten()
    |> MapSet.new()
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

    served = serve_account_slices(info, model, use)

    # A development account per actor that is one of the pack's roles, or
    # per role when the model declares no such actor.
    roles = use.settings[:roles] || []
    named = for a <- model.actors, a.name in roles, do: a.name
    accounts = for role <- if(named == [], do: roles, else: named), do: {to_string(role), [role]}

    register =
      Enum.find_value(Datumo.Model.slices(model), fn {_, sl} ->
        sl.name == "datumo.auth/Register account" && sl
      end)

    sign_up? = (use.settings[:sign_up] != :invite_only and register) && register.access == :public

    %{
      key: key,
      accounts: accounts,
      version: use.version,
      sign_up?: sign_up? == true,
      served: served
    }
  end

  # The pack's slices the account pages call, with no `access` yet: served
  # on the pack line (version 2's), so the pages work as written. Sign-up
  # stays the app's choice ("Register account").
  @account_access [
    {"Accept invitation", ":public"},
    {"Request password reset", ":public"},
    {"Reset password", ":public"},
    {"Change password", ":signed_in"},
    {"Revoke sessions", ":signed_in"}
  ]

  defp serve_account_slices(info, model, use) do
    access =
      for {_, sl} <- Datumo.Model.slices(model),
          "datumo.auth/" <> name <- [sl.name],
          into: %{},
          do: {name, sl.access}

    missing =
      for {name, level} <- @account_access,
          use.version >= 2 and Map.has_key?(access, name) and access[name] == nil,
          do: {name, level}

    if missing != [] do
      file = info.model.module_info(:compile)[:source] |> to_string()
      entries = Enum.map_join(missing, ", ", fn {name, level} -> "#{inspect(name)}: #{level}" end)

      App.update(file, fn source ->
        {:ok, source} =
          Datumo.Gen.Edit.update_pack(source, Datumo.Auth, fn opts ->
            new = Datumo.Gen.Edit.quoted("[" <> entries <> "]")

            case Keyword.fetch(opts, :access) do
              {:ok, list} when is_list(list) ->
                {:ok, Keyword.put(opts, :access, list ++ new)}

              {:ok, {:__block__, m, [list]}} ->
                {:ok, Keyword.put(opts, :access, {:__block__, m, [list ++ new]})}

              :error ->
                {:ok, opts ++ [access: new]}
            end
          end)

        source
      end)
    end

    Enum.map(missing, &elem(&1, 0))
  end

  # Who is calling: Actor, DevSessionController and AccountBar. Before
  # sign-in, their fake versions; with --auth, their signed-in versions, in
  # place of fake ones still as written.
  defp people(info, auth) do
    controllers = Path.join(info.web_dir, "controllers")

    files = [
      {Path.join(info.web_dir, "actor.ex"), AuthTemplates.fake_actor(info.web, info.app),
       auth && AuthTemplates.actor(info.web, auth.key)},
      {Path.join(controllers, "dev_session_controller.ex"),
       AuthTemplates.fake_dev_session_controller(info.web, info.app, info.model),
       auth && AuthTemplates.dev_session_controller(info.web, info.app, info.model)},
      {Path.join(info.web_dir, "account_bar.ex"),
       AuthTemplates.fake_account_bar(info.web, info.app),
       auth && AuthTemplates.account_bar(info.web, info.app, account: auth.version >= 2)}
    ]

    for {path, fake, signed_in} <- files do
      cond do
        signed_in == nil ->
          App.write_new(path, fake)

        File.exists?(path) and same?(File.read!(path), fake) ->
          File.write!(path, signed_in)
          App.touched(path)
          Mix.shell().info([:green, "* replacing ", :reset, path, " (as written: now signed in)"])

        File.exists?(path) and not same?(File.read!(path), signed_in) ->
          Mix.shell().info([
            :yellow,
            "* exists ",
            :reset,
            path,
            " (yours, changed: compare it with what --auth writes, in deps/datumo_live's ",
            "Datumo.Live.AuthTemplates)"
          ])

        true ->
          App.write_new(path, signed_in)
      end
    end
  end

  # The same code, whatever the formatting.
  defp same?(a, b), do: String.replace(a, ~r/\s+/, "") == String.replace(b, ~r/\s+/, "")

  defp add_block(router, marker, block) do
    if router =~ marker do
      router
    else
      [head, tail] = split_last_end(router)
      head <> block <> tail
    end
  end

  defp install_auth(info, auth) do
    controllers = Path.join(info.web_dir, "controllers")

    App.write_new(
      Path.join(controllers, "session_controller.ex"),
      AuthTemplates.session_controller(info.web)
    )

    pages = Datumo.Live.AccountTemplates.pages(auth)
    links = if(pages.sign_up?, do: [:sign_up], else: []) ++ if(pages.v2?, do: [:reset], else: [])

    App.write_new(
      Path.join(controllers, "session_html.ex"),
      AuthTemplates.session_html(info.web, links)
    )

    if pages.sign_up? or pages.v2? do
      App.write_new(
        Path.join(controllers, "account_controller.ex"),
        Datumo.Live.AccountTemplates.controller(info.web, info.model, pages)
      )

      App.write_new(
        Path.join(controllers, "account_html.ex"),
        Datumo.Live.AccountTemplates.html(info.web, pages)
      )
    end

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

      router =
        add_block(
          router,
          AuthTemplates.router_marker(),
          AuthTemplates.router_block(info.web, info.app)
        )

      if pages.sign_up? or pages.v2?,
        do:
          add_block(
            router,
            Datumo.Live.AccountTemplates.router_marker(),
            Datumo.Live.AccountTemplates.router_block(info.web, pages)
          ),
        else: router
    end)

    App.update("config/dev.exs", fn config ->
      if config =~ "@example.test",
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

    if pages.sign_up?, do: Mix.shell().info("Anyone may create an account at /sign-up.")

    if auth.served != [] do
      Mix.shell().info(
        "Served for the account pages (the pack line's access:): " <> Enum.join(auth.served, ", ")
      )
    end

    if pages.v2? and wire_link(info) do
      Mix.shell().info("The pack's link/2 hook now makes the account pages' links.")
    end

    if pages.v2? do
      Mix.shell().info("""
      Model version 2: /account (a new password, signing out everywhere),
      /forgot-password, and the pages a mail's link leads to. In the pack's
      hooks: `def link(kind, token), do: #{info.web}.AccountController.link(kind, token)`.
      """)
    end
  end

  # The pack's `link/2` hook, while it's still the stub pack.install wrote:
  # the account pages' links.
  defp wire_link(info) do
    hooks = Path.join(["lib", info.app, "packs", "auth.ex"])
    stub = ~s|def link(_arg1, _arg2),\n    do: raise(Datumo.NotWritten, "link/2")|

    if File.exists?(hooks) and File.read!(hooks) =~ stub do
      App.update(hooks, fn source ->
        String.replace(
          source,
          stub,
          "def link(kind, token), do: #{info.web}.AccountController.link(kind, token)"
        )
      end)

      true
    else
      false
    end
  end

  # The router's source split before the module's last `end`.
  defp split_last_end(source) do
    case Regex.run(~r/\nend\s*\z/, source, return: :index) do
      [{at, _}] -> [binary_part(source, 0, at), binary_part(source, at, byte_size(source) - at)]
      nil -> Mix.raise("can't find the end of the router's module")
    end
  end
end
