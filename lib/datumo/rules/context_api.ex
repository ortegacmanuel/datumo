defmodule Datumo.Rules.ContextApi do
  @moduledoc """
  A slice's `Context` exposes its role's function, always with the same name,
  so a screen, a controller or an automation can call it before the slice is
  built: a write slice `execute/1`, a read slice `read/0` or `read/1`, a TODO
  queue the `:queue_function` (`pending/0`). The role comes from the files:
  `decider.ex` is a write slice, `read_model.ex` a read slice.

  Apps whose contexts name each function after its action switch it `:off`.

  Pending entries: slice folders.
  """
  @behaviour Datumo.Rules

  alias Datumo.Rules

  @impl true
  def name, do: :context_api

  @impl true
  def description, do: "a slice's Context exposes its role's function"

  @impl true
  def check(config) do
    for dir <- Path.wildcard("#{Rules.slices(config)}/*"),
        context = Path.join(dir, "context.ex"),
        File.exists?(context),
        offence <- offences(dir, File.read!(context), config.queue_function),
        do: {Path.basename(dir), "#{Rules.relative(config, context)}: #{offence}"}
  end

  defp offences(dir, source, queue) do
    cond do
      File.exists?(Path.join(dir, "decider.ex")) and not defines?(source, "execute") ->
        ["a write slice exposes execute/1"]

      File.exists?(Path.join(dir, "read_model.ex")) and
          not (defines?(source, "read") or defines?(source, to_string(queue))) ->
        ["a read slice exposes read/0 or read/1 (a TODO queue, #{queue}/0)"]

      true ->
        []
    end
  end

  defp defines?(source, name), do: source =~ ~r/^\s*def #{name}\b/m
end
