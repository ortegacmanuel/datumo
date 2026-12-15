defmodule DatumoNew do
  @moduledoc """
  What `mix datumo.new` writes. With Phoenix, `mix phx.new` makes the app and
  this adds Datumo to it, at points of its files it checks are there; without,
  the templates here make the whole app.
  """

  @version Mix.Project.config()[:version]
  @root Path.expand("../templates", __DIR__)

  # Embedded: an archive carries only compiled code.
  @templates (for path <- Path.wildcard(Path.join(@root, "**/*"), match_dot: true),
                  File.regular?(path) do
                @external_resource path
                {Path.relative_to(path, @root), File.read!(path)}
              end)
             |> Map.new()

  def version, do: @version

  @doc "The assigns every template gets."
  def assigns(opts) do
    app = Keyword.fetch!(opts, :app)

    %{
      app: app,
      mod: Keyword.fetch!(opts, :module),
      title: app |> String.replace("_", " ") |> String.capitalize(),
      phoenix: Keyword.fetch!(opts, :phoenix),
      web: Keyword.fetch!(opts, :web),
      mcp: Keyword.fetch!(opts, :mcp),
      ci: Keyword.fetch!(opts, :ci),
      agents: Keyword.get(opts, :agents, true),
      datumo_dep: datumo_dep(opts[:datumo_path]),
      live: Keyword.get(opts, :live, false),
      auth: opts[:auth],
      extra_deps: extra_deps(opts),
      elixir: System.version() |> Version.parse!() |> then(&"#{&1.major}.#{&1.minor}"),
      otp: System.otp_release()
    }
  end

  defp datumo_dep(nil), do: ~s|{:datumo, "~> #{@version}"}|
  defp datumo_dep(path), do: ~s|{:datumo, path: #{inspect(Path.expand(path))}, override: true}|

  # datumo_live (`--live`), datumo_auth and datumo_mail (`--auth`): from Hex,
  # or beside Datumo with `--datumo-path`.
  defp extra_deps(opts) do
    path = opts[:datumo_path] && Path.expand(opts[:datumo_path])

    dep = fn name, dir, version ->
      if path,
        do: ~s|{:#{name}, path: #{inspect(Path.join(path, dir))}}|,
        else: ~s|{:#{name}, "#{version}"}|
    end

    live =
      if opts[:live] || opts[:auth],
        do: [
          {"Pages over the model, and who is calling.", dep.(:datumo_live, "live", "~> 0.1.6")}
        ],
        else: []

    auth =
      if opts[:auth],
        do: [
          {"Accounts, sign-in, sessions and roles, as slices of the model.",
           dep.(:datumo_auth, "packs/auth", "~> 0.1.5")},
          {"Sending mail (invitations, password resets).",
           dep.(:datumo_mail, "capabilities/mail", "~> 0.1")}
        ],
        else: []

    live ++ auth
  end

  @doc "The extra dependencies' lines, each with its comment."
  def extra_deps_lines(a, indent) do
    Enum.map_join(a.extra_deps, "", fn {comment, dep} ->
      "#{indent}# #{comment}\n#{indent}#{dep},\n"
    end)
  end

  @doc "Renders the template `name` with `assigns`."
  def render(name, assigns) do
    template = Map.fetch!(@templates, name)

    template
    |> EEx.eval_string([assigns: Map.to_list(assigns)], file: name)
    # What a condition leaves: no runs of blank lines, one newline at the end.
    |> String.replace(~r/\n{3,}/, "\n\n")
    |> String.trim_trailing()
    |> Kernel.<>("\n")
  end

  @doc "The files without Phoenix: `{path, source}`."
  def bare_files(a) do
    [
      {"mix.exs", "bare/mix.exs"},
      {".formatter.exs", "bare/formatter.exs"},
      {".gitignore", "bare/gitignore"},
      {"config/config.exs", "bare/config/config.exs"},
      {"config/dev.exs", "bare/config/dev.exs"},
      {"config/test.exs", "bare/config/test.exs"},
      {"config/runtime.exs", "bare/config/runtime.exs"},
      {"lib/#{a.app}.ex", "bare/lib/app.ex"},
      {"lib/#{a.app}/application.ex", "bare/lib/app/application.ex"},
      {"test/test_helper.exs", "bare/test/test_helper.exs"}
    ]
    |> Enum.map(fn {path, name} -> {path, render(name, a)} end)
    |> Kernel.++([{"README.md", "# #{a.title}\n\n" <> render("common/readme_section.md", a)}])
  end

  @doc "The files every Datumo app has: `{path, source}`."
  def common_files(a) do
    [
      {"lib/#{a.app}/model.ex", "common/model.ex"},
      {"lib/#{a.app}/identity.ex", "common/identity.ex"},
      {"test/#{a.app}/model_test.exs", "common/model_test.exs"},
      {"test/#{a.app}/rules_test.exs", "common/rules_test.exs"},
      {"priv/datumo/events.lock.json", "common/events.lock.json"}
    ]
    |> Kernel.++(if a.ci, do: [{".github/workflows/ci.yml", "common/ci.yml"}], else: [])
    |> Enum.map(fn {path, name} -> {path, render(name, a)} end)
  end

  ## AGENTS.md

  # A copy of `Datumo.Agents` (the archive has no dependencies). Datumo's
  # tests hold the two together.

  @start "<!-- datumo-start -->"
  @stop "<!-- datumo-end -->"
  @region_start "<!-- usage-rules-start -->"
  @region_stop "<!-- usage-rules-end -->"

  @doc "Datumo's block for `AGENTS.md`, markers included."
  def agents_block, do: Map.fetch!(@templates, "common/agents_block.md")

  @doc "`content` (an `AGENTS.md`, or `nil`) with Datumo's block in its place."
  def put_agents(nil), do: agents_region()

  def put_agents(content) when is_binary(content) do
    block = agents_block()

    cond do
      String.contains?(content, @start) and String.contains?(content, @stop) ->
        [before, rest] = String.split(content, @start, parts: 2)
        [_old, rest] = String.split(rest, @stop, parts: 2)
        before <> String.trim_trailing(block, "\n") <> rest

      String.contains?(content, @region_stop) ->
        [before, rest] = String.split(content, @region_stop, parts: 2)
        String.trim_trailing(before) <> "\n\n" <> block <> "\n" <> @region_stop <> rest

      true ->
        String.trim_trailing(content) <> "\n\n" <> agents_region()
    end
  end

  defp agents_region,
    do: @region_start <> "\n\n" <> agents_block() <> "\n" <> @region_stop <> "\n"

  ## Datumo on a `mix phx.new` app

  @doc """
  The changes to a `mix phx.new … --no-ecto --no-mailer --no-dashboard` app:
  `{path, fun}`, each fun from the file's source to `{:ok, source}` or
  `{:error, what}` (the file isn't as expected).
  """
  def phoenix_patches(a) do
    [
      {"mix.exs", &mix_exs(&1, a)},
      {"lib/#{a.app}/application.ex", &application(&1, a)},
      {"config/config.exs", &config(&1, a)},
      {"config/dev.exs", &append(&1, dev_config(a))},
      {"config/test.exs", &append(&1, test_config(a))},
      {"config/runtime.exs", &runtime(&1, a)},
      {"lib/#{a.app}_web/router.ex", &router(&1, a)},
      {".formatter.exs",
       &replace(&1, "import_deps: [:phoenix]", "import_deps: [:datumo, :ecto, :phoenix]")},
      {".gitignore", &append(&1, "\n# The FACT store.\n/data/\n")},
      {"README.md", &append(&1, "\n" <> render("common/readme_section.md", a))}
    ]
  end

  defp mix_exs(source, a) do
    deps = """
      defp deps do
        [
          # The framework: the model, its slices, scenarios, transports.
          #{a.datumo_dep},
    #{extra_deps_lines(a, "      ")}          # The event store: files, no database.
          {:fact, "~> 0.4.2"},
          # Commands are Ecto embedded schemas, and forms over them: cast and
          # validated, no database.
          {:ecto, "~> 3.12"},
          {:phoenix_ecto, "~> 4.5"},
    """

    aliases = """
          # Every run starts from an empty test store.
          test: ["datumo.reset", "datumo.setup", "test"],
          # The store exists before the server reads it.
          "phx.server": ["datumo.setup", "phx.server"],
          # The app and the Datumo IDE attached to it.
          dev: ["datumo.dev"],
    """

    with :ok <- absent(source, ~r/^\s+test: \[/m, "a `test` alias"),
         {:ok, source} <- replace(source, "  defp deps do\n    [\n", deps),
         {:ok, source} <-
           replace(source, ~s|setup: ["deps.get", |, ~s|setup: ["deps.get", "datumo.setup", |) do
      after_line(source, ~s|setup: ["deps.get", "datumo.setup", |, aliases)
    end
  end

  defp application(source, a) do
    children = """
          # The event store: files, no database. Before the Endpoint, so
          # nothing serves a request against a store that isn't up.
          {Fact.Supervisor,
           databases: [Application.get_env(:#{a.app}, :fact_path, "data/fact_db")]},
          # The automations of the model, each a `Datumo.Processor`.
          {Datumo.App,
           model: #{a.mod}.Model,
           store: &fact_db/0,
           config: Application.get_env(:#{a.app}, Datumo.App, [])},
    """

    fact_db = """
      @doc "The FACT database id, once the store can take an append."
      def fact_db, do: Datumo.Store.Fact.database_id!("fact_db")

    """

    anchor = "      # Start to serve requests, typically the last entry\n"

    with {:ok, source} <- replace(source, anchor, children <> anchor) do
      before = "  # Tell Phoenix to update the endpoint configuration\n"
      replace(source, before, fact_db <> before)
    end
  end

  defp config(source, a) do
    rules = """
    # The architecture rules (`Datumo.Rules`) and what the Datumo tasks read:
    # `model:` is the event model.
    config :#{a.app}, Datumo.Rules, model: #{a.mod}.Model

    """

    anchor = "# Import environment specific config."
    replace(source, anchor, rules <> anchor)
  end

  defp dev_config(a) do
    """

    # The event store, under the project (`/data/` is ignored by git).
    config :#{a.app}, fact_path: "data/fact_db"
    """ <>
      if a.web or a.mcp,
        do: """

        # A token for trying the API in development (`#{a.mod}.Identity`).
        config :#{a.app}, :api_token, "dev-token"
        """,
        else: ""
  end

  defp test_config(a) do
    """

    # Its own store, emptied before every run (the `test` alias).
    config :#{a.app}, fact_path: "data/test/fact_db"

    # The scenarios run in memory; the automations don't run in the background.
    config :#{a.app}, Datumo.App, start?: false
    """
  end

  defp runtime(source, a) do
    lines =
      ~s|  config :#{a.app}, :fact_path, System.get_env("FACT_PATH") \|\| "/opt/#{a.app}/data/fact_db"\n| <>
        if(a.web or a.mcp,
          do:
            ~s|  config :#{a.app}, :api_token, System.get_env("#{String.upcase(a.app)}_API_TOKEN")\n|,
          else: ""
        ) <> "\n"

    after_line(source, "if config_env() == :prod do", lines)
  end

  defp router(source, a) do
    web =
      if a.web,
        do: """

          # The model as JSON, checked as any caller is (`#{a.mod}.Identity`).
          scope "/" do
            pipe_through :api

            forward "/api", Datumo.Web,
              model: #{a.mod}.Model,
              openapi: [security_schemes: %{"bearer" => %{"type" => "http", "scheme" => "bearer"}}],
              # A page to try the API (/api/docs), in development.
              docs: Application.compile_env(:#{a.app}, :dev_routes, false)
          end
        """,
        else: ""

    mcp =
      if a.mcp,
        do: """

          # The model as MCP tools (`Datumo.MCP`), checked the same way.
          forward "/mcp", Datumo.MCP.Plug, model: #{a.mod}.Model
        """,
        else: ""

    case String.split(String.trim_trailing(source), "\n") |> Enum.split(-1) do
      {lines, ["end"]} -> {:ok, Enum.join(lines, "\n") <> "\n" <> web <> mcp <> "end\n"}
      _ -> {:error, "the router doesn't end with the module's `end`"}
    end
  end

  ## Edits that say what they didn't find

  defp replace(source, anchor, new) do
    if String.contains?(source, anchor),
      do: {:ok, String.replace(source, anchor, new, global: false)},
      else: {:error, "no #{inspect(anchor)}"}
  end

  defp after_line(source, anchor, new) do
    lines = String.split(source, "\n")

    case Enum.find_index(lines, &String.contains?(&1, anchor)) do
      nil ->
        {:error, "no line with #{inspect(anchor)}"}

      i ->
        {before, rest} = Enum.split(lines, i + 1)

        {:ok,
         Enum.join(before, "\n") <>
           "\n" <> String.trim_trailing(new, "\n") <> "\n" <> Enum.join(rest, "\n")}
    end
  end

  defp append(source, text), do: {:ok, String.trim_trailing(source) <> "\n" <> text}

  defp absent(source, regex, what) do
    if Regex.match?(regex, source), do: {:error, "#{what} already"}, else: :ok
  end
end
