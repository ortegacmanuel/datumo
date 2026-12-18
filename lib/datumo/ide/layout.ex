defmodule Datumo.IDE.Layout do
  @moduledoc false
  # The model laid out as an event model, computed, never stored: one page per
  # chapter, one column per slice in the model's order, three lanes (who, the
  # information flow, the events). Plain data — the page renders it.
  #
  # Node: %{id, kind, name, module, fields, x, y, w, h, slice, column}
  #   kind: :command | :event | :view | :processor | :access | :portal | :repeat
  #   fields: [{name, type, flag}] with flag :tag | :generated | nil
  # Edge: %{id, from, to, kind} with kind :produces | :reads | :todo | :issues
  # Portal: an event a view reads that another chapter produces, drawn under
  #   the view and pointing at where it comes from.
  # Repeat: a step that shows another slice again; one node in the flow,
  #   pointing at the original's chapter.

  alias Datumo.Model
  alias Datumo.Model.{Element, Slice}

  @col 250
  @node_w 204
  @head 24
  @row 16
  @pad 6
  @gap 14
  @lane_pad 22
  @top 74
  @left 40
  @max_rows 10

  def node_w, do: @node_w
  def head, do: @head
  def row, do: @row

  @doc "Every chapter's page: `[%{n, name, slices, width, height, lanes, nodes, edges}]`."
  def chapters(%Model{} = model) do
    # the slices' chapters, for repeats to point at: {:home, slice name} → n
    homes =
      for {chapter, n} <- Enum.with_index(model.chapters, 1),
          %Slice{type: type} = s <- chapter.slices,
          type != :repeat,
          into: %{},
          do: {{:home, s.name}, n}

    producers = Map.merge(producers(model), homes)

    model.chapters
    |> Enum.with_index(1)
    |> Enum.map(fn {chapter, n} -> chapter(n, chapter, producers) end)
  end

  # event name → [{chapter n, chapter name, slice name}]
  def producers(%Model{chapters: chapters}) do
    for {chapter, n} <- Enum.with_index(chapters, 1),
        slice <- chapter.slices,
        e <- slice.produces,
        reduce: %{} do
      acc ->
        Map.update(
          acc,
          e.name,
          [{n, chapter.name, slice.name}],
          &(&1 ++ [{n, chapter.name, slice.name}])
        )
    end
  end

  defp chapter(n, chapter, producers) do
    columns =
      chapter.slices
      |> Enum.with_index()
      |> Enum.map(fn {slice, i} -> column(n, i, slice, chapter.name, producers) end)

    who_h = lane_height(columns, :who)
    flow_h = lane_height(columns, :flow)
    events_h = lane_height(columns, :events)

    y_who = @top
    y_flow = y_who + who_h + 2 * @lane_pad
    y_events = y_flow + flow_h + 2 * @lane_pad
    height = y_events + events_h + 2 * @lane_pad + 40
    width = @left + max(length(columns), 1) * @col + 60

    placed =
      Enum.map(columns, fn c ->
        x = @left + c.i * @col + div(@col - @node_w, 2)

        c
        |> Map.put(:x, x)
        |> Map.update!(:who, &stack(&1, x, y_who + @lane_pad))
        |> Map.update!(:flow, &stack(&1, x, y_flow + @lane_pad))
        |> Map.update!(:events, &stack(&1, x, y_events + @lane_pad))
      end)

    nodes = Enum.flat_map(placed, &(&1.who ++ &1.flow ++ &1.events))

    %{
      n: n,
      name: chapter.name,
      width: width,
      height: height,
      lanes: [
        %{name: "who", y: y_who, h: who_h + 2 * @lane_pad},
        %{name: "information flow", y: y_flow, h: flow_h + 2 * @lane_pad},
        %{name: "events", y: y_events, h: events_h + 2 * @lane_pad}
      ],
      slices:
        for c <- placed do
          %{
            id: slice_id(n, c.i),
            name: c.slice.name,
            type: c.slice.type,
            status: c.slice.status,
            i: c.i,
            x: @left + c.i * @col + 6,
            w: @col - 12
          }
        end,
      nodes: nodes,
      edges: edges(placed)
    }
  end

  def slice_id(n, i), do: "s#{n}-#{i + 1}"

  # A retired slice (a tombstone) keeps only its events: no actor, no
  # command or view, no portals.
  defp column(n, i, %Slice{type: :repeat} = s, _chapter, producers) do
    target = producers[{:home, s.repeats}]

    flow = [
      %{
        slice: slice_id(n, i),
        column: i,
        id: "n#{n}-#{i + 1}-r",
        kind: :repeat,
        name: s.repeats,
        module: nil,
        fields: [{if(target, do: "repeats · ch. #{target}", else: "repeats"), "", nil}],
        target: target
      }
    ]

    %{i: i, slice: s, who: [], flow: flow, events: []}
  end

  defp column(n, i, %Slice{status: :retired} = s, _chapter, _producers) do
    base = %{slice: slice_id(n, i), column: i}

    events =
      for {e, k} <- Enum.with_index(s.produces) do
        Map.merge(base, %{
          id: "n#{n}-#{i + 1}-e#{k}",
          kind: :event,
          name: e.name,
          module: e.module,
          fields: event_fields(e)
        })
      end

    %{i: i, slice: s, who: [], flow: [], events: events}
  end

  defp column(n, i, %Slice{} = s, chapter, producers) do
    id = fn kind, k -> "n#{n}-#{i + 1}-#{kind}#{k}" end
    base = %{slice: slice_id(n, i), column: i}

    who =
      case s.type do
        :automation ->
          [
            Map.merge(base, %{
              id: id.("p", ""),
              kind: :processor,
              name: s.processor.name,
              module: s.processor.module,
              fields: []
            })
          ]

        _ ->
          name = if s.access, do: to_string(s.access), else: "internal"

          [
            Map.merge(base, %{
              id: id.("a", ""),
              kind: :access,
              name: name,
              module: nil,
              fields: []
            })
          ]
      end

    flow =
      case s.type do
        :state_view ->
          [
            Map.merge(base, %{
              id: id.("v", ""),
              kind: :view,
              name: view_name(s),
              module: s.read_model.module,
              fields: []
            })
          ]

        _ ->
          [
            Map.merge(base, %{
              id: id.("c", ""),
              kind: :command,
              name: s.command.name,
              module: s.command.module,
              fields: command_fields(s.command.module)
            })
          ]
      end

    events =
      for {e, k} <- Enum.with_index(s.produces) do
        Map.merge(base, %{
          id: id.("e", k),
          kind: :event,
          name: e.name,
          module: e.module,
          fields: event_fields(e)
        })
      end

    # A view reading events another chapter produces: one portal per event.
    portals =
      if s.type == :state_view do
        for {event, k} <- Enum.with_index(s.reads),
            from <- [Map.get(producers, event, [])],
            not Enum.any?(from, fn {_, name, _} -> name == chapter end) do
          where =
            case from do
              [] -> "produced elsewhere"
              [{cn, _, slice} | _] -> "ch. #{cn} · #{slice}"
            end

          target =
            case from do
              [{cn, _, _} | _] -> cn
              [] -> nil
            end

          Map.merge(base, %{
            id: id.("r", k),
            kind: :portal,
            name: event,
            module: nil,
            fields: [{where, "", nil}],
            target: target
          })
        end
      else
        []
      end

    %{i: i, slice: s, who: who, flow: flow, events: events ++ portals}
  end

  defp view_name(%Slice{read_model: %Element{name: name}}) when is_binary(name), do: name
  defp view_name(%Slice{name: name}), do: name

  defp node_h(%{kind: :access}), do: 28

  defp node_h(%{fields: fields}),
    do:
      @head + max(min(length(fields), @max_rows + 1), 0) * @row +
        if(fields == [], do: 4, else: @pad)

  defp lane_height(columns, lane) do
    columns
    |> Enum.map(fn c ->
      c |> Map.fetch!(lane) |> Enum.map(&(node_h(&1) + @gap)) |> Enum.sum() |> Kernel.-(@gap)
    end)
    |> Enum.max(fn -> 0 end)
    |> max(@head + 4)
  end

  defp stack(nodes, x, y0) do
    {placed, _} =
      Enum.map_reduce(nodes, y0, fn node, y ->
        h = node_h(node)
        {Map.merge(node, %{x: x, y: y, w: @node_w, h: h}), y + h + @gap}
      end)

    placed
  end

  def max_rows, do: @max_rows

  defp edges(placed) do
    events =
      for c <- placed, n <- c.events, n.kind == :event, reduce: %{} do
        acc -> Map.put_new(acc, n.name, n)
      end

    views = for c <- placed, n <- c.flow, n.kind == :view, into: %{}, do: {n.name, n}

    placed
    |> Enum.flat_map(fn c ->
      s = c.slice

      case s.type do
        _ when s.status == :retired or s.type == :repeat ->
          []

        :state_change ->
          [cmd] = c.flow
          for e <- c.events, do: {cmd, e, :produces}

        :automation ->
          [proc] = c.who
          [cmd] = c.flow
          todo = if is_binary(s.todo), do: views[s.todo]

          [{proc, cmd, :issues}] ++
            for(e <- c.events, do: {cmd, e, :produces}) ++
            if(todo, do: [{todo, proc, :todo}], else: [])

        :state_view ->
          [view] = c.flow
          portals = for p <- c.events, p.kind == :portal, do: {p, view, :reads}
          local = for name <- s.reads, e <- List.wrap(events[name]), do: {e, view, :reads}
          local ++ portals
      end
    end)
    |> Enum.with_index()
    |> Enum.map(fn {{from, to, kind}, i} ->
      %{id: "x#{i}", from: from.id, to: to.id, kind: kind, path: path(from, to)}
    end)
  end

  # Downwards inside a column (command → event, processor → command); upwards
  # into a view or a processor (event → view, view → processor).
  defp path(from, to) do
    fx = from.x + div(from.w, 2)
    tx = to.x + div(to.w, 2)

    {y1, y2} = if from.y < to.y, do: {from.y + from.h, to.y}, else: {from.y, to.y + to.h}

    if fx == tx do
      "M#{fx},#{y1} L#{tx},#{y2}"
    else
      mid = div(y1 + y2, 2)
      "M#{fx},#{y1} C#{fx},#{mid} #{tx},#{mid} #{tx},#{y2}"
    end
  end

  ## Fields

  defp command_fields(nil), do: []

  defp command_fields(module) do
    if Code.ensure_loaded?(module) and function_exported?(module, :__schema__, 1) do
      generated =
        if function_exported?(module, :__datumo_generated__, 0),
          do: module.__datumo_generated__(),
          else: []

      for f <- module.__schema__(:fields) do
        {to_string(f), type_name(module.__schema__(:type, f)), if(f in generated, do: :generated)}
      end
    else
      struct_fields(module, [])
    end
  end

  defp event_fields(%Element{module: nil}), do: []
  defp event_fields(%Element{module: module, tags: tags}), do: struct_fields(module, tags || [])

  defp struct_fields(module, tags) do
    if Code.ensure_loaded?(module) and function_exported?(module, :__struct__, 0) do
      module.__struct__()
      |> Map.from_struct()
      |> Map.keys()
      |> Enum.sort()
      |> Enum.map(fn f ->
        name = to_string(f)
        tag? = name in tags or String.replace_suffix(name, "_id", "") in tags
        {name, "", if(tag?, do: :tag)}
      end)
    else
      []
    end
  end

  defp type_name({:array, t}), do: "[" <> type_name(t) <> "]"
  defp type_name({:map, _}), do: "map"
  defp type_name({:parameterized, {Ecto.Embedded, %{cardinality: :many}}}), do: "[embed]"
  defp type_name({:parameterized, {Ecto.Embedded, _}}), do: "embed"
  defp type_name({:parameterized, {Ecto.Enum, _}}), do: "enum"
  defp type_name({:parameterized, {mod, _}}), do: short(mod)
  defp type_name({:parameterized, mod, _}), do: short(mod)
  defp type_name(Ecto.UUID), do: "uuid"

  defp type_name(t) when is_atom(t),
    do: if(String.starts_with?(to_string(t), "Elixir."), do: short(t), else: to_string(t))

  defp type_name(_), do: "?"

  defp short(mod), do: mod |> Module.split() |> List.last()
end
