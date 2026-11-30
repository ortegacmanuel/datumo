defmodule Datumo.Rules.BoardScenarios do
  @moduledoc """
  A slice's tests are its board scenarios: in `decider_test.exs` or
  `read_model_test.exs`, one `describe` per scenario in its `slice.json`,
  titled the same, and nothing else. A test file tagged `@moduletag :extra` is
  outside the rule.

  A `slice.json` without `specifications` (a summary the loop leaves) is not a
  slice and is skipped.

  Pending entries: slice folders.
  """
  @behaviour Datumo.Rules

  alias Datumo.Rules

  @scenario_files ["decider_test.exs", "read_model_test.exs"]

  @impl true
  def name, do: :board_scenarios

  @impl true
  def description, do: "a slice's tests are its board scenarios: one describe each, nothing else"

  @impl true
  def check(config) do
    for file <- Path.wildcard("#{Rules.board(config)}/*/*/slice.json"),
        slice = Rules.read_json!(file),
        Map.has_key?(slice, "specifications"),
        folder = folder(slice["title"]),
        dir = "#{Rules.test_slices(config)}/#{folder}",
        File.dir?(dir),
        scenarios = Enum.map(slice["specifications"] || [], & &1["title"]),
        offence <- offences(dir, scenarios),
        do: {folder, "#{Rules.relative(config, dir)}: #{offence}"}
  end

  defp offences(dir, scenarios) do
    files =
      for f <- Path.wildcard("#{dir}/*_test.exs"),
          not extra?(File.read!(f)),
          do: Path.basename(f)

    source =
      @scenario_files
      |> Enum.map(&Path.join(dir, &1))
      |> Enum.filter(&File.exists?/1)
      |> Enum.map_join("\n", &File.read!/1)

    describes = for [_, t] <- Regex.scan(~r/^  describe "((?:[^"\\]|\\.)*)"/m, source), do: t
    loose = Regex.scan(~r/^  test "/m, source)

    Enum.map(files -- @scenario_files, &"#{&1} is not a scenario test") ++
      Enum.map(describes -- scenarios, &"describe not on the board: #{&1}") ++
      Enum.map(scenarios -- describes, &"scenario without its describe: #{&1}") ++
      if(loose == [], do: [], else: ["#{length(loose)} test(s) outside a describe"])
  end

  @doc false
  def extra?(source), do: source =~ ~r/@moduletag :extra/

  @doc "A board title as the slice's folder name: `\"Lend a book\"` → `lend_a_book`."
  def folder(title) do
    title
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "_")
    |> String.trim("_")
  end
end
