defmodule Datumo.Rules.SliceIsolation do
  @moduledoc """
  A slice names only itself, the app's `:shared` modules and the declared
  `:domain` modules. A processor may also name another slice's `Context`: that
  is how an automation reads its TODO queue or runs a command.

  A slice that names another slice's modules couples them: change one and the
  other breaks, and neither can be rebuilt alone from its board slice.

  A slice's `scenarios.ex` (or `<slice>_scenarios.ex`, for a slice that shares
  its folder) is outside the rule: a scenario's `given` holds
  events other slices produce, and the model checks it names only events of
  the model (`Datumo.Model.Scenarios`).

  Pending entries: slice folders.
  """
  @behaviour Datumo.Rules

  alias Datumo.Rules

  @impl true
  def name, do: :slice_isolation

  @impl true
  def description,
    do: "a slice names only itself, the shared modules and the declared domain modules"

  @impl true
  def check(config) do
    for file <- Path.wildcard("#{Rules.slices(config)}/*/*.ex"),
        not String.ends_with?(Path.basename(file), "scenarios.ex"),
        slice = Rules.slice_of(file),
        ref <- references(File.read!(file), config.namespace),
        not allowed?(ref, slice, Path.basename(file), config),
        uniq: true,
        do: {slice, "#{Rules.relative(config, file)}: names #{ref}"}
  end

  defp allowed?(ref, own, file, config) do
    # `references/2` only returns names under the namespace, which may itself
    # have dots (`Acme.Shop`): strip it whole, then look at what follows.
    # A slice's own module is the one its folder was made from: the folder is
    # `Macro.underscore` of the module (`Datumo.Gen`), which doesn't come back
    # through `Macro.camelize` when the title has a word in capitals
    # (`TODOInvitaciones` → `todo_invitaciones` → `TodoInvitaciones`).
    case ref |> String.replace_prefix(config.namespace <> ".", "") |> String.split(".") do
      ["Slices", slice | rest] ->
        cond do
          Macro.underscore(slice) == own -> true
          rest == ["Context"] -> file == "processor.ex"
          true -> false
        end

      [first | _] = path ->
        first in config.shared or Enum.join(path, ".") in config.domain
    end
  end

  defp references(source, ns) do
    ns = Regex.escape(ns)

    braces =
      for [_, base, names] <- Regex.scan(~r/alias\s+(#{ns}\.[\w.]+)\.\{([^}]*)\}/, source),
          name <- String.split(names, ","),
          do: base <> "." <> String.trim(name)

    plain =
      for [ref] <- Regex.scan(~r/(?>\b#{ns}\.[A-Z]\w*(?:\.[A-Z]\w*)*)(?!\.\{)/, source),
          do: ref

    Enum.uniq(braces ++ plain)
  end
end
