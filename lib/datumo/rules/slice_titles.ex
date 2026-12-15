defmodule Datumo.Rules.SliceTitles do
  @moduledoc """
  The app's code runs only slices the model has. A screen, a controller or a
  script names a slice by its title, as a string
  (`MyApp.Model.execute("Lend book", …)`), so a renamed or retired slice
  breaks it only when it runs. This rule reads every `.ex` file under `lib/`
  for the model's calls with a literal title (`execute`, `read`, `can?`,
  `validate`, `watch`) and holds that each names a live slice of the right
  kind: a state change for `execute` and `validate`, a state view for
  `read` and `watch`.

  Pending entries: files, relative to the app's root. Without `model:` the
  rule passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model

  @call ~r/\bModel\.(execute|read|can\?|validate|watch)\(\s*"((?:[^"\\#]|\\.)*)"/

  @impl true
  def name, do: :slice_titles

  @impl true
  def description, do: "every slice title the app's code calls is a live slice of the right kind"

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module} = config) do
    Code.ensure_loaded!(module)
    model = module.__datumo_model__()
    live = Map.new(Model.slices(model), fn {_, s} -> {s.name, s.type} end)
    retired = MapSet.new(Model.tombstones(model), fn {_, s} -> s.name end)

    for file <- Path.wildcard(Datumo.Rules.path(config, "lib/**/*.ex")),
        source = File.read!(file),
        [{at, _}, {c, cl}, {t, tl}] <- Regex.scan(@call, source, return: :index),
        call = binary_part(source, c, cl),
        title = binary_part(source, t, tl),
        problem = problem(call, title, live, retired),
        problem != nil do
      n = source |> binary_part(0, at) |> String.split("\n") |> length()
      relative = Datumo.Rules.relative(config, file)
      {relative, "#{relative}:#{n}: Model.#{call}(#{inspect(title)}): #{problem}"}
    end
  end

  defp problem(call, title, live, retired) do
    want = if call in ["execute", "validate"], do: :state_change, else: :state_view

    case Map.fetch(live, title) do
      {:ok, ^want} ->
        nil

      {:ok, _other} when call == "can?" ->
        nil

      {:ok, other} ->
        "it's #{article(other)} #{kind(other)}; `#{call}` takes #{article(want)} #{kind(want)}"

      :error ->
        if MapSet.member?(retired, title),
          do: "the slice is retired",
          else: "the model has no such slice"
    end
  end

  defp kind(type), do: type |> to_string() |> String.replace("_", " ")
  defp article(:automation), do: "an"
  defp article(_), do: "a"
end
