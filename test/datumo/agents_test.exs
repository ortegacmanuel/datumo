defmodule Datumo.AgentsTest do
  use ExUnit.Case, async: true

  alias Datumo.Agents

  @phoenix """
  This is a web application written using the Phoenix web framework.

  <!-- usage-rules-start -->

  <!-- phoenix:elixir-start -->
  ## Elixir guidelines
  <!-- phoenix:elixir-end -->

  <!-- usage-rules-end -->
  """

  test "no file: one with the region and the block" do
    content = Agents.put(nil)
    assert content =~ ~r/\A<!-- usage-rules-start -->\n\n<!-- datumo-start -->/
    assert String.ends_with?(content, "<!-- datumo-end -->\n\n<!-- usage-rules-end -->\n")
    assert Agents.current?(content)
  end

  test "Phoenix's file: the block at the end of its region, the rest untouched" do
    content = Agents.put(@phoenix)

    assert content =~
             "<!-- phoenix:elixir-end -->\n\n<!-- datumo-start -->"

    assert content =~ "<!-- datumo-end -->\n\n<!-- usage-rules-end -->\n"
    assert String.starts_with?(content, "This is a web application")
    assert Agents.current?(content)
    refute Agents.current?(@phoenix)
  end

  test "a file of one's own: the region appended" do
    content = Agents.put("# Notes\n\nOurs.\n")
    assert String.starts_with?(content, "# Notes\n\nOurs.\n\n<!-- usage-rules-start -->")
    assert Agents.current?(content)
  end

  test "an old block is replaced, and only it" do
    old =
      Agents.put(@phoenix)
      |> String.replace(
        ~r/<!-- datumo-start -->.*<!-- datumo-end -->/s,
        "<!-- datumo-start -->\nold\n<!-- datumo-end -->"
      )

    refute Agents.current?(old)
    assert Agents.put(old) == Agents.put(@phoenix)
  end

  test "writing it twice changes nothing" do
    for content <- [nil, @phoenix, "# Notes\n"] do
      once = Agents.put(content)
      assert Agents.put(once) == once
    end
  end

  test "the files it points to are in the package" do
    files = Mix.Project.config()[:package][:files]
    assert "usage-rules.md" in files and "usage-rules" in files

    for file <- ~w(usage-rules.md usage-rules/slices.md usage-rules/scenarios.md
                   usage-rules/generators.md usage-rules/events.md) do
      assert File.exists?(file), "#{file} is missing"
    end
  end

  describe "the datumo_new archive's copy" do
    # The archive has no dependencies: it carries the block and `put/1`.
    defp datumo_new! do
      unless Code.ensure_loaded?(DatumoNew), do: Code.require_file("installer/lib/datumo_new.ex")
      DatumoNew
    end

    test "has the same block" do
      assert datumo_new!().agents_block() == Agents.block()
    end

    test "puts it the same way" do
      for content <- [nil, @phoenix, "# Notes\n", Agents.put(@phoenix)] do
        assert datumo_new!().put_agents(content) == Agents.put(content)
      end
    end
  end
end
