defmodule Datumo.Gen.Change do
  @moduledoc """
  Changes to a slice that exists, as the shape-change generators make them
  (`mix datumo.gen.event`, `…gen.fields`, `…gen.reads`, `…gen.scenario`,
  `mix datumo.deprecate`, `mix datumo.retire`).

  Each returns `{:ok, ops}` or `{:error, problems}`. An op is `{:write, path,
  source}` or `{:delete, path}`. Everything is checked before any op is made,
  so a change is applied whole or not at all. Leaves aren't touched, except
  to add a new leaf (an `apply_event/2` clause for an event a view now
  reads).

  `ctx` is `%{model:, model_file:, namespace:, frozen:, lwp:}`: the compiled
  model, the model's file, the app's namespace, the frozen event types (the
  freeze lock's) and the formatter's `locals_without_parens`.
  """

  alias Datumo.Gen
  alias Datumo.Gen.{Edit, Shape, Status}
  alias Datumo.Model
  alias Datumo.Model.Element

  ## An event for a state change or an automation

  @doc "Adds an event (`Gen.parse_element/1`'s) to the slice `title`."
  def add_event(ctx, title, event) do
    with {:ok, s} <- live(ctx, title),
         :ok <- decision(s),
         :ok <- unknown_type(ctx, event.name),
         {:ok, folder} <- folder(s) do
      module = "#{base(s)}.#{event.name}"
      path = "#{folder}/#{Macro.underscore(event.name)}.ex"

      with :ok <- absent(path),
           {:ok, model} <-
             Edit.add_to_slice(
               File.read!(ctx.model_file),
               title,
               "event #{ref(ctx, module)}, fields: #{fields(event.fields)}, tags: #{inspect(event.tags)}",
               [:event, :produces, :decider],
               ctx.lwp
             ) do
        {:ok,
         [
           {:write, path,
            Gen.event_source(%{
              module: module,
              type: event.name,
              fields: event.fields,
              tags: event.tags
            })},
           {:write, ctx.model_file, model}
         ]}
      end
    end
    |> errors()
  end

  ## An event of the contract, before its producer

  @doc """
  Puts an event (`Gen.parse_element/1`'s) in the chapter `chapter`, outside
  any slice: part of the contract, no slice producing it yet. `by` is the
  title of the slice that will produce it: its module goes in that slice's
  folder (`Slices.AddBook.BookAdded`), so slices can use it now and it never
  moves. Without `by`, it's a type only (brainstormed).

  Run again for an event the contract has, it replaces its fields and tags,
  and gives it a module once `by` is known. An event a slice produces is
  changed with `add_fields/4`; a frozen one isn't changed at all.
  """
  def declare_event(ctx, chapter, event, by) do
    declared = Gen.contract(ctx.model)[event.name]
    module = by && "#{ctx.namespace}.Slices.#{Gen.module_name(by)}.#{event.name}"

    path =
      by &&
        Path.join([
          Path.dirname(ctx.model_file),
          "slices",
          Macro.underscore(Gen.module_name(by)),
          Macro.underscore(event.name) <> ".ex"
        ])

    with :ok <- not_produced(ctx, event.name),
         :ok <- not_frozen(ctx, :event, %Element{name: event.name}),
         :ok <- not_built(ctx, by, event.name),
         :ok <- same_module(declared, module) do
      ref = if module, do: ref(ctx, module), else: inspect(event.name)

      statement =
        "event #{ref}, fields: #{fields(event.fields)}" <>
          if(event.tags == [], do: "", else: ", tags: #{inspect(event.tags)}")

      source = File.read!(ctx.model_file)

      model =
        if declared,
          do: Edit.replace_contract_event(source, event.name, statement, ctx.lwp),
          else: Gen.insert(source, chapter, statement)

      with {:ok, model} <- model do
        file =
          if module,
            do: [
              {:write, path,
               Gen.event_source(%{
                 module: module,
                 type: event.name,
                 fields: event.fields,
                 tags: event.tags
               })}
            ],
            else: []

        {:ok, file ++ [{:write, ctx.model_file, model}]}
      end
    end
    |> errors()
  end

  defp not_produced(ctx, type) do
    case Enum.find(Model.all_slices(ctx.model), fn {_, s} ->
           Enum.any?(s.produces, &(&1.name == type))
         end) do
      nil ->
        if type in ctx.model.produced_elsewhere or
             Enum.any?(ctx.model.retired, &(&1.type == type)),
           do: {:error, "#{type} is `produced_elsewhere` or `retired` in the model"},
           else: :ok

      {_, s} ->
        {:error,
         "#{s.name} produces #{type}: change its fields with mix datumo.gen.fields #{type} …"}
    end
  end

  defp not_built(_ctx, nil, _type), do: :ok

  defp not_built(ctx, by, type) do
    if Enum.any?(Model.all_slices(ctx.model), fn {_, s} -> s.name == by end),
      do:
        {:error,
         "#{by} is in the model: add #{type} to it with mix datumo.gen.event #{inspect(by)} \"#{type} …\""},
      else: :ok
  end

  defp same_module(nil, _module), do: :ok
  defp same_module(%Element{module: nil}, _module), do: :ok

  defp same_module(%Element{module: m}, nil),
    do: {:error, "#{inspect(m)} is its module: give --by"}

  defp same_module(%Element{module: m}, module) do
    if inspect(m) == module,
      do: :ok,
      else: {:error, "the contract has it as #{inspect(m)}, not #{module}"}
  end

  ## Fields for a command or an event

  @doc """
  Adds fields (`Gen.parse_element/1`'s, `name` the command's module name or
  the event's type) to the command or event that has them in the model. A
  frozen event refuses: a deployed event never changes; a new fact is a new
  event type.
  """
  def add_fields(ctx, name, new_fields, new_tags, new_marks \\ %{}) do
    new_generated = Map.get(new_marks, :generated, [])
    new_optional = Map.get(new_marks, :optional, [])

    with {:ok, {s, kind, element}} <- element(ctx, name),
         :ok <- marks_fit(kind, new_tags, new_generated ++ new_optional),
         :ok <- not_frozen(ctx, kind, element),
         :ok <- declared(element),
         :ok <- new_names(element, new_fields),
         {:ok, file} <- Shape.source(element.module) do
      fields = element.fields ++ new_fields
      file = Path.relative_to_cwd(file)
      last = element.module |> Module.split() |> List.last()

      tags =
        if kind == :event,
          do:
            Datumo.Event.Any.derive_tags(Module.concat(Datumo.Event, element.module).spec().paths) ++
              new_tags

      model_tags = if kind == :event and new_tags != [], do: tags

      marks =
        if kind == :command and new_generated ++ new_optional != [],
          do: [
            generated: (element.generated || []) ++ new_generated,
            optional: (element.optional || []) ++ new_optional
          ],
          else: []

      with {:ok, model} <-
             Edit.set_element(
               File.read!(ctx.model_file),
               s.name,
               kind,
               last,
               fields,
               model_tags,
               ctx.lwp,
               marks
             ),
           {:ok, source} <- module_edit(ctx, kind, element, file, fields, tags, new_fields),
           {:ok, source} <- command_marks(ctx, element, source, marks) do
        {:ok, [{:write, file, source}, {:write, ctx.model_file, model}]}
      end
    end
    |> errors()
  end

  defp command_marks(_ctx, _element, source, []), do: {:ok, source}

  defp command_marks(ctx, element, source, marks),
    do:
      Edit.set_command_marks(
        source,
        element.module,
        marks[:generated],
        marks[:optional],
        ctx.lwp
      )

  defp marks_fit(:command, [_ | _], _marks),
    do: {:error, "a command has no tags (`:tag` is an event's)"}

  defp marks_fit(:event, _tags, [_ | _]),
    do:
      {:error,
       "only a command's fields are `:generated` or `:optional`; an event records what was"}

  defp marks_fit(_kind, _tags, _marks), do: :ok

  defp module_edit(ctx, :command, element, file, _fields, _tags, new_fields),
    do: Edit.add_schema_fields(File.read!(file), element.module, new_fields, ctx.lwp)

  defp module_edit(ctx, :event, element, file, fields, tags, _new_fields),
    do:
      Edit.set_event(
        File.read!(file),
        element.module,
        element.name,
        Enum.map(fields, &elem(&1, 0)),
        tags,
        ctx.lwp,
        Map.get(Module.concat(Datumo.Event, element.module).spec(), :personal, [])
      )

  defp element(ctx, name) do
    found =
      for {_, s} <- Model.slices(ctx.model),
          {kind, e} <-
            [{:command, s.command} | Enum.map(s.produces, &{:event, &1})],
          match?(%Element{module: m} when is_atom(m) and m != nil, e),
          (kind == :command and List.last(Module.split(e.module)) == name) or
            (kind == :event and e.name == name),
          do: {s, kind, e}

    # An event produced by several slices: the one whose entry declares its fields.
    case Enum.sort_by(found, fn {_, _, e} -> if e.fields, do: 0, else: 1 end) do
      [first | _] -> {:ok, first}
      [] -> {:error, "no command or event #{name} in the model"}
    end
  end

  defp not_frozen(ctx, :event, %Element{name: type}) do
    if MapSet.member?(ctx.frozen, type),
      do:
        {:error,
         "#{type} is frozen (deployed): its fields never change. A new fact is a new event type: " <>
           "mix datumo.gen.event, then retire this one when nothing produces it"},
      else: :ok
  end

  defp not_frozen(_ctx, _kind, _element), do: :ok

  defp declared(%Element{fields: nil, module: m}),
    do:
      {:error, "the model doesn't declare #{inspect(m)}'s fields: declare them first (`fields:`)"}

  defp declared(_element), do: :ok

  defp new_names(element, fields) do
    taken = for {n, _} <- fields, Keyword.has_key?(element.fields, n), do: n

    if taken == [],
      do: :ok,
      else: {:error, "#{inspect(element.module)} has #{Enum.join(taken, ", ")} already"}
  end

  ## A personal field

  @doc """
  Declares `field` of the event `type` personal (since 0.7.38): `opts` are
  its `subject:`, `purpose:` and, when given, `forgotten:` and `unique:`. In
  the model's entry (`personal:`) and in the event's `@derive` (which keeps it
  out of `inspect/1`). `rule` declares the purpose when the model hasn't yet
  (`[erase: :on_request]`, `[retain: {5, :years}]`). Declared again, the field's
  options are replaced. A frozen event refuses: its stored records hold the
  value in the clear, which only the one-time copy changes.
  """
  def set_personal(ctx, type, field, opts, rule \\ nil) do
    with {:ok, {title, element}} <- personal_event(ctx, type),
         :ok <- personal_not_frozen(ctx, element),
         :ok <- declared(element),
         :ok <- personal_fits(element, field, opts),
         {:ok, purpose_edit} <- purpose_edit(ctx, opts[:purpose], rule),
         {:ok, file} <- Shape.source(element.module) do
      personal =
        Keyword.put(
          Enum.map(element.personal || [], fn {f, o} -> {f, declared_opts(o)} end),
          field,
          opts
        )

      # In the order the fields are declared.
      personal = for {f, _} <- element.fields, Keyword.has_key?(personal, f), do: {f, personal[f]}
      last = element.module |> Module.split() |> List.last()
      spec = Module.concat(Datumo.Event, element.module).spec()
      file = Path.relative_to_cwd(file)

      with {:ok, model} <-
             Edit.set_event_option(
               File.read!(ctx.model_file),
               title,
               last,
               :personal,
               personal_text(personal),
               ctx.lwp
             ),
           {:ok, model} <- purpose_edit.(model),
           {:ok, source} <-
             Edit.set_derive(
               File.read!(file),
               element.module,
               spec.type,
               Datumo.Event.Any.derive_tags(spec.paths),
               Keyword.keys(personal),
               ctx.lwp
             ) do
        {:ok, [{:write, file, source}, {:write, ctx.model_file, model}]}
      end
    end
    |> errors()
  end

  defp personal_not_frozen(ctx, %Element{name: type}) do
    if MapSet.member?(ctx.frozen, type),
      do:
        {:error,
         "#{type} is frozen (deployed): its records hold the value in the clear. " <>
           "Declaring it personal goes with the one-time copy that moves those values out"},
      else: :ok
  end

  defp personal_event(ctx, type) do
    produced =
      for {_, s} <- Model.slices(ctx.model),
          %Element{name: ^type, module: m} = e when is_atom(m) and m != nil <- s.produces,
          do: {s.name, e}

    contract =
      for {_, %Element{name: ^type, module: m} = e} <- Model.contract_events(ctx.model),
          is_atom(m) and m != nil,
          do: {nil, e}

    case Enum.sort_by(produced ++ contract, fn {_, e} -> if e.fields, do: 0, else: 1 end) do
      [first | _] -> {:ok, first}
      [] -> {:error, "no event #{type} with a module in the model"}
    end
  end

  defp personal_fits(element, field, opts) do
    types = Map.new(element.fields)
    type = types[field]
    subject = opts[:subject]
    others = for {f, _} <- element.personal || [], f != field, do: f

    tag_sources =
      for {_, [source | _]} <- Module.concat(Datumo.Event, element.module).spec().paths,
          do: source

    cond do
      type == nil ->
        {:error, "#{element.name} has no field #{field}"}

      not Map.has_key?(types, subject) ->
        {:error, "#{element.name} has no field #{subject} to be the subject"}

      subject == field or subject in others ->
        {:error, "the subject #{subject} is personal; a subject is an id"}

      field in tag_sources ->
        {:error,
         "#{element.name} tags #{field}: a tag can't hold personal data. " <>
           "A new event without that tag records it (the tags of an event don't change)"}

      type != :string and not Keyword.has_key?(opts, :forgotten) ->
        {:error, "#{field} is #{inspect(type)}: say what it reads as once erased (--forgotten)"}

      opts[:unique] && type != :string ->
        {:error, "only a :string field can be unique"}

      true ->
        :ok
    end
  end

  defp purpose_edit(ctx, purpose, rule) do
    declared? = Enum.any?(ctx.model.purposes, &(&1.name == purpose))

    cond do
      declared? and rule != nil ->
        {:error, "the purpose #{inspect(purpose)} is declared already; its rule is in the model"}

      declared? ->
        {:ok, &{:ok, &1}}

      rule == nil ->
        {:error,
         "the purpose #{inspect(purpose)} isn't declared: say its rule " <>
           "(--erase-on-request, or --retain 5:years)"}

      true ->
        text =
          "purpose #{inspect(purpose)}, " <>
            Enum.map_join(rule, ", ", fn {k, v} -> "#{k}: #{inspect(v)}" end)

        {:ok, &Edit.add_purpose(&1, text, ctx.lwp)}
    end
  end

  defp declared_opts(o) do
    [subject: o.subject, purpose: o.purpose] ++
      if(o.forgotten != "", do: [forgotten: o.forgotten], else: []) ++
      if o.unique, do: [unique: true], else: []
  end

  defp personal_text(personal) do
    "[" <>
      Enum.map_join(personal, ", ", fn {f, o} ->
        "#{f}: [" <> Enum.map_join(o, ", ", fn {k, v} -> "#{k}: #{inspect(v)}" end) <> "]"
      end) <> "]"
  end

  ## An event a view reads

  @doc "Adds the event `type` to what the view `title` reads, with a new leaf for it."
  def add_read(ctx, title, type) do
    with {:ok, s} <- live(ctx, title),
         :ok <- kind(s, :state_view, "a state view"),
         :ok <- known_type(ctx, type),
         :ok <- if(type in s.reads, do: {:error, "#{title} reads #{type} already"}, else: :ok),
         {:ok, file} <- Shape.source(s.read_model.module) do
      ref =
        case event_module(ctx, type) do
          nil -> inspect(type)
          module -> ref(ctx, inspect(module))
        end

      file = Path.relative_to_cwd(file)

      with {:ok, model} <- Edit.add_read(File.read!(ctx.model_file), title, ref, ctx.lwp),
           {:ok, source} <-
             Edit.add_apply_event(File.read!(file), s.read_model.module, title, type, ctx.lwp) do
        {:ok, [{:write, file, source}, {:write, ctx.model_file, model}]}
      end
    end
    |> errors()
  end

  ## A scenario

  @doc """
  Adds a scenario called `name` to the slice's scenarios: a draft with the
  slice's command (example values from its fields) or a `read`, and an
  `expect` to write.
  """
  def add_scenario(ctx, title, name) do
    with {:ok, s} <- live(ctx, title),
         :ok <- has_scenarios(s),
         :ok <-
           if(name in Enum.map(s.scenarios, & &1.name),
             do: {:error, "#{title} has a scenario #{inspect(name)} already"},
             else: :ok
           ),
         {:ok, file} <- Shape.source(s.scenarios_module) do
      file = Path.relative_to_cwd(file)
      source = File.read!(file)

      {action, aliases} =
        case s.command do
          %Element{module: m, fields: fields} ->
            last = m |> Module.split() |> List.last()
            {"decide %#{last}{#{Gen.example_values(fields || [], :value)}}", [inspect(m)]}

          nil ->
            {"read nil", []}
        end

      scenario = """
      scenario #{inspect(name)}, draft: true do
        given []
        #{action}
        expect :write_what_it_expects
      end
      """

      with {:ok, source} <- Edit.add_aliases(source, s.scenarios_module, aliases, ctx.lwp),
           {:ok, source} <- Edit.add_scenario(source, s.scenarios_module, scenario, ctx.lwp) do
        {:ok, [{:write, file, source}]}
      end
    end
    |> errors()
  end

  defp has_scenarios(%{scenarios_module: nil, name: name}),
    do: {:error, "#{name} has no scenarios module in the model (`scenarios Module`)"}

  defp has_scenarios(_slice), do: :ok

  ## Deprecated and retired

  @doc "Marks the slice deprecated (`status :deprecated`), with its dates."
  def deprecate(ctx, title, since, sunset) do
    with {:ok, _s} <- live(ctx, title),
         :ok <- dates(since, sunset),
         {:ok, model} <-
           Edit.set_status(
             File.read!(ctx.model_file),
             title,
             "status :deprecated" <> date_opts(since: since, sunset: sunset),
             ctx.lwp
           ) do
      {:ok, [{:write, ctx.model_file, model}]}
    end
    |> errors()
  end

  @doc """
  Retires the slice: a tombstone in its chapter (its events and `status
  :retired`), `retired` entries for the events no live slice produces any
  more (`because`), and every file in its folder deleted but its events'.
  """
  def retire(ctx, title, since, because) do
    with {:ok, s} <- live(ctx, title),
         :ok <- not_a_todo(ctx, s),
         {:ok, folder} <- folder(s) do
      others =
        for {_, o} <- Model.slices(ctx.model),
            o.name != title,
            e <- o.produces,
            into: MapSet.new(),
            do: e.name

      orphans = for e <- s.produces, not MapSet.member?(others, e.name), do: e

      kept =
        for %Element{module: m} <- s.produces,
            is_atom(m) and m != nil,
            {:ok, file} <- [Shape.source(m)],
            do: Path.relative_to_cwd(file)

      cond do
        orphans != [] and because not in [:fields, :tags, :meaning, :dropped] ->
          {:error,
           "#{Enum.map_join(orphans, ", ", & &1.name)}: no live slice will produce it; " <>
             "say why with --because fields|tags|meaning|dropped"}

        true ->
          retired =
            for e <- orphans do
              ref =
                if is_atom(e.module) and e.module,
                  do: ref(ctx, inspect(e.module)),
                  else: inspect(e.name)

              "retired #{ref}, because: #{inspect(because)}"
            end

          with {:ok, model} <-
                 Edit.tombstone(
                   File.read!(ctx.model_file),
                   title,
                   "status :retired" <> date_opts(since: since),
                   retired,
                   ctx.lwp
                 ) do
            deletes =
              for file <- Path.wildcard(Path.join(folder, "**/*")),
                  File.regular?(file),
                  file not in kept,
                  do: {:delete, file}

            {:ok, [{:write, ctx.model_file, model} | deletes]}
          end
      end
    end
    |> errors()
  end

  defp not_a_todo(ctx, %{type: :state_view, read_model: %{name: name}}) do
    users =
      for {_, a} <- Model.slices(ctx.model), a.type == :automation, a.todo == name, do: a.name

    if users == [],
      do: :ok,
      else:
        {:error,
         "#{Enum.join(users, ", ")} works this view's to-do list: retire or change it first"}
  end

  defp not_a_todo(_ctx, _slice), do: :ok

  defp dates(%Date{} = since, %Date{} = sunset) do
    if Date.compare(sunset, since) == :lt,
      do: {:error, "--sunset comes before --since"},
      else: :ok
  end

  defp dates(_since, _sunset), do: :ok

  defp date_opts(dates) do
    dates
    |> Enum.reject(fn {_, d} -> is_nil(d) end)
    |> Enum.map_join(fn {k, d} -> ", #{k}: ~D[#{Date.to_iso8601(d)}]" end)
  end

  ## Shared

  defp live(ctx, title), do: Status.slice(ctx.model, title)

  defp decision(%{type: type}) when type in [:state_change, :automation], do: :ok

  defp decision(%{name: name}),
    do: {:error, "#{name} is a state view: it has no command to produce events"}

  defp kind(%{type: type}, type, _what), do: :ok
  defp kind(%{name: name}, _type, what), do: {:error, "#{name} isn't #{what}"}

  defp unknown_type(ctx, type) do
    if MapSet.member?(Gen.known_types(ctx.model), type),
      do: {:error, "the event type #{type} exists in the model"},
      else: :ok
  end

  defp known_type(ctx, type) do
    if MapSet.member?(Gen.known_types(ctx.model), type),
      do: :ok,
      else: {:error, "no slice of the model produces #{type}"}
  end

  defp event_module(ctx, type) do
    Enum.find_value(Model.all_slices(ctx.model), fn {_, s} ->
      Enum.find_value(s.produces, fn
        %Element{name: ^type, module: m} when is_atom(m) and m != nil -> m
        _ -> nil
      end)
    end) || (Gen.contract(ctx.model)[type] && Gen.contract(ctx.model)[type].module)
  end

  defp folder(s) do
    case Status.folder(s) do
      nil ->
        {:error, "#{s.name}: its folder isn't known (no decider, read model or processor source)"}

      folder ->
        {:ok, folder}
    end
  end

  defp absent(path), do: if(File.exists?(path), do: {:error, "#{path} exists"}, else: :ok)

  # The slice's namespace: its decider's (or read model's, processor's).
  defp base(s) do
    {_, module} = hd(Status.leaf_modules(s))
    module |> Module.split() |> Enum.drop(-1) |> Enum.join(".")
  end

  defp ref(ctx, module) do
    source = File.read!(ctx.model_file)
    prefix = Gen.prefix(source, ctx.namespace)
    slices = "#{ctx.namespace}.Slices."

    if String.starts_with?(module, slices),
      do: prefix <> String.replace_prefix(module, slices, ""),
      else: module
  end

  defp fields(fields),
    do: "[#{Enum.map_join(fields, ", ", fn {n, t} -> "#{n}: #{inspect(t)}" end)}]"

  @doc """
  Brings a pack (`Datumo.Pack`) into the model: its `pack` line in the
  model, and a hooks module (next to the model, in `packs/`) with each hook
  an unwritten leaf. `opts`: `version:` (default: the pack's latest),
  `settings:` (its options, typed), `hooks:` (the module's name, default
  `<Namespace>.Packs.<Pack>`). A hooks file already there is kept.
  """
  def install_pack(ctx, pack, opts \\ []) do
    with {:module, _} <- Code.ensure_loaded(pack),
         true <- function_exported?(pack, :__datumo_pack__, 0) do
      spec = pack.__datumo_pack__()

      version =
        Keyword.get(opts, :version) || spec.versions |> Enum.map(&elem(&1, 0)) |> Enum.max()

      settings = Keyword.get(opts, :settings, [])
      spec = %{spec | hooks: Datumo.Pack.hooks(spec, version)}
      last = pack |> Module.split() |> List.last()
      hooks = Keyword.get(opts, :hooks) || "#{ctx.namespace}.Packs.#{last}"
      known = Enum.map(spec.options, &elem(&1, 0))

      required =
        for {name, type} <- spec.options,
            not is_tuple(type),
            not Keyword.has_key?(settings, name),
            do: name

      problems =
        if(Datumo.Pack.version_model(spec, version) != nil,
          do: [],
          else: [
            "#{inspect(pack)} has no model version #{inspect(version)}: #{inspect(Enum.map(spec.versions, &elem(&1, 0)))}"
          ]
        ) ++
          for(n <- Keyword.keys(settings) -- known, do: "#{inspect(pack)} has no option #{n}") ++
          for(n <- required, do: "#{inspect(pack)} needs the option #{n} (--set #{n}=…)")

      line =
        "pack #{inspect(pack)}, version: #{version}" <>
          if(spec.hooks != [], do: ", hooks: #{hooks}", else: "") <>
          Enum.map_join(settings, "", fn {k, v} -> ", #{k}: #{inspect(v)}" end)

      hooks_file =
        Path.join([
          Path.dirname(ctx.model_file),
          "packs",
          Macro.underscore(last) <> ".ex"
        ])

      with [] <- problems,
           {:ok, model} <- Edit.add_pack(File.read!(ctx.model_file), pack, line, ctx.lwp) do
        hooks_op =
          if spec.hooks != [] and not File.exists?(hooks_file),
            do: [{:write, hooks_file, hooks_source(hooks, spec)}],
            else: []

        {:ok, hooks_op ++ [{:write, ctx.model_file, model}]}
      else
        [_ | _] = problems -> {:error, problems}
        {:error, message} -> {:error, [message]}
      end
    else
      _ -> {:error, ["#{inspect(pack)} isn't a pack (use Datumo.Pack)"]}
    end
  end

  defp hooks_source(module, spec) do
    clauses =
      Enum.map_join(spec.hooks, "\n\n", fn {name, arity} ->
        args = Enum.map_join(1..arity//1, ", ", &"_arg#{&1}")

        "def #{name}(#{args}),\n do: raise(Datumo.NotWritten, \"#{name}/#{arity}\")"
      end)

    """
    defmodule #{module} do
      @moduledoc \"\"\"
      The app's hooks for the pack #{spec.namespace} (`#{inspect(spec.module)}`):
      what the pack asks of this app. Each is a leaf to write; `mix
      datumo.check` names the ones still raising `Datumo.NotWritten`.
      \"\"\"

    #{clauses}
    end
    """
  end

  defp errors({:error, message}) when is_binary(message), do: {:error, [message]}
  defp errors(other), do: other
end
