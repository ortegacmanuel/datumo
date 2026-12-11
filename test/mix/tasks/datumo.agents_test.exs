defmodule Mix.Tasks.Datumo.AgentsTest do
  # It works in the current directory.
  use ExUnit.Case, async: false

  @moduletag :tmp_dir

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "writes AGENTS.md, and --check holds it", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      assert_raise Mix.Error, ~r/missing \(no AGENTS.md\)/, fn ->
        Mix.Tasks.Datumo.Agents.run(["--check"])
      end

      Mix.Tasks.Datumo.Agents.run([])
      assert File.read!("AGENTS.md") == Datumo.Agents.put(nil)

      Mix.Tasks.Datumo.Agents.run(["--check"])
      assert_received {:mix_shell, :info, ["AGENTS.md: Datumo's block is up to date"]}

      File.write!("AGENTS.md", "# Ours\n")

      assert_raise Mix.Error, ~r/out of date or missing/, fn ->
        Mix.Tasks.Datumo.Agents.run(["--check"])
      end

      Mix.Tasks.Datumo.Agents.run([])
      assert File.read!("AGENTS.md") =~ ~r/\A# Ours\n\n<!-- usage-rules-start -->/
    end)
  end
end
