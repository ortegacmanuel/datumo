defmodule Mix.Tasks.Datumo.New do
  @shortdoc "Creates a new Datumo app, its event model empty"
  @moduledoc """
  Creates a new Datumo app: the skeleton and the infrastructure every Datumo
  app needs, and no slices. The model is empty; slices come in through
  `mix datumo.gen.state_change`, `…state_view` and `…automation`.

      mix archive.install hex datumo_new
      mix datumo.new library
      cd library && mix test

  Everything is on unless you turn it off:

    * The FACT event store (files, no database), started by the app, with
      its path per environment, and `/data/` ignored by git.
    * `lib/<app>/model.ex`, empty, and `lib/<app>/identity.ex`, a starting
      point for who may call what.
    * Tests: every scenario of the model, and the architecture rules.
    * `priv/datumo/events.lock.json`, the deployed events (none yet).
    * Aliases: the store made before anything reads it; the test store
      emptied before each run.
    * Phoenix (`--no-phoenix` for a supervised app without it). Phoenix's
      files come from `mix phx.new <app> --no-ecto --no-mailer
      --no-dashboard`: the `phx_new` archive must be installed.
    * `Datumo.Web`, the model as JSON with its OpenAPI (`--no-web`).
    * `Datumo.MCP`, the model as MCP tools (`--no-mcp`).
    * CI: `mix test`, `mix datumo.check`, `mix datumo.freeze --check`
      (`--no-ci`).
    * `AGENTS.md` with Datumo's block: what an agent may write (a slice's
      leaves), and where the rules of the app's Datumo version are
      (`deps/datumo/usage-rules.md`). With Phoenix, the block goes into the
      `AGENTS.md` Phoenix writes. `--no-agents` leaves out both.
    * The deploy recipe (`mix datumo.gen.deploy`, with Phoenix): a VPS
      prepared once with `mix datumo.deploy.setup`, then every push to
      `main` deploys (`--no-deploy`).
    * Pages over the model (datumo_live, with Phoenix; `--no-live`): its
      design system, a page per slice (`mix datumo.live.gen.page`), a
      home per actor, and fake accounts in development before anyone
      signs in.

  Sign-in, when the app is ready for it or from the start:

    * `--auth admin,member`: datumo_auth with these roles (model version 2)
      and datumo_mail: accounts, sign-in, invitations, password resets,
      the account pages. Datumo's guide «People and sign-in».

  Other options:

    * `--app` and `--module`: the OTP app's name and the base module, when
      not the path's.
    * `--install` / `--no-install`: fetch the dependencies without asking,
      or don't.
    * `--datumo-path PATH`: Datumo as a path dependency (working on Datumo).

  The app depends on the Datumo this archive was released with (both have
  the same version).
  """
  use Mix.Task

  @switches [
    app: :string,
    module: :string,
    phoenix: :boolean,
    web: :boolean,
    mcp: :boolean,
    ci: :boolean,
    agents: :boolean,
    install: :boolean,
    deploy: :boolean,
    live: :boolean,
    auth: :string,
    datumo_path: :string
  ]

  @impl true
  def run(args) do
    {opts, argv} = OptionParser.parse!(args, strict: @switches)

    path =
      case argv do
        [path] ->
          path

        _ ->
          Mix.raise(
            "mix datumo.new PATH [--no-phoenix] [--no-web] [--no-mcp] [--no-ci] [--no-agents] [--no-deploy]"
          )
      end

    app = opts[:app] || Path.basename(Path.expand(path))

    unless app =~ ~r/^[a-z][a-z0-9_]*$/ do
      Mix.raise(
        "#{inspect(app)} isn't an app name: lower case letters, digits and _, starting with a letter (or --app)"
      )
    end

    mod = opts[:module] || Macro.camelize(app)

    unless mod =~ ~r/^[A-Z]\w*(\.[A-Z]\w*)*$/ do
      Mix.raise("#{inspect(mod)} isn't a module name (--module)")
    end

    if File.exists?(path) and File.ls!(path) != [] do
      Mix.raise("#{path} exists and isn't empty")
    end

    phoenix? = Keyword.get(opts, :phoenix, true)
    live? = Keyword.get(opts, :live, phoenix?)

    if (live? or opts[:auth]) and not phoenix?,
      do: Mix.raise("--live and --auth are pages: they need Phoenix (no --no-phoenix)")

    a =
      DatumoNew.assigns(
        app: app,
        module: mod,
        phoenix: Keyword.get(opts, :phoenix, true),
        web: Keyword.get(opts, :web, true),
        mcp: Keyword.get(opts, :mcp, true),
        ci: Keyword.get(opts, :ci, true),
        agents: Keyword.get(opts, :agents, true),
        live: live?,
        auth: opts[:auth],
        datumo_path: opts[:datumo_path]
      )

    if a.phoenix, do: phoenix!(path, a), else: write(path, DatumoNew.bare_files(a))
    write(path, DatumoNew.common_files(a))
    if a.agents, do: agents(path)

    installed? =
      case Keyword.fetch(opts, :install) do
        {:ok, install} -> install
        :error -> Mix.shell().yes?("\nFetch and install dependencies?")
      end

    deploy? = a.phoenix and Keyword.get(opts, :deploy, true)
    if installed?, do: install(path, deploy?, a)
    next_steps(path, a, installed?, deploy?)
  end

  defp phoenix!(path, a) do
    version =
      case System.cmd("mix", ["phx.new", "--version"], stderr_to_stdout: true) do
        {out, 0} ->
          String.trim(out)

        _ ->
          Mix.raise("""
          Phoenix's files come from mix phx.new, and it isn't installed:

              mix archive.install hex phx_new

          or make the app without Phoenix: mix datumo.new #{path} --no-phoenix
          """)
      end

    Mix.shell().info([:green, "* running ", :reset, "mix phx.new (#{version})"])

    args =
      [path, "--app", a.app, "--module", a.mod] ++
        ~w(--no-ecto --no-mailer --no-dashboard --no-install) ++
        if(a.agents, do: [], else: ["--no-agents-md"])

    case System.cmd("mix", ["phx.new" | args], stderr_to_stdout: true) do
      {_, 0} -> :ok
      {out, _} -> Mix.raise("mix phx.new failed:\n" <> out)
    end

    for {file, patch} <- DatumoNew.phoenix_patches(a) do
      full = Path.join(path, file)

      case patch.(File.read!(full)) do
        {:ok, source} ->
          File.write!(full, source)
          Mix.shell().info([:green, "* updating ", :reset, full])

        {:error, what} ->
          Mix.raise("""
          #{file}, as #{version} wrote it, isn't as datumo.new #{DatumoNew.version()} expects: #{what}.
          The app at #{path} is incomplete. Make it with --no-phoenix, or with the
          phx_new datumo.new knows, and report it.
          """)
      end
    end
  end

  # Into Phoenix's AGENTS.md, or a new one.
  defp agents(root) do
    full = Path.join(root, "AGENTS.md")
    existing = if File.exists?(full), do: File.read!(full)
    File.write!(full, DatumoNew.put_agents(existing))
    Mix.shell().info([:green, if(existing, do: "* updating ", else: "* creating "), :reset, full])
  end

  defp write(root, files) do
    for {file, source} <- files do
      full = Path.join(root, file)
      File.mkdir_p!(Path.dirname(full))
      File.write!(full, source)
      Mix.shell().info([:green, "* creating ", :reset, full])
    end
  end

  defp install(path, deploy?, a) do
    steps =
      [["deps.get"]] ++
        if(a.auth,
          do: [
            ["datumo.capability.install", "Datumo.Mail"],
            ["datumo.pack.install", "Datumo.Auth", "--version", "2", "--set", "roles=" <> a.auth]
          ],
          else: []
        ) ++
        cond do
          a.auth -> [["datumo.live.install", "--auth"]]
          a.live -> [["datumo.live.install"]]
          true -> []
        end ++
        [["format"]] ++ if(deploy?, do: [["datumo.gen.deploy"]], else: [])

    for args <- steps do
      Mix.shell().info([:green, "* running ", :reset, "mix #{Enum.join(args, " ")}"])

      case System.cmd("mix", args, cd: path, stderr_to_stdout: true) do
        {_, 0} -> :ok
        {out, _} -> Mix.raise("mix #{Enum.join(args, " ")} failed in #{path}:\n" <> out)
      end
    end
  end

  defp next_steps(path, a, installed?, deploy?) do
    deploy =
      cond do
        deploy? and installed? ->
          "\n    To deploy (a VPS, then every push to main): deploy/README.md\n"

        deploy? ->
          "\n    To deploy (a VPS, then every push to main): mix datumo.gen.deploy, then deploy/README.md\n"

        true ->
          ""
      end

    Mix.shell().info("""

    #{a.title} is ready: a Datumo app with an empty model (lib/#{a.app}/model.ex).

        cd #{path}
        #{if installed?, do: "", else: "mix deps.get\n    "}mix setup
        mix test

    Then the first slice:

        mix datumo.gen.state_change "Add book" --chapter "Lending" \\
          --command "AddBook book_id:string title:string" \\
          --event "BookAdded book_id:string:tag title:string" \\
          --access member
    #{pages(a, installed?)}#{deploy}
    """)
  end

  defp pages(a, installed?) do
    install =
      cond do
        installed? ->
          ""

        a.auth ->
          "\n    First: mix datumo.capability.install Datumo.Mail, mix datumo.pack.install Datumo.Auth --version 2 --set roles=#{a.auth}, mix datumo.live.install --auth.\n"

        a.live ->
          "\n    First: mix datumo.live.install.\n"

        true ->
          ""
      end

    cond do
      a.auth ->
        install <>
          """

              and its page: mix datumo.live.gen.page "Add book". People sign in
              at /sign-in (in development, the bar at the top); the pack's hooks
              to write are in lib/#{a.app}/packs/auth.ex (mix datumo.check names them).
          """

      a.live ->
        install <>
          """

              and its page: mix datumo.live.gen.page "Add book". In development,
              act as anyone from the bar at the top; sign-in comes later
              (Datumo's guide «People and sign-in»).
          """

      true ->
        ""
    end
  end
end
