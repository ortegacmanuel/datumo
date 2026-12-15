defmodule Mix.Tasks.Datumo.Install.Docs do
  @moduledoc false

  def short_doc, do: "Installs Datumo in a Phoenix app: the FACT store, the aliases, the rules"

  def example, do: "mix igniter.install datumo"

  def long_doc do
    """
    #{short_doc()}

    Run it with `#{example()}`, or `mix datumo.install` once Datumo is a
    dependency. It changes nothing that's already there, so it can run again.

    ## What it does

      * Adds `{:fact, "~> 0.4.2"}`: the app starts FACT itself.
      * In the app's `Application`: `Fact.Supervisor` with the store at
        `:fact_path`, `Datumo.App` (it runs every automation of the model;
        idle in tests), and `fact_db/0`, the id every slice's `Context`
        passes to Datumo.
      * `lib/<app>/model.ex`, the event model (`Datumo.Model`) with the store,
        empty until the first slice comes in (`mix datumo.gen.state_change`…).
      * Sets `:fact_path`: `data/fact_db` in dev, `data/test/fact_db` in test,
        `FACT_PATH` (or `/opt/<app>/data/fact_db`) in production.
      * The aliases: `datumo.setup` in `setup`, `test` and `phx.server`, so the
        store exists before anything reads it; `datumo.reset` first in `test`,
        so every run starts from an empty store; `dev`, the app with the IDE
        attached (`mix datumo.dev`).
      * `config :<app>, Datumo.Rules` with `model:`, what the Datumo tasks
        read, and `test/<app>/rules_test.exs`, the architecture rules
        (`Datumo.Rules`).
      * `test/<app>/model_test.exs`: every scenario of the model, as a test.
      * `priv/datumo/events.lock.json`: the deployed events, none yet
        (`mix datumo.freeze`).
      * `/data/` in `.gitignore`.
      * Datumo's block in `AGENTS.md` (`Datumo.Agents`): what an agent may
        write, and where the rules of the locked Datumo version are.
    """
  end
end

