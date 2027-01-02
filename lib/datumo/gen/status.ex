defmodule Datumo.Gen.Status do
  @moduledoc """
  Where a slice stands, for `mix datumo.leaves`, `mix datumo.done` and
  `mix datumo.check`: the leaves still to write, its scenarios (drafts
  included) and whether its code has the generators' shape.

  A slice's shape is checked when the model declares its data: a state change
  or an automation whose command and events have `fields`, a view whose
  events all have them. Slices from before the generators aren't, and are
  listed as not checked.
  """

  alias Datumo.Gen
  alias Datumo.Gen.Shape
  alias Datumo.Model
  alias Datumo.Model.{Element, Slice}

  @doc "The slice called `name`, live; or an error saying why not."
  def slice(%Model{} = model, name) do
    case Enum.find(Model.all_slices(model), fn {_, s} -> s.name == name end) do
      nil -> {:error, "no slice #{inspect(name)} in the model"}
      {_, %Slice{status: :retired}} -> {:error, "#{inspect(name)} is retired"}
      {_, slice} -> {:ok, slice}
    end
  end

  @doc "The modules the slice writes leaves in, with their role."
  def leaf_modules(%Slice{} = s) do
    [
      {:decider, s.decider},
      {:read_model, s.read_model && s.read_model.module},
      {:processor, s.processor && s.processor.module}
    ]
    |> Enum.reject(fn {_, m} -> is_nil(m) end)
  end

  @doc "The slice's folder: where its decider, read model or processor is."
  def folder(%Slice{} = s) do
    Enum.find_value(leaf_modules(s), fn {_, module} ->
      case Shape.source(module) do
        {:ok, file} -> file |> Path.dirname() |> Path.relative_to_cwd()
        _ -> nil
      end
    end)
  end

  @doc "Whether the model declares the slice's data, so its shape can be checked."
  def declared?(%Slice{type: :state_view} = s, %Model{} = model) do
    events = events(model)

    s.reads != [] and
      Enum.all?(s.reads, fn type ->
        case events[type] do
          nil -> true
          %Element{fields: fields} -> fields != nil
        end
      end)
  end

  def declared?(%Slice{} = s, _model) do
    match?(%Element{fields: fields} when fields != nil, s.command) and
      Enum.all?(s.produces, &(&1.fields != nil or not is_atom(&1.module)))
  end

  defp events(model) do
    for {_, s} <- Model.slices(model),
        %Element{module: m} = e <- s.produces,
        is_atom(m) and m != nil,
        into: %{},
        do: {e.name, e}
  end

  @doc "The shape's differences, as messages (`[]` when it has the generators' shape)."
  def shape(%Slice{} = s) do
    folder = folder(s)

    command =
      if s.command && s.command.origin != :derived,
        do:
          Shape.compare(
            s.command.module,
            :command,
            Gen.command_source(%{
              module: inspect(s.command.module),
              fields: s.command.fields,
              generated: s.command.generated,
              optional: s.command.optional
            })
          ),
        else: []

    events =
      for %Element{module: m} = e <- s.produces,
          is_atom(m) and m != nil,
          e.origin != :derived,
          in_folder?(m, folder),
          message <-
            Shape.compare(
              m,
              :event,
              Gen.event_source(%{
                module: inspect(m),
                type: e.name,
                fields: e.fields,
                tag_terms:
                  Datumo.Event.Any.derive_tags(Module.concat(Datumo.Event, m).spec().paths),
                personal: e.personal |> List.wrap() |> Enum.map(&elem(&1, 0))
              })
            ),
          do: message

    leaves =
      for {role, module} <- leaf_modules(s),
          message <- Shape.compare(module, role, minimal(role, module)),
          do: message

    command ++ events ++ leaves
  end

  defp in_folder?(module, folder) do
    case Shape.source(module) do
      {:ok, file} -> Path.dirname(Path.relative_to_cwd(file)) == folder
      _ -> false
    end
  end

  defp minimal(:decider, m), do: "defmodule #{inspect(m)} do\n use Datumo.StateChange\nend"

  defp minimal(:read_model, m),
    do: "defmodule #{inspect(m)} do\n @behaviour Datumo.StateView\nend"

  defp minimal(:processor, m), do: "defmodule #{inspect(m)} do\n use Datumo.Processor\nend"

  @doc "The leaves still raising `Datumo.NotWritten`, with their module."
  def unwritten(%Slice{} = s) do
    # The command's `generated/1` too, when the model says the server fills
    # fields; a derived command's are its Input's (since 0.7.95).
    command =
      cond do
        s.command && s.command.origin == :derived ->
          leaf? =
            s.command.story != nil and
              Enum.any?(s.command.story.sources, &match?({_, :leaf}, &1))

          input = s.input || Datumo.Model.Derive.input_module(s.command.module)

          if (s.input != nil or leaf?) and Code.ensure_loaded?(input),
            do: [{:input, input}],
            else: []

        s.command && s.command.module ->
          [{:command, s.command.module}]

        true ->
          []
      end

    for {_, module} <- leaf_modules(s) ++ command,
        leaf <- Shape.unwritten(module),
        do: Map.put(leaf, :module, module)
  end

  @doc "The slice's scenarios, each run: `%{name:, draft:, passes:, message:}`."
  def scenarios(slice, model)
  def scenarios(%Slice{scenarios: nil}, _model), do: []

  def scenarios(%Slice{} = s, %Model{} = model) do
    Datumo.Pack.register(model)

    for scenario <- s.scenarios do
      result =
        try do
          Datumo.Model.Test.check(model, s, scenario.name)
        rescue
          e -> {:error, Exception.message(e)}
        end

      case result do
        {:ok, _} ->
          %{name: scenario.name, draft: scenario.draft, passes: true, message: nil}

        {:error, message} ->
          %{name: scenario.name, draft: scenario.draft, passes: false, message: clean(message)}
      end
    end
  end

  # Datumo's and Elixir's own frames say nothing about the slice.
  defp clean(message) do
    message
    |> String.split("\n")
    |> Enum.reject(&Regex.match?(~r/^\s+\((datumo|elixir|ex_unit|stdlib|mix) [^)]*\)/, &1))
    |> Enum.join("\n")
    |> String.trim_trailing()
  end

  # The slice's own step of the story (since 0.7.95): `nil` when its lines
  # have no values, `:ok` or `{:error, message}` once checked.
  defp story(%Slice{} = s, %Model{} = model) do
    alias Datumo.Model.Story

    case Enum.find(Story.steps(model), &(&1.title == s.name and not &1.repeat)) do
      nil ->
        nil

      step ->
        if Story.told?(step) do
          case Story.check(model, s.name) do
            {:ok, _} -> :ok
            error -> error
          end
        end
    end
  end

  @doc "What `mix datumo.leaves` shows for a slice."
  def leaves(%Slice{} = s, %Model{} = model) do
    %{
      name: s.name,
      kind: s.type,
      folder: folder(s),
      unwritten: unwritten(s),
      scenarios: scenarios(s, model)
    }
  end

  @doc """
  Why the slice isn't done, as messages (`[]` when it is). `opts`:

    * `:rules` — a `Datumo.Rules` config; the rules' breaches in the slice's
      folder count.
    * `:changed` — the files changed since the slice was generated (`--since`):
      only the slice's leaves may change, never the model or the scenarios.
    * `:model_file` — the model's file, for `:changed`.
  """
  def done(%Slice{} = s, %Model{} = model, opts \\ []) do
    folder = folder(s)
    scenarios = scenarios(s, model)

    story = story(s, model)

    spec =
      if(scenarios == [] and story == nil,
        do: [
          "no story and no scenarios: a slice is done when its spec passes; " <>
            "write its lines' values (the story) or its scenarios"
        ],
        else: []
      ) ++
        case(story,
          do: (
            {:error, message} -> ["its story fails: #{first_lines(message)}"]
            _ -> []
          )
        ) ++
        for(
          %{draft: true, name: name} <- scenarios,
          do:
            "scenario #{inspect(name)} is a draft: a person makes it true and takes `draft: true` out"
        ) ++
        for(
          %{passes: false, name: name, message: message} <- scenarios,
          do: "scenario #{inspect(name)} fails: #{first_lines(message)}"
        )

    leaves =
      for leaf <- unwritten(s),
          do:
            "#{inspect(leaf.module)}.#{leaf.function}/#{leaf.arity} isn't written (#{leaf.file}:#{leaf.line})"

    # A pack's slice is the pack's code: its own CI checks the shape.
    shape = if s.pack == nil and declared?(s, model), do: shape(s), else: []

    spec ++
      leaves ++
      shape ++
      served_args(s) ++
      rule_problems(opts[:rules], folder) ++
      changed_problems(opts[:changed], folder, opts[:model_file])
  end

  @doc """
  A served view (a `:state_view` with `access`) read over HTTP or MCP gets
  the request's params (`Datumo.Transport.view_args/2`): a map of strings,
  or `nil`. When its scenarios read it with anything else (a bare id, a
  date, atom keys) and its read model has no `args/1` to turn the params
  into that, the scenarios pass while the endpoint answers wrongly. One
  message for the slice, or `[]`.

  A read model with `scope/1` takes its arguments from the caller
  (`Datumo.Entry`: the scope replaces a bare value and is merged over a
  map), whatever the request carries, so it gets no message: the check
  can't know which keys the scope fills, and the scope is the app's word.
  """
  def served_args(%Slice{type: :state_view, access: access, read_model: %{module: rm}} = s)
      when access != nil and is_atom(rm) and rm != nil do
    with {:module, _} <- Code.ensure_loaded(rm),
         false <- Datumo.Exported.exported?(rm, :args, 1),
         false <- Datumo.Exported.exported?(rm, :scope, 1),
         [{name, input} | _] <- unreachable_reads(s) do
      [
        "scenario #{inspect(name)} reads it with #{inspect(input)}, but served it gets the " <>
          "query params (a map of strings): write `args/1` in #{inspect(rm)} turning them " <>
          "into that, e.g. `def args(%{\"member_id\" => id}), do: id` and " <>
          "`def args(_params), do: nil`"
      ]
    else
      _ -> []
    end
  end

  def served_args(_slice), do: []

  # The scenarios module's reads, as written (the model keeps no inputs).
  defp unreachable_reads(%Slice{scenarios_module: m, read_model: %{module: rm}})
       when is_atom(m) and m != nil do
    if Code.ensure_loaded?(m) and function_exported?(m, :__datumo_scenarios__, 0) do
      for %{name: name, action: :read} <- m.__datumo_scenarios__().scenarios,
          input = m.__datumo_scenario__(name).input,
          not reachable?(asked(input, rm)),
          do: {name, input}
    else
      []
    end
  end

  defp unreachable_reads(_slice), do: []

  # The caller isn't asked for what the server fills (`generated/1`).
  defp asked(%{} = input, read_model) when not is_struct(input),
    do: Map.drop(input, Datumo.StateView.generated_names(read_model))

  defp asked(input, _read_model), do: input

  defp reachable?(nil), do: true

  defp reachable?(%{} = map) when not is_struct(map),
    do: Enum.all?(map, fn {k, v} -> is_binary(k) and is_binary(v) end)

  defp reachable?(_input), do: false

  defp first_lines(nil), do: ""

  defp first_lines(message),
    do: message |> String.split("\n", trim: true) |> Enum.take(3) |> Enum.join(" / ")

  defp rule_problems(nil, _folder), do: []
  defp rule_problems(_config, nil), do: []

  defp rule_problems(config, folder) do
    subject = Path.basename(folder)

    for rule <- Datumo.Rules.enabled(config),
        pending = config.pending |> Keyword.get(rule.name(), []) |> Enum.map(&to_string/1),
        subject not in pending,
        {^subject, message} <- rule.check(config),
        uniq: true,
        do: "rule #{inspect(rule.name())}: #{message}"
  end

  defp changed_problems(nil, _folder, _model_file), do: []

  defp changed_problems(files, folder, model_file) do
    for file <- files,
        message = changed(file, folder, model_file),
        message != nil,
        do: message
  end

  defp changed(file, folder, model_file) do
    cond do
      model_file && Path.expand(file) == Path.expand(model_file) ->
        "#{file} changed: the model changes through the generators, by a person"

      (folder && Path.basename(file) == "scenarios.ex") and Path.dirname(file) == folder ->
        "#{file} changed: the scenarios are the spec, a person's"

      folder && Path.dirname(file) == folder ->
        nil

      true ->
        "#{file} changed, outside the slice's folder (#{folder})"
    end
  end

  @doc """
  The whole model, for CI: every live slice's drafts, unwritten leaves and
  shape (when declared). Returns `{problems, not_checked}`: messages, and the
  slices whose shape isn't checked.
  """
  def check(%Model{} = model) do
    slices = for {_, s} <- Model.slices(model), do: s

    problems =
      for s <- slices,
          message <-
            for(
              %{draft: true, name: n} <- s.scenarios || [],
              do: "scenario #{inspect(n)} is a draft"
            ) ++
              for(
                leaf <- unwritten(s),
                do: "#{inspect(leaf.module)}.#{leaf.function}/#{leaf.arity} isn't written"
              ) ++
              if(s.pack == nil and declared?(s, model), do: shape(s), else: []) ++
              served_args(s),
          do: "#{s.name}: #{message}"

    not_checked = for s <- slices, s.pack == nil, not declared?(s, model), do: s.name
    {problems ++ hooks(model) ++ Datumo.Pack.problems(model), not_checked}
  end

  @doc """
  The app's hooks for its packs that are missing or still raise
  `Datumo.NotWritten`, as messages.
  """
  def hooks(%Model{packs: packs}) do
    for %Datumo.Pack.Use{hooks: module, module: pack, retired: nil} = use <- packs,
        module != nil,
        message <- hook_messages(Datumo.Pack.hooks(pack, use.version), module),
        do: "pack #{use.name}: #{message}"
  end

  defp hook_messages(specs, module) do
    if Code.ensure_loaded?(module) do
      missing =
        for {name, arity} <- specs,
            not function_exported?(module, name, arity),
            do: "#{inspect(module)}.#{name}/#{arity} is missing"

      unwritten =
        for leaf <- Shape.unwritten(module),
            do:
              "#{inspect(module)}.#{leaf.function}/#{leaf.arity} isn't written (#{leaf.file}:#{leaf.line})"

      missing ++ unwritten
    else
      ["the hooks module #{inspect(module)} doesn't exist"]
    end
  end
end
