defmodule Datumo.Gen.Story do
  @moduledoc """
  A step's story values, written where the model has none yet (since
  0.7.99, `mix datumo.gen.story`): what a modelling tool's examples say a
  step shows, put on its lines without overwriting what a person wrote.

  `given` (every key optional):

    * `:command`: `%{field => value}`, the command line's values;
    * `:events`: `%{type => %{field => value}}`, each event line's;
    * `:reads`: `[type]`, the events a view's step reads;
    * `:rows` (`[%{field => value}]`) or `:row` (`%{field => value}`), and
      `:args` (`%{arg => value}`): what a view's step shows;
    * `:todo_row`: `%{field => value}`, the row an automation works.

  Values are cast to each field's type (`"2026-03-05"` to a date where the
  field is one). On the step that owns the slice, a value replaces only the
  generators' placeholder (`"book_id-1"`, `~D[2026-01-01]`), keeping its
  marker (`tag(…)`, `generated(…)`); a view's rows are written only where its
  line has none. A repeat with no lines gets them all (`reads`, then the
  read model or the command and event lines). Anything else that differs is
  reported, never changed: `{:ok, ops, report}`, `report` the differences
  as `"<step> / <line> <field>: the model says X, given Y"`.
  """

  alias Datumo.Gen
  alias Datumo.Gen.Edit
  alias Datumo.Model
  alias Datumo.Model.{Element, Line, Slice}

  def put(ctx, title, given) do
    steps = Model.steps(ctx.model)
    by_name = for {_, %Slice{type: t} = s} <- steps, t != :repeat, into: %{}, do: {s.name, s}

    case Enum.find(steps, fn {_, s} -> s.name == title end) do
      nil ->
        {:error, ["no step #{inspect(title)} in the model"]}

      {_, %Slice{type: :repeat} = step} ->
        case by_name[step.repeats] do
          nil ->
            {:error, ["#{title} repeats #{inspect(step.repeats)}, which the model doesn't have"]}

          original ->
            repeat(ctx, step, original, given)
        end

      {_, step} ->
        owning(ctx, step, given)
    end
  end

  ## The step that owns the slice

  defp owning(ctx, step, given) do
    source = File.read!(ctx.model_file)

    {source, report} =
      {source, []}
      |> line(ctx, step, :command, step.command, given[:command])
      |> events(ctx, step, given[:events])
      |> view(ctx, step, given)
      |> todo_row(ctx, step, given[:todo_row])

    {source, report} = own_reads({source, report}, ctx, step, given[:reads])
    finish(ctx, source, report)
  end

  defp line(acc, _ctx, _step, _kind, _element, nil), do: acc

  defp line({source, report}, _ctx, step, kind, nil, _values),
    do: {source, report ++ ["#{step.name}: no #{kind} line"]}

  defp line({source, report}, _ctx, step, kind, %Element{story: nil} = element, _values),
    do:
      {source,
       report ++
         [
           "#{step.name} / #{kind} #{short(element)}: its line has no values (its module is a file): not written"
         ]}

  defp line({source, report}, ctx, step, kind, %Element{} = element, values) do
    types = Map.new(element.fields || [], fn {k, t} -> {to_string(k), t} end)
    current = Map.new((element.story && element.story.values) || [])
    name = short(element)

    {puts, report} =
      Enum.reduce(values, {[], report}, fn {field, raw}, {puts, report} ->
        type = types[to_string(field)]
        key = String.to_atom(to_string(field))

        cond do
          type == nil ->
            {puts, report ++ ["#{step.name} / #{kind} #{name} #{field}: not a field of the line"]}

          true ->
            case Line.cast(type, raw) do
              :error ->
                {puts,
                 report ++
                   [
                     "#{step.name} / #{kind} #{name} #{field}: #{inspect(raw)} isn't a #{inspect(type)}"
                   ]}

              {:ok, value} ->
                now = Map.get(current, key)

                cond do
                  placeholder?(key, type, now) and value != now ->
                    {[{key, value} | puts], report}

                  same?(now, value) or placeholder?(key, type, now) ->
                    {puts, report}

                  true ->
                    {puts, report ++ [differs(step.name, "#{kind} #{name}", field, now, value)]}
                end
            end
        end
      end)

    case puts do
      [] ->
        {source, report}

      puts ->
        case Edit.edit(
               source,
               &replace_values(&1, step.name, kind, name, Enum.reverse(puts)),
               ctx.lwp
             ) do
          {:ok, source} -> {source, report}
          {:error, message} -> {source, report ++ ["#{step.name}: #{message}"]}
        end
    end
  end

  defp events(acc, _ctx, _step, nil), do: acc

  defp events(acc, ctx, step, given) do
    produced = Map.new(List.wrap(step.produces), &{&1.name, &1})

    Enum.reduce(given, acc, fn {type, values}, {source, report} ->
      case produced[to_string(type)] do
        nil -> {source, report ++ ["#{step.name}: produces no #{type}"]}
        event -> line({source, report}, ctx, step, :event, event, values)
      end
    end)
  end

  defp view(acc, _ctx, %Slice{type: type}, _given) when type != :state_view, do: acc

  defp view({source, report}, ctx, step, given) do
    rows = given[:rows] || (given[:row] && [given[:row]])

    if rows == nil and given[:args] == nil do
      {source, report}
    else
      story = step.read_model && step.read_model.story

      if is_map(story) and Map.has_key?(story, :one) and
           not placeholder_rows?(story, step.read_model) do
        {source, report ++ view_report(step.name, story, given)}
      else
        opts = view_opts(step.read_model, given)

        case Edit.edit(source, &put_view_opts(&1, step.name, opts), ctx.lwp) do
          {:ok, source} -> {source, report}
          {:error, message} -> {source, report ++ ["#{step.name}: #{message}"]}
        end
      end
    end
  end

  # The owning view step's reads: narrowed to `given` when each event taken
  # off is read by a later step of the view (its union stays); otherwise
  # what differs is reported.
  defp own_reads(acc, _ctx, _step, nil), do: acc

  defp own_reads({source, report}, ctx, %Slice{type: :state_view} = step, given) do
    now = Enum.map(step_reads(ctx.model, step), &to_string/1)
    given = Enum.map(given, &to_string/1)
    later = later_reads(ctx.model, step.name)
    off = now -- given
    new = given -- now

    cond do
      off == [] and new == [] ->
        {source, report}

      new == [] and Enum.all?(off, &(&1 in later)) ->
        refs = Enum.map_join(Enum.filter(now, &(&1 in given)), ", ", &event_ref(ctx, &1))

        case Edit.edit(source, &put_reads(&1, step.name, "reads [#{refs}]"), ctx.lwp) do
          {:ok, source} -> {source, report}
          {:error, message} -> {source, report ++ ["#{step.name}: #{message}"]}
        end

      true ->
        {source, report ++ reads_report(step, now, given)}
    end
  end

  defp own_reads({source, report}, _ctx, step, _given),
    do: {source, report ++ ["#{step.name}: only a view reads"]}

  # What the owning step itself says it reads (`story.reads`; the view's
  # `reads` is the union over its steps).
  defp step_reads(_model, step), do: (step.story && step.story[:reads]) || step.reads

  defp later_reads(model, view) do
    for {_, %Slice{type: :repeat, repeats: ^view, story: %{reads: reads}}} <- Model.steps(model),
        r <- reads,
        do: to_string(r)
  end

  defp put_reads(ast, title, text) do
    Edit.update_slice(ast, title, fn list ->
      {:ok,
       Enum.map(list, fn
         {:reads, _, _} -> Edit.quoted(text)
         s -> s
       end)}
    end)
  end

  defp todo_row(acc, _ctx, _step, nil), do: acc

  defp todo_row({source, report}, ctx, %Slice{type: :automation} = step, row) do
    case step.story && step.story[:todo_row] do
      nil ->
        # Typed and ordered as the to-do view's rows.
        view =
          Enum.find_value(Model.steps(ctx.model), fn {_, s} ->
            (s.type == :state_view and s.name == step.todo) && s.read_model
          end)

        text = "row: " <> keyword(row, view_types(view))

        case Edit.edit(source, &put_todo_row(&1, step.name, text), ctx.lwp) do
          {:ok, source} -> {source, report}
          {:error, message} -> {source, report ++ ["#{step.name}: #{message}"]}
        end

      now ->
        if plain_map(now) == plain_map(row),
          do: {source, report},
          else: {source, report ++ [differs(step.name, "todo", "row", now, row)]}
    end
  end

  defp todo_row({source, report}, _ctx, step, _row),
    do: {source, report ++ ["#{step.name}: only an automation works a to-do row"]}

  ## A repeat

  defp repeat(ctx, step, original, given) do
    if step.command || step.read_model || ((step.story && step.story[:reads]) || []) != [] do
      # It has its lines: report what differs, change nothing.
      report =
        reads_report(step, (step.story && step.story[:reads]) || [], given[:reads]) ++
          if(step.read_model && step.read_model.story,
            do: view_report(step.name, step.read_model.story, given),
            else: []
          )

      {:ok, [], report}
    else
      case lines(ctx, step, original, given) do
        {:ok, []} ->
          {:ok, [], []}

        {:ok, lines} ->
          source = File.read!(ctx.model_file)

          case Edit.edit(source, &put_repeat_block(&1, step.name, lines), ctx.lwp) do
            {:ok, source} -> finish(ctx, source, [])
            {:error, message} -> {:error, [message]}
          end

        {:error, problems} ->
          {:error, problems}
      end
    end
  end

  defp lines(ctx, step, %Slice{type: :state_view} = original, given) do
    rows = given[:rows] || (given[:row] && [given[:row]])

    reads =
      case given[:reads] do
        nil -> []
        [] -> []
        types -> ["reads [#{Enum.map_join(types, ", ", &event_ref(ctx, &1))}]"]
      end

    view =
      if rows || given[:args] do
        opts = view_opts(original.read_model, given)
        ["read_model #{module_ref(ctx, original.read_model.module)}, " <> Enum.join(opts, ", ")]
      else
        []
      end

    unknown = for t <- List.wrap(given[:reads]), not known_event?(ctx, t), do: t

    if unknown != [],
      do: {:error, Enum.map(unknown, &"#{step.name}: reads #{&1}, which the model doesn't have")},
      else: {:ok, reads ++ view}
  end

  defp lines(_ctx, step, original, given) do
    if given[:command] == nil and given[:events] == nil do
      {:ok, []}
    else
      command = original.command

      with {:ok, command_line} <- full_line(step, :command, command, given[:command] || %{}),
           {:ok, event_lines} <-
             map_ok(List.wrap(original.produces), fn e ->
               full_line(step, :event, e, Map.get(given[:events] || %{}, e.name, %{}))
             end) do
        {:ok, [command_line | event_lines]}
      end
    end
  end

  # A repeat's line lists every field (the original's markers aren't said).
  defp full_line(step, kind, %Element{} = element, values) do
    values = Map.new(values, fn {k, v} -> {to_string(k), v} end)
    current = Map.new((element.story && element.story.values) || [])

    pairs =
      for {field, type} <- element.fields || [] do
        raw = Map.get(values, to_string(field), :none)

        case raw do
          :none -> {field, {:ok, Map.get(current, field)}}
          raw -> {field, Line.cast(type, raw)}
        end
      end

    case for({f, :error} <- pairs, do: f) do
      [] ->
        {:ok,
         "#{kind} #{short(element)}, " <>
           Enum.map_join(pairs, ", ", fn {f, {:ok, v}} -> "#{f}: #{literal(v)}" end)}

      bad ->
        {:error, Enum.map(bad, &"#{step.name} / #{kind} #{short(element)} #{&1}: not its type")}
    end
  end

  ## Reports

  defp reads_report(_step, _now, nil), do: []

  defp reads_report(step, now, given) do
    now = Enum.map(now, &to_string/1) |> Enum.sort()
    given = Enum.map(given, &to_string/1) |> Enum.sort()

    if now == given,
      do: [],
      else: ["#{step.name} / reads: the model says #{inspect(now)}, given #{inspect(given)}"]
  end

  defp view_report(name, story, given) do
    rows = given[:rows] || (given[:row] && [given[:row]])

    cond do
      rows == nil ->
        []

      story.one ->
        if plain_map(story.row) == plain_map(hd(rows)),
          do: [],
          else: [differs(name, "read_model", "row", story.row, hd(rows))]

      true ->
        if Enum.map(story.rows || [], &plain_map/1) == Enum.map(rows, &plain_map/1),
          do: [],
          else: [differs(name, "read_model", "rows", story.rows, rows)]
    end
  end

  defp differs(step, line, field, now, given),
    do: "#{step} / #{line} #{field}: the model says #{inspect(now)}, given #{inspect(given)}"

  ## Editing

  defp finish(ctx, source, report) do
    if source == File.read!(ctx.model_file),
      do: {:ok, [], report},
      else: {:ok, [{:write, ctx.model_file, source}], report}
  end

  # The line's keyword values: each placeholder replaced, its marker kept.
  defp replace_values(ast, title, kind, name, puts) do
    Edit.update_slice(ast, title, fn list ->
      {:ok,
       Enum.map(list, fn
         {^kind, meta, [alias_node | rest]} = s ->
           if last(alias_node) == name,
             do: {kind, meta, [alias_node | put_inner(rest, puts)]},
             else: s

         s ->
           s
       end)}
    end)
  end

  defp put_inner([opts | more], puts) when is_list(opts) do
    [
      Enum.map(opts, fn {k, v} ->
        case List.keyfind(puts, lit(k), 0) do
          nil -> {k, v}
          {_, value} -> {k, wrap(v, Edit.quoted(literal(value)))}
        end
      end)
      | more
    ]
  end

  defp put_inner(rest, _puts), do: rest

  @markers [:tag, :generated, :optional, :personal, :typed, :from, :derived, :step]

  defp wrap({marker, meta, [_inner | rest]}, new) when marker in @markers,
    do: {marker, meta, [new | rest]}

  defp wrap(_old, new), do: new

  defp put_view_opts(ast, title, opts) do
    text = Enum.join(opts, ", ")

    Edit.update_slice(ast, title, fn list ->
      {:ok,
       Enum.map(list, fn
         {:read_model, meta, [module | rest]} ->
           extra = Edit.quoted("x(#{text})") |> elem(2) |> hd()
           old = List.first(rest) || []
           old = if is_list(old), do: old, else: []
           # The generators' placeholder rows are replaced, not kept.
           keys = for {k, _} <- extra, do: lit(k)
           old = Enum.reject(old, fn {k, _} -> lit(k) in keys end)
           {:read_model, meta, [module, old ++ extra]}

         s ->
           s
       end)}
    end)
  end

  defp put_todo_row(ast, title, text) do
    Edit.update_slice(ast, title, fn list ->
      {:ok,
       Enum.map(list, fn
         {:todo, meta, [view | rest]} ->
           extra = Edit.quoted("x(#{text})") |> elem(2) |> hd()
           old = List.first(rest) || []
           {:todo, meta, [view, if(is_list(old), do: old, else: []) ++ extra]}

         s ->
           s
       end)}
    end)
  end

  defp put_repeat_block(ast, title, lines) do
    {ast, found} =
      Macro.prewalk(ast, false, fn
        {:repeats, _meta, [original, opts]} = node, false when is_list(opts) ->
          as = Enum.find_value(opts, fn {k, v} -> if lit(k) == :as, do: lit(v) end)

          if as == title and not Enum.any?(opts, fn {k, _} -> lit(k) == :do end) do
            text =
              "repeats #{inspect(lit(original))}, as: #{inspect(title)} do\n" <>
                Enum.join(lines, "\n") <> "\nend"

            {Edit.quoted(text), true}
          else
            {node, false}
          end

        node, acc ->
          {node, acc}
      end)

    if found,
      do: {:ok, ast},
      else: {:error, "no repeat #{inspect(title)} without lines in the model's source"}
  end

  ## Values

  defp view_opts(read_model, given) do
    rows = given[:rows] || (given[:row] && [given[:row]])
    one? = given[:row] != nil and given[:rows] == nil
    types = view_types(read_model)

    args = if given[:args], do: ["args: " <> keyword(given[:args], types)], else: []

    rows =
      cond do
        rows == nil -> []
        one? -> ["row: " <> keyword(hd(rows), types)]
        true -> ["rows: [" <> Enum.map_join(rows, ", ", &keyword(&1, types)) <> "]"]
      end

    args ++ rows
  end

  # `[{field, type}]` in the view's order: a row's fields, then its args.
  defp view_types(%Element{} = e) do
    fields = if is_list(e.fields), do: e.fields, else: []
    args = if is_list(e.args), do: e.args, else: []
    Enum.map(fields ++ args, fn {k, t} -> {to_string(k), t} end)
  end

  defp view_types(_), do: []

  # The rows `mix datumo.gen.state_view --returns` writes: each value its
  # field's generator example.
  defp placeholder_rows?(story, read_model) do
    types = view_types(read_model)
    rows = if story.one, do: List.wrap(story.row), else: story.rows || []

    rows != [] and
      Enum.all?(rows, fn row ->
        Enum.all?(row, fn {k, v} ->
          case List.keyfind(types, to_string(k), 0) do
            {_, type} -> placeholder?(String.to_atom(to_string(k)), type, v)
            nil -> false
          end
        end)
      end)
  end

  # A keyword list's source, in the view's field order where it has one,
  # each value cast to its field's type.
  defp keyword(map, types) do
    position = fn {k, _} ->
      Enum.find_index(types, fn {name, _} -> name == to_string(k) end) || length(types)
    end

    "[" <>
      Enum.map_join(Enum.sort_by(map, position), ", ", fn {k, v} ->
        v =
          case List.keyfind(types, to_string(k), 0) do
            {_, type} ->
              case Line.cast(type, v) do
                {:ok, cast} -> cast
                _ -> v
              end

            nil ->
              v
          end

        "#{k}: #{literal(v)}"
      end) <> "]"
  end

  defp literal(value) when is_map(value) and not is_struct(value),
    do:
      "%{" <>
        Enum.map_join(value, ", ", fn {k, v} -> "#{inspect(to_string(k))} => #{literal(v)}" end) <>
        "}"

  defp literal(value), do: inspect(value, limit: :infinity, printable_limit: :infinity)

  # The generators' example value for the field (Datumo.Gen), or nil.
  defp placeholder?(key, type, value) do
    case Gen.example_value(key, type) do
      nil ->
        false

      source ->
        {expected, _} = Code.eval_string(source)
        same?(expected, value)
    end
  rescue
    _ -> false
  end

  defp same?(%Decimal{} = a, %Decimal{} = b), do: Decimal.equal?(a, b)
  defp same?(a, b), do: a == b

  defp plain_map(nil), do: nil

  defp plain_map(map) when is_map(map),
    do: Map.new(map, fn {k, v} -> {to_string(k), Line.plain(v)} end)

  defp plain_map(list) when is_list(list), do: plain_map(Map.new(list))

  defp short(%Element{module: m}) when is_atom(m) and m != nil,
    do: m |> Module.split() |> List.last()

  defp short(%Element{name: name}), do: name

  defp last({:__aliases__, _, parts}), do: parts |> List.last() |> to_string()
  defp last({:own, _, [node]}), do: last(node)
  defp last(_), do: nil

  defp lit({:__block__, _, [value]}), do: value
  defp lit(value), do: value

  defp known_event?(ctx, type) do
    Enum.any?(Model.slices(ctx.model), fn {_, s} ->
      Enum.any?(List.wrap(s.produces), &(&1.name == type))
    end) or
      Enum.any?(Model.contract_events(ctx.model), fn {_, e} -> e.name == type end)
  end

  defp event_ref(ctx, type) do
    module =
      Enum.find_value(Model.slices(ctx.model), fn {_, s} ->
        Enum.find_value(List.wrap(s.produces), &(&1.name == type && &1.module))
      end) ||
        Enum.find_value(Model.contract_events(ctx.model), fn {_, e} ->
          e.name == type && e.module
        end)

    module_ref(ctx, module)
  end

  defp module_ref(ctx, module) do
    full = inspect(module)
    slices = "#{ctx.namespace}.Slices."

    if String.starts_with?(full, slices) and
         File.read!(ctx.model_file) =~ "alias #{ctx.namespace}.Slices",
       do: "Slices." <> String.replace_prefix(full, slices, ""),
       else: full
  end

  defp map_ok(list, fun) do
    Enum.reduce_while(list, {:ok, []}, fn x, {:ok, acc} ->
      case fun.(x) do
        {:ok, v} -> {:cont, {:ok, acc ++ [v]}}
        error -> {:halt, error}
      end
    end)
  end
end
