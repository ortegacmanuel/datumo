defmodule Datumo.Rules.RetiredSlices do
  @moduledoc """
  A retired slice's folder keeps only its events. A tombstone
  (`status :retired`, see `Datumo.Model.status/2`) keeps the structs of the
  events it produced, because the store still holds them; its decider, read
  model, processor, command and anything else are gone. A file that's still
  there may still run: a processor started by hand in the application, say,
  which the model can't stop because it doesn't know it.

  The folder is the one the tombstone's event modules are in. A tombstone
  whose events are all type strings (their structs already deleted) has no
  folder to check.

  Pending entries: slice folders. Without `model:` the rule passes.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model

  @impl true
  def name, do: :retired_slices

  @impl true
  def description, do: "a retired slice's folder keeps only its events"

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: model} = config) do
    Code.ensure_loaded!(model)
    model = model.__datumo_model__()

    events =
      (for({_, s} <- Model.all_slices(model), %{module: m} <- s.produces, m, do: m) ++
         for(%{module: m} <- model.retired, m, do: m))
      |> Enum.flat_map(&List.wrap(source(&1)))
      |> MapSet.new()

    for {_chapter, slice} <- Model.tombstones(model),
        folder <- folders(slice),
        file <- Path.wildcard(Path.join(folder, "*.{ex,exs}")),
        not MapSet.member?(events, Path.expand(file)),
        uniq: true,
        do:
          {Path.basename(folder),
           "#{Path.relative_to(file, Path.expand(config.root))}: " <>
             "#{inspect(slice.name)} is retired; its folder keeps only its events"}
  end

  defp folders(slice) do
    for %{module: m} <- slice.produces,
        m,
        source = source(m),
        source != nil,
        uniq: true,
        do: Path.dirname(source)
  end

  defp source(module) do
    with true <- Code.ensure_loaded?(module),
         source when is_list(source) <- module.module_info(:compile)[:source] do
      source |> to_string() |> Path.expand()
    else
      _ -> nil
    end
  end
end
