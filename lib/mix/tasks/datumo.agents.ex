defmodule Mix.Tasks.Datumo.Agents do
  @shortdoc "Writes Datumo's block in AGENTS.md"

  @moduledoc """
  Writes Datumo's block in the app's `AGENTS.md`: what an agent may write
  (the leaves) and where the rules of the locked Datumo version are
  (`deps/datumo/usage-rules.md`). See `Datumo.Agents`.

      mix datumo.agents
      mix datumo.agents --check
      mix datumo.agents --file CLAUDE.md

  Everything outside the block stays as it is. With no `AGENTS.md`, it
  writes one. Run it after upgrading Datumo: the block may have changed.

  `--check` writes nothing and fails (exit status 1) when the block is
  missing or out of date. `--file` writes another file than `AGENTS.md`.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [check: :boolean, file: :string])
    file = opts[:file] || "AGENTS.md"
    content = if File.exists?(file), do: File.read!(file)

    cond do
      Datumo.Agents.current?(content) ->
        Mix.shell().info("#{file}: Datumo's block is up to date")

      opts[:check] ->
        Mix.raise(
          "#{file}: Datumo's block is #{if content, do: "out of date or missing", else: "missing (no #{file})"}. " <>
            "Run `mix datumo.agents`"
        )

      true ->
        File.write!(file, Datumo.Agents.put(content))

        Mix.shell().info(
          "#{file}: #{if content, do: "Datumo's block written", else: "written, with Datumo's block"}"
        )
    end
  end
end
