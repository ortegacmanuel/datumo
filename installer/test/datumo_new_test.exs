defmodule DatumoNewTest do
  use ExUnit.Case, async: false

  @flags for phoenix <- [true, false],
             web <- [true, false],
             mcp <- [true, false],
             ci <- [true, false],
             do: [phoenix: phoenix, web: web, mcp: mcp, ci: ci]

  # As the app's formatter has it: Datumo's DSL without parentheses.
  @format [locals_without_parens: [chapter: 2, state_change: 2, command: 1, decider: 1]]

  defp assigns(flags), do: DatumoNew.assigns([app: "shelf", module: "Shelf"] ++ flags)

  defp tmp(name) do
    dir = Path.join(System.tmp_dir!(), "datumo_new_#{name}_#{System.unique_integer([:positive])}")
    File.rm_rf!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    dir
  end

  defp elixir?(path), do: Path.extname(path) in [".ex", ".exs"]

  test "every file, for every combination of flags, parses and is formatted" do
    for flags <- @flags do
      a = assigns(flags)
      files = DatumoNew.common_files(a) ++ if(a.phoenix, do: [], else: DatumoNew.bare_files(a))

      for {path, source} <- files, elixir?(path) do
        assert {:ok, _} = Code.string_to_quoted(source), "#{path} #{inspect(flags)} doesn't parse"
        formatted = IO.iodata_to_binary(Code.format_string!(source, @format)) <> "\n"
        assert formatted == source, "#{path} #{inspect(flags)} isn't formatted:\n#{source}"
      end
    end
  end

  test "the app depends on the Datumo of the same version, or a path" do
    a = assigns(phoenix: false, web: true, mcp: true, ci: true)
    assert a.datumo_dep == ~s|{:datumo, "~> #{DatumoNew.version()}"}|

    a =
      DatumoNew.assigns(
        app: "shelf",
        module: "Shelf",
        phoenix: false,
        web: true,
        mcp: true,
        ci: true,
        datumo_path: "/x/datumo"
      )

    assert a.datumo_dep == ~s|{:datumo, path: "/x/datumo", override: true}|
  end

  test "transports only when asked: deps, children, identify/1" do
    none =
      Map.new(
        DatumoNew.bare_files(assigns(phoenix: false, web: false, mcp: false, ci: true)) ++
          DatumoNew.common_files(assigns(phoenix: false, web: false, mcp: false, ci: true))
      )

    refute none["mix.exs"] =~ ":bandit"
    refute none["lib/shelf/application.ex"] =~ "Datumo.Web"
    refute none["lib/shelf/identity.ex"] =~ "def identify"

    both =
      Map.new(
        DatumoNew.bare_files(assigns(phoenix: false, web: true, mcp: true, ci: true)) ++
          DatumoNew.common_files(assigns(phoenix: false, web: true, mcp: true, ci: true))
      )

    assert both["mix.exs"] =~ ":bandit"
    assert both["lib/shelf/application.ex"] =~ "Datumo.MCP.Plug"
    assert both["lib/shelf/identity.ex"] =~ "def identify"
  end

  test "an empty events lock Datumo reads" do
    {_, lock} =
      Enum.find(
        DatumoNew.common_files(assigns(phoenix: false, web: true, mcp: true, ci: true)),
        &(elem(&1, 0) =~ "events.lock")
      )

    assert lock =~ ~s|"datumo_events_lock": 1|
    assert lock =~ ~s|"events": {}|
  end

  describe "on a mix phx.new app" do
    setup do
      case System.cmd("mix", ["phx.new", "--version"], stderr_to_stdout: true) do
        {_, 0} -> :ok
        _ -> {:skip, "phx_new isn't installed"}
      end
    end

    test "every patch finds its place, and the result parses" do
      dir = tmp("phx")

      {_, 0} =
        System.cmd(
          "mix",
          ~w(phx.new #{dir}/shelf --no-ecto --no-mailer --no-dashboard --no-install),
          stderr_to_stdout: true
        )

      for flags <- [[web: true, mcp: true], [web: false, mcp: false]] do
        a = assigns([phoenix: true, ci: true] ++ flags)

        for {file, patch} <- DatumoNew.phoenix_patches(a) do
          source = File.read!(Path.join([dir, "shelf", file]))
          assert {:ok, patched} = patch.(source), "#{file}: #{inspect(patch.(source))}"

          if elixir?(file),
            do: assert({:ok, _} = Code.string_to_quoted(patched), "#{file} doesn't parse")
        end
      end
    end

    test "Datumo's block goes into Phoenix's AGENTS.md, inside its region" do
      dir = tmp("phx_agents")

      {_, 0} =
        System.cmd(
          "mix",
          ~w(phx.new #{dir}/shelf --no-ecto --no-mailer --no-dashboard --no-install),
          stderr_to_stdout: true
        )

      phoenix = File.read!(Path.join([dir, "shelf", "AGENTS.md"]))
      agents = DatumoNew.put_agents(phoenix)

      assert agents =~ "<!-- phoenix:elixir-start -->"
      assert agents =~ ~r/<!-- datumo-end -->\n\n<!-- usage-rules-end -->\n*\z/
      assert DatumoNew.put_agents(agents) == agents
    end

    test "a patch that doesn't find its place says what" do
      a = assigns(phoenix: true, web: true, mcp: true, ci: true)
      {_, patch} = Enum.find(DatumoNew.phoenix_patches(a), &(elem(&1, 0) == "mix.exs"))
      assert {:error, "no \"  defp deps do\\n    [\\n\""} = patch.("defmodule X do\nend\n")
    end
  end

  describe "a whole app" do
    @describetag :integration
    @describetag timeout: :infinity

    for {name, flags} <- [
          phoenix: [],
          bare: ["--no-phoenix"],
          none: ["--no-phoenix", "--no-web", "--no-mcp"],
          no_agents: ["--no-agents"]
        ] do
      test "#{name}: compiles without warnings, and its tests, check and freeze pass" do
        dir = tmp(unquote(name))
        datumo = Path.expand("../..", __DIR__)

        Mix.Tasks.Datumo.New.run(
          [Path.join(dir, "shelf"), "--install", "--datumo-path", datumo] ++ unquote(flags)
        )

        app = Path.join(dir, "shelf")
        agents? = "--no-agents" not in unquote(flags)
        assert File.exists?(Path.join(app, "AGENTS.md")) == agents?

        for args <-
              [
                ~w(compile --warnings-as-errors),
                ~w(test),
                ~w(datumo.check),
                ~w(datumo.freeze --check),
                ~w(format --check-formatted)
              ] ++ if(agents?, do: [~w(datumo.agents --check)], else: []) do
          {out, status} = System.cmd("mix", args, cd: app, stderr_to_stdout: true)
          assert status == 0, "mix #{Enum.join(args, " ")}:\n#{out}"
        end
      end
    end
  end
end
