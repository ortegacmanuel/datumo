defmodule Mix.Tasks.Datumo.InstallTest do
  use ExUnit.Case, async: true

  import Igniter.Test

  # Checked by hand on a real `mix phx.new` app as well: it compiles, `mix test`
  # creates the store and passes the rules, and the app appends through
  # `fact_db/0`.

  defp installed do
    phx_test_project() |> Igniter.compose_task("datumo.install", [])
  end

  test "the store starts with the app, before the Endpoint" do
    installed()
    |> assert_has_patch("lib/test/application.ex", """
    + |      {Fact.Supervisor, [databases: [Application.get_env(:test, :fact_path, "data/fact_db")]]},
    + |      {Datumo.App,
    + |       [
    + |         model: Test.Model,
    + |         store: &Test.Application.fact_db/0,
    + |         config: Application.get_env(:test, Datumo.App, [])
    + |       ]},
    """)
    |> assert_has_patch("lib/test/application.ex", """
    + |  def fact_db, do: Datumo.Store.Fact.database_id!("fact_db")
    """)
  end

  test "an empty model, and its automations idle in tests" do
    installed()
    |> assert_creates("lib/test/model.ex")
    |> assert_has_patch("config/test.exs", """
    + |config :test, Datumo.App, start?: false
    """)
  end

  test "an existing model is left alone" do
    phx_test_project()
    |> Igniter.create_new_file("lib/test/model.ex", "defmodule Test.Model do\nend\n")
    |> apply_igniter!()
    |> Igniter.compose_task("datumo.install", [])
    |> refute_creates("lib/test/model.ex")
  end

  test "the store path per environment" do
    installed()
    |> assert_has_patch("config/test.exs", """
    + |config :test, fact_path: "data/test/fact_db"
    """)
    |> assert_has_patch("config/runtime.exs", """
    + |  config :test, fact_path: System.get_env("FACT_PATH") || "/opt/test/data/fact_db"
    """)
  end

  test "the aliases create the store, and reset it before tests" do
    igniter = installed() |> apply_igniter!()
    mix_exs = igniter.rewrite |> Rewrite.source!("mix.exs") |> Rewrite.Source.get(:content)

    # Prepended to the test alias that's there (this one, Phoenix's with Ecto).
    assert mix_exs =~ ~r/test: \[\s*"datumo.reset",\s*"datumo.setup",/
    assert mix_exs =~ ~s("phx.server": ["datumo.setup", "phx.server"])
    assert mix_exs =~ ~s(dev: ["datumo.dev"])
    assert mix_exs =~ ~r/setup: \[[^\]]*"datumo.setup"/
    assert mix_exs =~ ~s({:fact, "~> 0.4.2"})
  end

  test "the rules: config with the model, and one test file" do
    installed()
    |> assert_has_patch("config/config.exs", """
    + |config :test, Datumo.Rules, model: Test.Model, domain: [], pending: []
    """)
    |> assert_creates("test/test/rules_test.exs", """
    defmodule Test.RulesTest do
      use Datumo.Rules.Test, app: :test
    end
    """)
  end

  test "the scenarios as tests, and an empty events lock" do
    installed()
    |> assert_creates("test/test/model_test.exs", """
    defmodule Test.ModelTest do
      # Every scenario of the model, as a test.
      use Datumo.Model.Test, model: Test.Model
    end
    """)
    |> assert_creates("priv/datumo/events.lock.json", """
    {
      "datumo_events_lock": 1,
      "events": {}
    }
    """)
  end

  test "the formatter knows the model's DSL" do
    installed()
    |> assert_has_patch(".formatter.exs", """
    + |  import_deps: [:datumo, :ecto, :ecto_sql, :phoenix],
    """)
  end

  test "Datumo's block in AGENTS.md" do
    igniter = installed() |> apply_igniter!()
    content = igniter.rewrite |> Rewrite.source!("AGENTS.md") |> Rewrite.Source.get(:content)
    assert content =~ "<!-- datumo-start -->"
    assert content =~ "deps/datumo/usage-rules.md"
    assert Datumo.Agents.current?(content)
  end

  test "a second run changes nothing" do
    installed()
    |> apply_igniter!()
    |> Igniter.compose_task("datumo.install", [])
    |> assert_unchanged()
  end
end