if Code.ensure_loaded?(Igniter) do
  defmodule Mix.Tasks.Datumo.Install do
    @shortdoc "#{__MODULE__.Docs.short_doc()}"
    @moduledoc __MODULE__.Docs.long_doc()

    use Igniter.Mix.Task

    @impl Igniter.Mix.Task
    def info(_argv, _composing_task) do
      %Igniter.Mix.Task.Info{group: :datumo, example: __MODULE__.Docs.example()}
    end

    @impl Igniter.Mix.Task
    def igniter(igniter) do
      app = Igniter.Project.Application.app_name(igniter)
      prefix = Igniter.Project.Module.module_name_prefix(igniter)

      igniter
      |> Igniter.Project.Deps.add_dep({:fact, "~> 0.4.2"}, on_exists: :skip)
      |> fact_path(app)
      |> model(app, prefix)
      |> children(app, prefix)
      |> fact_db(prefix)
      |> aliases()
      |> rules(app, prefix)
      |> gitignore()
      |> agents()
      # The model's DSL (`chapter`, `state_change`…) formats without parentheses.
      |> Igniter.Project.Formatter.import_dep(:datumo)
      |> Igniter.add_notice("""
      Datumo is installed. `mix setup` creates the FACT store; `mix test` runs
      the scenarios and the architecture rules. Add slices with
      `mix datumo.gen.state_change`, `…state_view` and `…automation`.
      """)
    end

    defp fact_path(igniter, app) do
      igniter
      |> Igniter.Project.Config.configure_new("dev.exs", app, [:fact_path], "data/fact_db")
      |> Igniter.Project.Config.configure_new("test.exs", app, [:fact_path], "data/test/fact_db")
      |> Igniter.Project.Config.configure_runtime_env(
        :prod,
        app,
        [:fact_path],
        {:code,
         Sourceror.parse_string!(~s|System.get_env("FACT_PATH") \|\| "/opt/#{app}/data/fact_db"|)},
        updater: &{:ok, &1}
      )
    end

    defp children(igniter, app, prefix) do
      fact =
        {Fact.Supervisor,
         {:code,
          Sourceror.parse_string!(
            ~s|[databases: [Application.get_env(#{inspect(app)}, :fact_path, "data/fact_db")]]|
          )}}

      datumo_app =
        {Datumo.App,
         {:code,
          Sourceror.parse_string!(
            "[model: #{inspect(Module.concat(prefix, Model))}, " <>
              "store: &#{inspect(Module.concat(prefix, Application))}.fact_db/0, " <>
              "config: Application.get_env(#{inspect(app)}, Datumo.App, [])]"
          )}}

      # Before the Endpoint, so nothing serves a request against a store that
      # isn't up. Igniter puts a new child first unless told otherwise.
      igniter
      |> Igniter.Project.Application.add_new_child(fact)
      |> Igniter.Project.Application.add_new_child(datumo_app, after: [Fact.Supervisor])
      # The processors make real calls: idle during the suite.
      |> Igniter.Project.Config.configure_new("test.exs", app, [Datumo.App, :start?], false)
    end

    defp model(igniter, app, prefix) do
      Igniter.create_new_file(
        igniter,
        "lib/#{app}/model.ex",
        """
        defmodule #{inspect(Module.concat(prefix, Model))} do
          @moduledoc \"""
          The event model: every slice, declared in the board's words
          (`Datumo.Model`), checked when it compiles. `Datumo.App` runs its
          automations.
          \"""
          use Datumo.Model,
            name: #{inspect(to_string(app))},
            store: {#{inspect(Module.concat(prefix, Application))}, :fact_db, []}
        end
        """,
        on_exists: :skip
      )
    end

    defp fact_db(igniter, prefix) do
      Igniter.Project.Module.find_and_update_module!(
        igniter,
        Module.concat(prefix, Application),
        fn zipper ->
          case Igniter.Code.Function.move_to_def(zipper, :fact_db, 0) do
            {:ok, _} ->
              {:ok, zipper}

            :error ->
              {:ok,
               Igniter.Code.Common.add_code(zipper, """
               @doc "The FACT database id, once the store can take an append."
               def fact_db, do: Datumo.Store.Fact.database_id!("fact_db")
               """)}
          end
        end
      )
    end

    defp aliases(igniter) do
      igniter
      |> Igniter.Project.TaskAliases.add_alias(:setup, ["deps.get", "datumo.setup"],
        if_exists: {:append, "datumo.setup"}
      )
      |> Igniter.Project.TaskAliases.add_alias(:test, ["datumo.reset", "datumo.setup", "test"],
        if_exists: {:prepend, "datumo.setup"}
      )
      |> Igniter.Project.TaskAliases.add_alias(:test, ["datumo.reset", "datumo.setup", "test"],
        if_exists: {:prepend, "datumo.reset"}
      )
      |> Igniter.Project.TaskAliases.add_alias(:"phx.server", ["datumo.setup", "phx.server"],
        if_exists: {:prepend, "datumo.setup"}
      )
      |> Igniter.Project.TaskAliases.add_alias(:dev, ["datumo.dev"], if_exists: :ignore)
    end

    defp rules(igniter, app, prefix) do
      igniter
      |> Igniter.Project.Config.configure_new(
        "config.exs",
        app,
        [Datumo.Rules, :model],
        Module.concat(prefix, Model)
      )
      |> Igniter.Project.Config.configure_new("config.exs", app, [Datumo.Rules, :domain], [])
      |> Igniter.Project.Config.configure_new("config.exs", app, [Datumo.Rules, :pending], [])
      |> Igniter.create_new_file(
        "test/#{app}/rules_test.exs",
        """
        defmodule #{inspect(Module.concat(prefix, RulesTest))} do
          use Datumo.Rules.Test, app: #{inspect(app)}
        end
        """,
        on_exists: :skip
      )
      |> Igniter.create_new_file(
        "test/#{app}/model_test.exs",
        """
        defmodule #{inspect(Module.concat(prefix, ModelTest))} do
          # Every scenario of the model, as a test.
          use Datumo.Model.Test, model: #{inspect(Module.concat(prefix, Model))}
        end
        """,
        on_exists: :skip
      )
      # The deployed events: none yet (`mix datumo.freeze`).
      |> Igniter.create_new_file(
        "priv/datumo/events.lock.json",
        ~s|{\n  "datumo_events_lock": 1,\n  "events": {}\n}\n|,
        on_exists: :skip
      )
    end

    # What an agent may write, and where the locked version's rules are.
    defp agents(igniter) do
      Igniter.create_or_update_file(igniter, "AGENTS.md", Datumo.Agents.put(nil), fn source ->
        Rewrite.Source.update(
          source,
          :content,
          Datumo.Agents.put(Rewrite.Source.get(source, :content))
        )
      end)
    end

    defp gitignore(igniter) do
      Igniter.create_or_update_file(igniter, ".gitignore", "/data/\n", fn source ->
        content = Rewrite.Source.get(source, :content)

        if content =~ ~r{^/?data/?$}m,
          do: source,
          else:
            Rewrite.Source.update(
              source,
              :content,
              String.trim_trailing(content) <> "\n\n# The FACT store.\n/data/\n"
            )
      end)
    end
  end
else
  defmodule Mix.Tasks.Datumo.Install do
    @shortdoc "#{__MODULE__.Docs.short_doc()} | Install `igniter` to use"
    @moduledoc __MODULE__.Docs.long_doc()

    use Mix.Task

    @impl Mix.Task
    def run(_argv) do
      Mix.shell().error("""
      The task 'datumo.install' requires igniter. Add it and run again:

          #{__MODULE__.Docs.example()}

      See https://hexdocs.pm/igniter/readme.html#installation
      """)

      exit({:shutdown, 1})
    end
  end
end
