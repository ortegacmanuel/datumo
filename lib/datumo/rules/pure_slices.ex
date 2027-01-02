defmodule Datumo.Rules.PureSlices do
  @moduledoc """
  A decider or a view calls nothing impure, itself or through the app's
  modules (since 0.7.113): no clock, random value, file, network, process or
  store, and not an event's metadata. Its inputs are its events and its
  command or arguments, so a scenario that gives them fixes the answer.

  `Datumo.Purity` reads the compiled code and says what it can't see. It
  starts from `query`, `next_query`, `append_condition`, `initial_state`,
  `apply_event`, `execute`, `project` and `visible?`. A read model's `args`,
  `scope` and `generated`, a command's `generated` and a processor are the
  edge: they may read the clock.

  A breach says where, and what to do instead:

    * the time, an id: on the command's line in the model, `generated(v,
      :now)`, `generated(v, :id)`; for a view, its `generated/1`
      (`Datumo.StateView`);
    * an effect: in an automation's processor, before its command;
    * a library Datumo doesn't know ("can't tell"): if it's pure, say so, with
      why.

  ## Exceptions

      config :my_app, Datumo.Rules,
        pure: [
          {Timex.Format, "formats a date it's given"},
          {{MyApp.Slug, :of}, "the same slug for the same title"}
        ]

  A module, or one function of it, and the reason. An entry no slice calls
  breaks the rule, so the list only holds what's needed.

  A **warning** for now (`severity/0`); an app makes it an error with
  `strict: [:pure_slices]` (`Datumo.Rules`). Pending entries: slice titles.
  Without `model:` the rule passes. A pack's slices are the pack's to check.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model.Slice

  @decider [query: 1, append_condition: 1, next_query: 1, initial_state: 0, apply_event: 2] ++
             [execute: 2]
  @view [query: 1, next_query: 1, initial_state: 0, apply_event: 2, project: 2, visible?: 2]

  @impl true
  def name, do: :pure_slices

  @impl true
  def description, do: "a decider or a view calls nothing impure: no clock, no ids, no effects"

  @impl true
  def severity, do: :warning

  @impl true
  def check(%Datumo.Rules{model: nil}), do: []

  def check(%Datumo.Rules{model: module, namespace: namespace} = config) do
    Code.ensure_loaded!(module)
    own = own(namespace)
    trusted = trusted!(config.pure)

    results =
      for {kind, slice, code} <- slices(module.__datumo_model__()), own.(code) do
        {findings, used} =
          Datumo.Purity.check(roots(kind, code), own: own, trusted: trusted)

        {for(f <- findings, do: {slice, message(slice, kind, f, config)}), used}
      end

    used = Enum.flat_map(results, &elem(&1, 1))

    unused =
      for entry <- trusted,
          entry not in used,
          do:
            {inspect(entry),
             "pure: #{inspect(entry)} is listed, but no decider or view calls it; take it out"}

    Enum.flat_map(results, &elem(&1, 0)) ++ unused
  end

  defp slices(model) do
    for {_chapter, %Slice{} = slice} <- Datumo.Model.slices(model),
        {kind, code} <- [
          decider: slice.decider,
          view: slice.read_model && slice.read_model.module
        ],
        is_atom(code) and code != nil,
        uniq: true,
        do: {kind, slice.name, code}
  end

  defp roots(kind, module) do
    for {f, a} <- if(kind == :decider, do: @decider, else: @view),
        Datumo.Exported.exported?(module, f, a),
        do: {module, f, a}
  end

  defp own(namespace) do
    prefix = "Elixir." <> namespace
    fn module -> module |> Atom.to_string() |> own?(prefix) end
  end

  defp own?(name, prefix), do: name == prefix or String.starts_with?(name, prefix <> ".")

  defp trusted!(entries) do
    for entry <- entries do
      case entry do
        {module, why} when is_atom(module) and is_binary(why) ->
          module

        {{module, function}, why}
        when is_atom(module) and is_atom(function) and is_binary(why) ->
          {module, function}

        other ->
          raise ArgumentError,
                "Datumo.Rules pure: takes {Module, \"why\"} or {{Module, :function}, \"why\"}, " <>
                  "not #{inspect(other)}"
      end
    end
  end

  defp message(slice, kind, %{path: [{_, root, arity} | through]} = finding, config) do
    {module, _, _} = List.last(finding.path)

    via =
      case through do
        [] -> ""
        _ -> " through " <> Enum.map_join(through, ", ", &mfa(&1, config))
      end

    "#{slice}: #{root}/#{arity} #{what(finding, config)}#{via}" <>
      " (#{where(module, finding.line, config)}): #{instead(finding.reason, kind)}"
  end

  defp what(%{reason: :dynamic}, _), do: "calls a function chosen while it runs"
  defp what(%{reason: :recorded_time}, _), do: "reads an event's metadata"

  defp what(%{reason: :unknown, call: call}, config),
    do: "calls #{mfa(call, config)}, and Datumo can't tell whether it's pure"

  defp what(%{reason: reason, call: call}, config) do
    does =
      case reason do
        :clock -> "reads the clock"
        :random -> "makes a random value"
        :files -> "reads files"
        :network -> "calls the network"
        :process -> "uses a process"
        :config -> "reads the configuration"
        :output -> "writes a log or output"
        :store -> "reads the store"
        :capability -> "calls a capability"
      end

    "#{does} with #{mfa(call, config)}"
  end

  defp instead(:clock, :decider),
    do: "take the time from the command, `generated(v, :now)` on its line"

  defp instead(:clock, :view), do: "take it from the arguments, filled by the view's generated/1"

  defp instead(:random, :decider),
    do: "take an id from the command, `generated(v, :id)` on its line"

  defp instead(:random, :view), do: "a view gives the same answer for the same events"

  defp instead(:recorded_time, _),
    do: "if the time or the person matters, the event carries it as a field"

  defp instead(:store, _), do: "read more events with query/1 or next_query/1"

  defp instead(:config, :view), do: "take it from the arguments, filled by generated/1"
  defp instead(:config, :decider), do: "take it from the command, as a generated field"

  defp instead(reason, _) when reason in [:unknown, :dynamic],
    do: "if it's pure, list the module or function under `pure:` with why; if not, move it out"

  defp instead(_effect, _), do: "an effect goes in an automation's processor, before its command"

  defp mfa({module, f, a}, config) do
    short = module |> inspect() |> String.replace_prefix(config.namespace <> ".", "")
    "#{short}.#{f}/#{a}"
  end

  defp where(module, line, config) do
    file =
      case module.module_info(:compile)[:source] do
        nil -> inspect(module)
        source -> source |> to_string() |> Path.relative_to(Path.expand(config.root))
      end

    if line > 0, do: "#{file}:#{line}", else: file
  end
end
