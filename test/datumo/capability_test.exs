defmodule Datumo.CapabilityTest do
  use ExUnit.Case, async: false

  alias Datumo.Capability
  alias Datumo.CapApp

  @app :datumo

  setup do
    Application.delete_env(@app, Datumo.TestCap)
    System.delete_env("TESTCAP_KEY")
    System.delete_env("TESTCAP_ADAPTER")

    on_exit(fn ->
      Application.delete_env(@app, Datumo.TestCap)
      System.delete_env("TESTCAP_KEY")
      System.delete_env("TESTCAP_ADAPTER")
    end)

    Capability.put_app(@app)
    :ok
  end

  defp configure(config), do: Application.put_env(@app, Datumo.TestCap, config)

  describe "what an app uses" do
    test "a processor's call makes the app use the capability" do
      assert %{Datumo.TestCap => ["Datumo.CapApp.Pinger"]} = Capability.used(CapApp.Model)
    end

    test "a model that calls nothing uses nothing" do
      assert Capability.used(Datumo.Jobs.Model) == %{}
    end

    test "a pack version's requires: makes the app use it" do
      assert %{Datumo.TestCap => ["pack datumo.testpack v2"]} = Capability.used(CapApp.PackHost)
    end

    test "pack versions list requires and env" do
      assert Datumo.Pack.requires(Datumo.TestPack.NeedsCap, 2) == [
               {Datumo.TestCap, [contract: 2]}
             ]

      assert Datumo.Pack.requires(Datumo.TestPack.NeedsCap, 1) == []
      assert Datumo.Pack.env(Datumo.TestPack.NeedsCap, 2) == [TOKEN_SECRET: :generated_secret]
    end
  end

  describe "config" do
    test "reads {:env, …}, short adapter names and defaults" do
      System.put_env("TESTCAP_KEY", "k")
      System.put_env("TESTCAP_ADAPTER", "loud")
      configure(adapter: {:env, "TESTCAP_ADAPTER"}, api_key: {:env, "TESTCAP_KEY"}, from: "a@b")

      config = Capability.config(Datumo.TestCap)
      assert config[:adapter] == Datumo.TestCap.Loud
      assert config[:api_key] == "k"
      assert config[:cap] == 5
      assert Capability.enabled?(Datumo.TestCap)
      assert Capability.config_problems(Datumo.TestCap) == []
    end

    test "names the unset variable" do
      configure(adapter: Datumo.TestCap.Loud, api_key: {:env, "TESTCAP_KEY"}, from: "a@b")
      assert ["TESTCAP_KEY isn't set" <> _] = Capability.config_problems(Datumo.TestCap)
    end

    test "off asks for nothing else" do
      configure(adapter: "none", api_key: {:env, "TESTCAP_KEY"})
      refute Capability.enabled?(Datumo.TestCap)
      assert Capability.config_problems(Datumo.TestCap) == []
    end

    test "a wrong type is a problem" do
      configure(adapter: Datumo.TestCap.Loud, api_key: "k", from: "a@b", cap: "many")
      assert [problem] = Capability.config_problems(Datumo.TestCap)
      assert problem =~ "`cap:` is :integer"
    end
  end

  describe "checks" do
    test "used and not configured is a problem; configured passes" do
      assert [problem] = Capability.problems(CapApp.Model, @app)
      assert problem =~ "Datumo.TestCap is used (Datumo.CapApp.Pinger)"

      configure(adapter: Datumo.TestCap.Loud, api_key: "k", from: "a@b")
      assert Capability.problems(CapApp.Model, @app) == []
    end

    test "a decider calling a capability is a problem" do
      configure(adapter: Datumo.TestCap.Loud, api_key: "k", from: "a@b")
      assert [problem] = Capability.problems(CapApp.ImpureModel, @app)
      assert problem =~ "the decider Datumo.CapApp.ImpureDecider calls Datumo.TestCap"
    end

    test "a pack requiring another contract is a problem" do
      configure(adapter: Datumo.TestCap.Loud, api_key: "k", from: "a@b")
      assert Capability.problems(CapApp.PackHost, @app) == []
      assert [problem] = Capability.problems(CapApp.OldContractHost, @app)
      assert problem =~ "contract 1; the installed one has contract 2"
    end
  end

  describe "preflight" do
    test "refuses a used capability without config, or with a variable unset" do
      assert {[e], []} = Capability.preflight(CapApp.Model, @app)
      assert e =~ "has no `config :datumo, Datumo.TestCap`"

      configure(adapter: Datumo.TestCap.Loud, api_key: {:env, "TESTCAP_KEY"}, from: "a@b")

      assert {["TESTCAP_KEY isn't set" <> _], ["just so"]} =
               Capability.preflight(CapApp.Model, @app)
    end

    test "the capability's own errors refuse; off only warns" do
      configure(adapter: Datumo.TestCap.Loud, api_key: "k", from: "bad")
      assert {["from is bad"], _} = Capability.preflight(CapApp.Model, @app)

      configure(adapter: "none")
      assert {[], [off, "just so"]} = Capability.preflight(CapApp.Model, @app)
      assert off =~ "off here"
    end
  end

  describe "health and operator checks" do
    test "status shows each capability; live? gates" do
      configure(adapter: Datumo.TestCap.Loud, api_key: "k", from: "a@b")
      assert Capability.status(CapApp.Model) == %{"datumo.testcap" => %{cap: 5, on: true}}
      assert Capability.not_live(CapApp.Model) == []

      configure(adapter: Datumo.TestCap.Loud, api_key: "k", from: "dead")
      assert Capability.not_live(CapApp.Model) == ["datumo.testcap"]
    end

    test "check/2 prints a line per check" do
      configure(adapter: Datumo.TestCap.Loud, api_key: "k", from: "a@b")

      out = ExUnit.CaptureIO.capture_io(fn -> assert Capability.check(CapApp.Model) == :ok end)
      assert out =~ "ok    datumo.testcap: reach"

      out =
        ExUnit.CaptureIO.capture_io(fn ->
          assert Capability.check(CapApp.Model, fail: true) == :error
        end)

      assert out =~ "FAIL  datumo.testcap: reach: down"
    end
  end

  describe "mix datumo.capability.install" do
    @tag :tmp_dir
    test "writes dev, test and runtime config once", %{tmp_dir: dir} do
      File.cd!(dir, fn ->
        File.mkdir_p!("config")
        File.write!("config/dev.exs", "import Config\n")

        File.write!(
          "config/config.exs",
          "import Config\n\nimport_config \"\#{config_env()}.exs\"\n"
        )

        ExUnit.CaptureIO.capture_io(fn ->
          Mix.Tasks.Datumo.Capability.Install.run(["Datumo.TestCap"])
        end)

        dev = File.read!("config/dev.exs")
        assert dev =~ "config :datumo, Datumo.TestCap,\n  adapter: Datumo.TestCap.Loud,"
        assert File.read!("config/test.exs") =~ ~s(from: "test@localhost")
        runtime = File.read!("config/runtime.exs")
        assert runtime =~ "if config_env() == :prod do\n  config :datumo, Datumo.TestCap,"
        assert runtime =~ ~s(api_key: {:env, "TESTCAP_KEY"})

        out =
          ExUnit.CaptureIO.capture_io(fn ->
            Mix.Tasks.Datumo.Capability.Install.run(["Datumo.TestCap"])
          end)

        assert File.read!("config/config.exs") =~
                 "config :testlib, :client, Datumo.TestCap.Loud\n\nimport_config"

        assert File.read!("config/test.exs") =~ "config :testlib, :client, false"
        assert out =~ "already configures"
        assert out =~ "already sets :testlib client"
        assert File.read!("config/dev.exs") == dev
      end)
    end
  end

  test "the installer puts other apps' config before import_config, accents above or not" do
    existing =
      "# Configuración: aquí, sí.\nconfig :app, :x, 1\n\n# Import it. This must remain at the bottom\nimport_config \"#{"dev"}.exs\"\n"

    line = "config :swoosh, :api_client, false\n"

    assert Mix.Tasks.Datumo.Capability.Install.insert(existing, line) ==
             "# Configuración: aquí, sí.\nconfig :app, :x, 1\n\n# Import it. This must remain at the bottom\n\nconfig :swoosh, :api_client, false\n\nimport_config \"dev.exs\"\n"
  end
end
