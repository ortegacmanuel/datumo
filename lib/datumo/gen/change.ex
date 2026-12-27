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
         :ok <- unknown_type(ctx, event.name) do
      if derived?(s), do: add_event_line(ctx, s, event), else: add_event_file(ctx, s, event)
    end
    |> errors()
  end

  # A slice whose command the model derives (since 0.7.95): the event is a
  # line with example values, derived too; each repeat telling the slice's
  # step gets the line as well.
  defp add_event_line(ctx, s, event) do
    values =
      line_values(event.fields, fn f, v -> if f in event.tags, do: "tag(#{v})", else: v end)

    plain = line_values(event.fields, fn _f, v -> v end)

    with {:ok, model} <-
           Edit.add_to_slice(
             File.read!(ctx.model_file),
             s.name,
             "event #{event.name}#{values}",
             [:event, :produces, :decider, :command],
             ctx.lwp
           ),
         {:ok, model} <-
           Edit.add_to_repeats(model, s.name, "event #{event.name}#{plain}", ctx.lwp) do
      {:ok, [{:write, ctx.model_file, model}]}
    end
  end

  defp line_values(fields, mark) do
    for {field, type} <- fields,
        value = Gen.example_value(field, type),
        into: "",
        do: ", #{field}: #{mark.(field, value)}"
  end

  defp derived?(%{command: %Element{origin: :derived}}), do: true
  defp derived?(_slice), do: false

  defp add_event_file(ctx, s, event) do
    with {:ok, folder} <- folder(s) do
      module = "#{base(s)}.#{event.name}"
      path = "#{folder}/#{Macro.underscore(event.name)}.ex"

      with :ok <- absent(path),
           {:ok, model} <-
             Edit.add_to_slice(
               File.read!(ctx.model_file),
               s.name,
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

    with :ok <- not_produced(ctx, event.name),
         :ok <- not_frozen(ctx, :event, %Element{name: event.name}),
         :ok <- not_built(ctx, by, event.name),
         :ok <- same_module(declared, module) do
      ref = if module, do: ref(ctx, module), else: inspect(event.name)

      # With its producer, the line says its values and the model derives
      # its module (since 0.7.101): no file. A type only says its fields.
      statement =
        if module,
          do:
            "event #{ref}" <>
              line_values(event.fields, fn f, v ->
                if f in event.tags, do: "tag(#{v})", else: v
              end),
          else:
            "event #{ref}, fields: #{fields(event.fields)}" <>
              if(event.tags == [], do: "", else: ", tags: #{inspect(event.tags)}")

      source = File.read!(ctx.model_file)

      model =
        if declared,
          do: Edit.replace_contract_event(source, event.name, statement, ctx.lwp),
          else: Gen.insert(source, chapter, statement)

      with {:ok, model} <- model do
        {:ok, [{:write, ctx.model_file, model}]}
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
         :ok <- new_names(element, new_fields) do
      if element.origin == :derived,
        do:
          add_line_fields(
            ctx,
            s,
            kind,
            element,
            new_fields,
            new_tags,
            new_generated,
            new_optional
          ),
        else:
          add_file_fields(
            ctx,
            s,
            kind,
            element,
            new_fields,
            new_tags,
            new_generated,
            new_optional
          )
    end
    |> errors()
  end

  # A derived command or event (since 0.7.95): the fields are values on its
  # line, with their markers; each repeat's line gets the same values.
  defp add_line_fields(ctx, s, kind, element, new_fields, tags, generated, optional) do
    mark = fn field, value ->
      cond do
        field in tags -> "tag(#{value})"
        field in generated -> "generated(#{value})"
        field in optional -> "optional(#{value})"
        true -> value
      end
    end

    pairs = fn mark ->
      for {field, type} <- new_fields,
          value = Gen.example_value(field, type),
          do: {field, mark.(field, value)}
    end

    name = element.module |> Module.split() |> List.last()

    with {:ok, model} <-
           Edit.add_line_values(
             File.read!(ctx.model_file),
             s.name,
             kind,
             name,
             pairs.(mark),
             pairs.(fn _f, v -> v end),
             ctx.lwp
           ) do
      {:ok, [{:write, ctx.model_file, model}]}
    end
  end

  defp add_file_fields(ctx, s, kind, element, new_fields, new_tags, new_generated, new_optional) do
    with {:ok, file} <- Shape.source(element.module) do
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

  ## A view's reads along its steps

  @doc """
  Where each event a view's owning step reads belongs on the timeline
  (since 0.7.95, `mix datumo.gen.reads --split`): at the view's first step
  (owning or repeat) that has the event's producer above it, as
  `Datumo.Rules.LeftOnly` wants. `{:ok, %{own: [type], repeats: [{as,
  [type]}], pending: [type]}}`: an event no step of the story produces stays
  on the owning step (it comes from outside); one produced only after the
  view's last step stays there too, and is `pending`: the view needs a
  repeat after its producer.
  """
  def reads_plan(ctx, title) do
    alias Datumo.Model.Story

    with {:ok, s} <- live(ctx, title),
         :ok <- kind(s, :state_view, "a state view") do
      indexed = ctx.model |> Story.steps() |> Enum.with_index()
      appearances = for {step, i} <- indexed, step.slice.name == title, do: {step, i}
      owning = Enum.find_value(appearances, fn {step, _} -> if not step.repeat, do: step end)

      first =
        for {step, i} <- indexed,
            step.slice.type in [:state_change, :automation],
            e <- step.events,
            reduce: %{},
            do: (acc -> Map.put_new(acc, e.name, i))

      said =
        for {%{repeat: true} = step, _} <- appearances, t <- step.reads, into: MapSet.new(), do: t

      {placed, pending} =
        Enum.reduce((owning && owning.reads) || [], {%{}, []}, fn type, {placed, pending} ->
          at =
            case first[type] do
              nil ->
                {:own, false}

              p ->
                Enum.find_value(appearances, {:own, true}, fn {step, i} ->
                  if i > p, do: {step, false}
                end)
            end

          case at do
            {:own, late?} ->
              {Map.update(placed, :own, [type], &(&1 ++ [type])),
               if(late?, do: pending ++ [type], else: pending)}

            {%{repeat: false}, _} ->
              {Map.update(placed, :own, [type], &(&1 ++ [type])), pending}

            {step, _} ->
              placed =
                if MapSet.member?(said, type),
                  do: placed,
                  else: Map.update(placed, step.title, [type], &(&1 ++ [type]))

              {placed, pending}
          end
        end)

      repeats =
        for {%{repeat: true, title: as}, _} <- appearances,
            Map.has_key?(placed, as),
            do: {as, placed[as]}

      {:ok, %{own: Map.get(placed, :own, []), repeats: repeats, pending: pending}}
    end
    |> errors()
  end

  @doc "Splits a view's `reads` along its steps, as `reads_plan/2` says."
  def split_reads(ctx, title) do
    with {:ok, plan} <- reads_plan(ctx, title) do
      named =
        for {_, s} <- Model.all_slices(ctx.model),
            %Element{name: type, module: m} <- s.produces,
            into: %{},
            do: {type, if(is_atom(m) and m != nil, do: m |> Module.split() |> List.last())}

      types = plan.own ++ Enum.flat_map(plan.repeats, &elem(&1, 1))
      named = Map.new(types, &{&1, Map.get(named, &1)})

      with {:ok, model} <-
             Edit.split_reads(
               File.read!(ctx.model_file),
               title,
               plan.own,
               plan.repeats,
               named,
               ctx.lwp
             ) do
        {:ok, [{:write, ctx.model_file, model}]}
      end
      |> errors()
    end
  end

  ## A personal field

  @doc """
  Declares `field` of the event `type` personal (since 0.7.38): `opts` are
  its `subject:` (a field, or `{subject, field}`: whoever holds the value as
  their unique field), `purpose:` and, when given, `forgotten:` and
  `unique:`. In the model's entry (`personal:`) and in the event's `@derive`
  (which keeps it out of `inspect/1`). `rule` declares the purpose when the
  model hasn't yet (`[erase: :on_request]`, `[retain: {5, :years}]`).
  Declared again, the field's options are replaced.

  A frozen event refuses unless `adopt: true` (since 0.7.46): its records
  hold the value in the clear, which the one-time copy then moves
  (`mix datumo.store.copy --adopt-personal`). Adopting, the event may be a
  retired one (a retired slice's, or a `retired` line, which gets the
  event's `fields:`, and a type string's `tags:` from the lock), and a tag
  built from the field is dropped (the copy drops it from the old records).
  A model entry without `fields:` gets them from the struct, typed by the
  reference model or `types:` (`%{field => type}`).
  """
  def set_personal(ctx, type, field, opts, rule \\ nil, gen \\ []) do
    adopt? = Keyword.get(gen, :adopt, false)
    frozen? = MapSet.member?(ctx.frozen, type)

    case personal_target(ctx, type) do
      {:ok, {:element, title, %Element{origin: :derived} = e}} ->
        with :ok <- personal_frozen(type, frozen?, adopt?) do
          set_personal_line(ctx, title, e, field, opts, rule)
        end
        |> errors()

      _ ->
        set_personal_entry(ctx, type, field, opts, rule, gen, adopt?, frozen?)
    end
  end

  # A derived event (since 0.7.95): the field's value on its line wrapped in
  # `personal(v, subject: …, purpose: …)`; the event's derive follows.
  defp set_personal_line(ctx, title, e, field, opts, rule) do
    with {:ok, value} <- line_value(e, field),
         :ok <- not_a_tag(e, field),
         {:ok, purpose_edit} <- purpose_edit(ctx, opts[:purpose], rule) do
      text =
        "personal(#{inspect(value)}, " <>
          Enum.map_join(opts, ", ", fn {k, v} -> "#{k}: #{inspect(v)}" end) <> ")"

      name = e.module |> Module.split() |> List.last()

      with {:ok, model} <-
             Edit.add_line_values(
               File.read!(ctx.model_file),
               title,
               :event,
               name,
               [{field, text}],
               [],
               ctx.lwp
             ),
           {:ok, model} <- purpose_edit.(model) do
        {:ok, [{:write, ctx.model_file, model}]}
      end
    end
  end

  defp line_value(%Element{story: %{values: values}, name: name}, field) do
    case Keyword.fetch(values, field) do
      {:ok, value} -> {:ok, value}
      :error -> {:error, "#{name} has no field #{field}"}
    end
  end

  defp line_value(%Element{name: name}, _field), do: {:error, "#{name}'s line has no values"}

  defp not_a_tag(%Element{tags: tags, name: name}, field) do
    if Datumo.Event.Any.tag_name(field) in List.wrap(tags),
      do: {:error, "#{name}: #{field} is a tag; a tag is never personal"},
      else: :ok
  end

  defp set_personal_entry(ctx, type, field, opts, rule, gen, adopt?, frozen?) do
    with {:ok, target} <- personal_target(ctx, type),
         :ok <- personal_frozen(type, frozen?, adopt?),
         {:ok, fields, write_fields?} <-
           target_fields(ctx, target, Keyword.get(gen, :types, %{})),
         {:ok, paths} <- target_paths(ctx, target),
         current = target_personal(target),
         :ok <- personal_fits(type, fields, paths, current, field, opts, frozen? and adopt?),
         {:ok, purpose_edit} <- purpose_edit(ctx, opts[:purpose], rule) do
      personal =
        Keyword.put(Enum.map(current, fn {f, o} -> {f, declared_opts(o)} end), field, opts)

      # In the order the fields are declared.
      personal = for {f, _} <- fields, Keyword.has_key?(personal, f), do: {f, personal[f]}
      kept = Enum.reject(paths, fn {_, [source | _]} -> Keyword.has_key?(personal, source) end)

      values =
        [
          fields: if(write_fields?, do: fields_text(fields)),
          tags:
            if(string_retired?(target) or kept != paths,
              do: inspect(Datumo.Event.Any.derive_tags(kept))
            ),
          personal: personal_text(personal)
        ]

      with {:ok, model} <- edit_model(ctx, target, values),
           {:ok, model} <- purpose_edit.(model),
           {:ok, derive} <- edit_derive(ctx, target, kept, Keyword.keys(personal)) do
        {:ok, derive ++ [{:write, ctx.model_file, model}]}
      end
    end
    |> errors()
  end

  defp personal_frozen(type, true, false),
    do:
      {:error,
       "#{type} is frozen (deployed): its records hold the value in the clear. " <>
         "Declare it with --adopt, then move those values with the one-time copy " <>
         "(mix datumo.store.copy --adopt-personal)"}

  defp personal_frozen(_type, _frozen?, _adopt?), do: :ok

  # Where the event is declared: an `event`/`produces` of a slice (live or
  # retired; `nil` for a chapter's contract), or a `retired` line.
  defp personal_target(ctx, type) do
    produced =
      for {_, s} <- Model.all_slices(ctx.model),
          %Element{name: ^type, module: m} = e when is_atom(m) and m != nil <- s.produces,
          do: {:element, s.name, e}

    contract =
      for {_, %Element{name: ^type, module: m} = e} <- Model.contract_events(ctx.model),
          is_atom(m) and m != nil,
          do: {:element, nil, e}

    retired = for %{type: ^type} = r <- ctx.model.retired, do: {:retired, r}

    case Enum.sort_by(produced ++ contract, fn {_, _, e} -> if e.fields, do: 0, else: 1 end) ++
           retired do
      [first | _] -> {:ok, first}
      [] -> {:error, "no event #{type} in the model (a slice's, the contract's or a retired one)"}
    end
  end

  defp string_retired?({:retired, %{module: nil}}), do: true
  defp string_retired?(_target), do: false

  defp target_personal({:element, _, e}), do: e.personal || []
  defp target_personal({:retired, r}), do: r.personal || []

  defp target_module({:element, _, e}), do: e.module
  defp target_module({:retired, r}), do: r.module

  # The event's fields with their types, and whether the model needs them
  # written (it declares none yet).
  defp target_fields(_ctx, {:element, _, %Element{fields: [_ | _] = fields}}, _types),
    do: {:ok, fields, false}

  defp target_fields(_ctx, {:retired, %{fields: [_ | _] = fields}}, _types),
    do: {:ok, fields, false}

  defp target_fields(ctx, target, types) do
    names =
      case target_module(target) do
        nil ->
          case Map.get(Map.get(ctx, :lock, %{}), target_type(target)) do
            %{fields: [_ | _] = fields} -> Enum.map(fields, &String.to_atom/1)
            _ -> []
          end

        # In the order the struct declares them.
        module ->
          Enum.map(module.__info__(:struct), & &1.field)
      end

    known = Map.merge(reference_types(ctx, target_type(target)), types)
    missing = Enum.reject(names, &Map.has_key?(known, &1))

    cond do
      names == [] ->
        {:error, "#{target_type(target)}: neither a struct nor the lock says its fields"}

      missing != [] ->
        {:error,
         "#{target_type(target)}: the model doesn't declare its fields yet, and the reference " <>
           "model doesn't type #{Enum.join(missing, ", ")}: give them (--type field:type)"}

      true ->
        {:ok, Enum.map(names, &{&1, known[&1]}), true}
    end
  end

  defp target_type({:element, _, e}), do: e.name
  defp target_type({:retired, r}), do: r.type

  defp reference_types(ctx, type) do
    reference = ctx[:config] && Datumo.Rules.reference(ctx.config)

    elements =
      if reference,
        do:
          for({_, s} <- Model.all_slices(reference), e <- s.produces, do: e) ++
            for({_, e} <- Model.contract_events(reference), do: e),
        else: []

    case Enum.find(elements, &(&1.name == type and &1.fields)) do
      nil -> %{}
      e -> Map.new(e.fields)
    end
  rescue
    _ -> %{}
  end

  # The event's tags as `{name, path}`: its struct's, or for a type string
  # the model's (or else the lock's).
  defp target_paths(ctx, target) do
    case {target_module(target), target} do
      {nil, {:retired, %{fields: [_ | _], paths: paths}}} ->
        {:ok, paths}

      {nil, _} ->
        lock_paths(ctx, target_type(target))

      {module, _} ->
        {:ok, Module.concat(Datumo.Event, module).spec().paths}
    end
  end

  defp lock_paths(ctx, type) do
    tags = get_in(Map.get(ctx, :lock, %{}), [type, :tags]) || %{}

    paths =
      for {name, list} <- tags, path <- list do
        if path =~ ~r/\A[\p{Ll}_][\p{L}\p{N}_]*\z/u,
          do: {name, [String.to_atom(path)]},
          else: :nested
      end

    if :nested in paths,
      do:
        {:error,
         "#{type}: the lock has a nested tag path; write its `tags:` on the retired line first"},
      else: {:ok, paths}
  end

  defp edit_model(ctx, {:element, nil, e}, values) do
    last = e.module |> Module.split() |> List.last()

    Enum.reduce_while(values, {:ok, File.read!(ctx.model_file)}, fn
      {_key, nil}, acc ->
        {:cont, acc}

      {key, text}, {:ok, source} ->
        case Edit.set_event_option(source, nil, last, key, text, ctx.lwp) do
          {:ok, source} -> {:cont, {:ok, source}}
          error -> {:halt, error}
        end
    end)
  end

  defp edit_model(ctx, {:element, title, e}, values) do
    last = e.module |> Module.split() |> List.last()
    Edit.put_event(File.read!(ctx.model_file), title, last, values, ctx.lwp)
  end

  defp edit_model(ctx, {:retired, r}, values) do
    name = if r.module, do: r.module |> Module.split() |> List.last()

    Edit.put_retired(
      File.read!(ctx.model_file),
      r.type,
      name,
      values,
      ctx.lwp
    )
  end

  defp edit_derive(ctx, target, paths, personal) do
    case target_module(target) do
      nil ->
        {:ok, []}

      module ->
        with {:ok, file} <- Shape.source(module),
             file = Path.relative_to_cwd(file),
             {:ok, source} <-
               Edit.set_derive(
                 File.read!(file),
                 module,
                 Module.concat(Datumo.Event, module).spec().type,
                 Datumo.Event.Any.derive_tags(paths),
                 personal,
                 ctx.lwp
               ) do
          {:ok, [{:write, file, source}]}
        end
    end
  end

  defp fields_text(fields),
    do: "[" <> Enum.map_join(fields, ", ", fn {n, t} -> "#{n}: #{inspect(t)}" end) <> "]"

  defp personal_fits(type, fields, paths, current, field, opts, adopting?) do
    types = Map.new(fields)
    ftype = types[field]
    subject = opts[:subject]
    others = for {f, _} <- current, f != field, do: f
    tag_sources = for {_, [source | _]} <- paths, do: source

    cond do
      ftype == nil ->
        {:error, "#{type} has no field #{field}"}

      match?({s, f} when is_atom(s) and is_atom(f), subject) and ftype != :string ->
        {:error,
         "a subject found by the value needs a :string field; #{field} is #{inspect(ftype)}"}

      match?({_, _}, subject) and opts[:unique] ->
        {:error, "a subject found by the value can't be unique itself"}

      match?({_, _}, subject) ->
        tagged(type, field, tag_sources, adopting?)

      not Map.has_key?(types, subject) ->
        {:error, "#{type} has no field #{subject} to be the subject"}

      subject == field or subject in others ->
        {:error, "the subject #{subject} is personal; a subject is an id"}

      ftype != :string and not Keyword.has_key?(opts, :forgotten) ->
        {:error, "#{field} is #{inspect(ftype)}: say what it reads as once erased (--forgotten)"}

      opts[:unique] && ftype != :string ->
        {:error, "only a :string field can be unique"}

      true ->
        tagged(type, field, tag_sources, adopting?)
    end
  end

  defp tagged(type, field, sources, adopting?) do
    if field in sources and not adopting?,
      do:
        {:error,
         "#{type} tags #{field}: a tag can't hold personal data. " <>
           "A new event without that tag records it (the tags of an event don't change)"},
      else: :ok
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

  ## The vocabulary

  @doc """
  Says the words for a field (`{:label, field, text, values}`) or a reason
  (`{:message, reason, text}`) in the model's vocabulary, or a slice's own
  words for a refusal (`{:refusal, title, reason, text}`). A slice's refusal
  must be one its scenarios expect.
  """
  def put_words(ctx, {:label, field, text, values}) do
    values =
      if values == [],
        do: "",
        else:
          ", values: [" <>
            Enum.map_join(values, ", ", fn {v, t} ->
              Macro.inspect_atom(:key, v) <> " " <> inspect(t)
            end) <>
            "]"

    vocabulary(ctx, "label #{inspect(field)}, #{inspect(text)}#{values}")
  end

  def put_words(ctx, {:message, reason, text}),
    do: vocabulary(ctx, "message #{inspect(reason)}, #{inspect(text)}")

  def put_words(ctx, {:refusal, title, reason, text}) do
    with {:ok, s} <- live(ctx, title),
         :ok <- decision(s),
         :ok <- expected(s, reason),
         {:ok, model} <-
           Edit.put_refusal(File.read!(ctx.model_file), title, reason, text, ctx.lwp) do
      {:ok, [{:write, ctx.model_file, model}]}
    end
    |> errors()
  end

  @doc """
  Declares an actor (`Datumo.Model.Actor`): `{name, label, lanes, home}`,
  `label` `nil` for the name made readable, `home` `nil` or `%{views:
  [title], actions: [title]}` (before 0.7.90; a home page's choice now). An actor with the
  same name is replaced; without a `home` it keeps the one it had. Its
  home's slices must be served views and state changes of the model.
  """
  def put_actor(ctx, {name, label, lanes, home}),
    do: put_actor(ctx, {name, label, lanes, [], home})

  def put_actor(ctx, {name, label, lanes, people, home}) do
    # Re-declared without a home or people: the ones the model gives it stay.
    home = home || Enum.find_value(ctx.model.actors, &(&1.name == name && &1.home))

    people =
      if people == [],
        do: Enum.find_value(ctx.model.actors, [], &(&1.name == name && &1.people)) || [],
        else: people

    served = Map.new(Model.slices(ctx.model), fn {_, s} -> {s.name, s} end)

    problems =
      for {titles, kind} <- [
            {(home || %{})[:views] || [], :state_view},
            {(home || %{})[:actions] || [], :state_change}
          ],
          title <- titles,
          problem = home_problem(served[title], title, kind),
          problem != nil,
          do: problem

    opts =
      [
        lanes != [] && "lanes: #{inspect(lanes)}",
        people != [] && "people: #{inspect(people)}",
        home &&
          "home: [" <>
            Enum.join(
              for(
                {k, v} <- [views: home[:views] || [], actions: home[:actions] || []],
                v != [],
                do: "#{k}: #{inspect(v)}"
              ),
              ", "
            ) <> "]"
      ]
      |> Enum.filter(& &1)

    statement =
      Enum.join(
        Enum.reject(["actor #{inspect(name)}", label && inspect(label) | opts], &is_nil/1),
        ", "
      )

    if problems != [] do
      {:error, problems}
    else
      with {:ok, model} <- Edit.put_actor(File.read!(ctx.model_file), statement, ctx.lwp) do
        {:ok, [{:write, ctx.model_file, model}]}
      end
      |> errors()
    end
  end

  defp home_problem(nil, title, _kind), do: "#{inspect(title)} isn't a slice of the model"

  defp home_problem(%{type: type}, title, kind) when type != kind,
    do: "#{inspect(title)} is a #{type}, not a #{kind}"

  defp home_problem(%{access: nil}, title, _kind), do: "#{inspect(title)} has no `access`"
  defp home_problem(_slice, _title, _kind), do: nil

  defp vocabulary(ctx, statement) do
    with {:ok, model} <- Edit.put_vocabulary(File.read!(ctx.model_file), statement, ctx.lwp) do
      {:ok, [{:write, ctx.model_file, model}]}
    end
    |> errors()
  end

  defp expected(slice, reason) do
    expected = Model.expected_refusals(slice)

    cond do
      to_string(reason) in expected ->
        :ok

      expected == [] ->
        {:error, "no scenario of #{slice.name} expects a refusal: write the scenario first"}

      true ->
        {:error,
         "no scenario of #{slice.name} expects #{inspect(reason)} " <>
           "(they expect #{Enum.map_join(expected, ", ", &(":" <> &1))})"}
    end
  end

  ## A view's shape

  @doc """
  Gives the view `title` its shape (`Datumo.Gen.parse_shape/3`'s), in place
  of the one it had.
  """
  def set_shape(ctx, title, shape) do
    with {:ok, s} <- live(ctx, title),
         :ok <- kind(s, :state_view, "a state view"),
         {:ok, model} <-
           Edit.set_read_model_shape(
             File.read!(ctx.model_file),
             title,
             String.trim_leading(Gen.shape_opts(shape), ", "),
             ctx.lwp
           ) do
      {:ok, [{:write, ctx.model_file, model}]}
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
         :ok <- not_repeated(ctx, title),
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

  defp not_repeated(ctx, title) do
    case for(
           {chapter, r} <- Model.repeats(ctx.model),
           r.repeats == title,
           do: "#{chapter} / #{r.name}"
         ) do
      [] ->
        :ok

      steps ->
        {:error,
         "#{title} is repeated (#{Enum.join(steps, ", ")}): remove the repeats first, " <>
           "or make one of them the new slice"}
    end
  end

  @doc """
  A repeat (`Datumo.Model.repeats/2`) of the live slice `original`, titled
  `as`, in the chapter `chapter`: at its end, before the step `before`, or
  where `{:before, step}` / `{:after, step}` puts it.
  """
  def add_repeat(ctx, original, as, chapter, at \\ nil, by \\ []) do
    taken = for {_, s} <- Model.steps(ctx.model), into: MapSet.new(), do: s.name

    with {:ok, _} <- live(ctx, original),
         :ok <-
           if(MapSet.member?(taken, as),
             do: {:error, "there's a step #{inspect(as)} already: a step's title is unique"},
             else: :ok
           ) do
      statement = "repeats #{inspect(original)}, as: #{inspect(as)}" <> Gen.by_option(by)
      source = File.read!(ctx.model_file)

      at = if is_binary(at), do: {:before, at}, else: at
      model = Gen.place(source, chapter, statement, at)

      with {:ok, model} <- model, do: {:ok, [{:write, ctx.model_file, model}]}
    end
    |> errors()
  end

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
          for(n <- required, do: "#{inspect(pack)} needs the option #{n} (--set #{n}=…)") ++
          unknown_pack_slices(spec, version, Keyword.get(opts, :access, []))

      line =
        "pack #{inspect(pack)}, version: #{version}" <>
          if(spec.hooks != [], do: ", hooks: #{hooks}", else: "") <>
          Enum.map_join(settings, "", fn {k, v} -> ", #{k}: #{inspect(v)}" end) <>
          case Keyword.get(opts, :access, []) do
            [] -> ""
            access -> ", access: #{inspect(for {t, r} <- access, do: {String.to_atom(t), r})}"
          end

      hooks_file =
        Path.join([
          Path.dirname(ctx.model_file),
          "packs",
          Macro.underscore(last) <> ".ex"
        ])

      with [] <- problems,
           {:ok, model} <- Edit.add_pack(File.read!(ctx.model_file), pack, line, ctx.lwp),
           {:ok, model} <- add_pack_purposes(model, ctx, Datumo.Pack.version_model(spec, version)) do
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

  # The purposes the pack's events keep personal data for and the model
  # doesn't declare yet: declared kept until the person asks
  # (`erase: :on_request`), the rule for the app to change.
  defp add_pack_purposes(source, ctx, version_model) do
    declared = MapSet.new(ctx.model.purposes, & &1.name)

    needed =
      if version_model && Code.ensure_loaded?(version_model) &&
           function_exported?(version_model, :__datumo_model__, 0),
         do:
           for(
             {_type, fields} <- Datumo.Model.personal(version_model.__datumo_model__()),
             {_field, %{purpose: purpose}} <- fields,
             not MapSet.member?(declared, purpose),
             uniq: true,
             do: purpose
           ),
         else: []

    Enum.reduce_while(needed, {:ok, source}, fn purpose, {:ok, source} ->
      case Edit.add_purpose(source, "purpose #{inspect(purpose)}, erase: :on_request", ctx.lwp) do
        {:ok, source} -> {:cont, {:ok, source}}
        error -> {:halt, error}
      end
    end)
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

  # `access:` titles the pack's model version doesn't have.
  defp unknown_pack_slices(spec, version, access) do
    case Datumo.Pack.version_model(spec, version) do
      nil ->
        []

      model ->
        titles = for {_, s} <- Datumo.Model.slices(model.__datumo_model__()), do: s.name

        for {title, _} <- access,
            title not in titles,
            do: "#{inspect(spec.module)} has no slice #{inspect(title)} (access:)"
    end
  end
end
