defmodule Datumo.IDE.Layout do
  @moduledoc false
  # The model laid out as an event model, computed, never stored: one page per
  # chapter, one column per slice in the model's order, the lanes (one per actor, the
  # information flow, the events). Plain data — the page renders it.
  #
  # Node: %{id, kind, name, module, fields, x, y, w, h, slice, column}
  #   kind: :command | :event | :view | :processor | :access | :portal | :repeat
  #     | :refusal (a reason the step can refuse with, since 0.7.108)
  #     | :screen (a step's wireframe, `rows` from `Datumo.Model.Wireframe`)
  #   fields: [{name, type, flag}] with flag :tag | :generated | nil
  # Edge: %{id, from, to, kind} with kind :produces | :reads | :todo | :issues
  #   | :shows (view → its screen) | :opens (screen → its command)
  #   | :navigates (a screen → the next one, derived)
  # Portal: an event a view reads that another chapter produces, drawn under
  #   the view and pointing at where it comes from.
  # Repeat: a step that shows another slice again; one node in the flow,
  #   pointing at the original's chapter.

  alias Datumo.Model
  alias Datumo.IDE.Lanes
  alias Datumo.Model.{Element, Slice, Wireframe}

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
  @max_table_rows 5
  @wire_row 15
  @nav_lift 22

  def node_w, do: @node_w
  def head, do: @head
  def row, do: @row

  @doc """
  Every chapter's page: `[%{n, name, slices, width, height, lanes, nodes, edges}]`.
  `lands: true` (the app lands on the story, `Datumo.Loop.story?/1`) adds an
  arrow from each state change to the result frame it lands on.
  """
  def chapters(%Model{} = model, report \\ nil, opts \\ []) do
    # the slices' chapters, for repeats to point at: {:home, slice name} → n
    homes =
      for {chapter, n} <- Enum.with_index(model.chapters, 1),
          %Slice{type: type} = s <- chapter.slices,
          type != :repeat,
          into: %{},
          do: {{:home, s.name}, n}

    originals =
      for {_, %Slice{type: type} = s} <- Model.all_slices(model),
          type != :repeat,
          into: %{},
          do: {{:slice, s.name}, s}

    chapters =
      for {chapter, n} <- Enum.with_index(model.chapters, 1),
          into: %{},
          do: {{:chapter, chapter.name}, {n, chapter.slices}}

    producers =
      producers(model)
      |> Map.merge(homes)
      |> Map.merge(originals)
      |> Map.merge(chapters)
      |> Map.merge(previous_frames(model, originals))
      |> Map.put(:lands, Keyword.get(opts, :lands, false) && result_frames(model))
      |> Map.put(:events_lane, events_lane(model))
      |> Map.put(:actors, model.actors || [])

    ctx = Wireframe.context(model)

    model.chapters
    |> Enum.with_index(1)
    |> Enum.map(fn {chapter, n} -> chapter(n, chapter, producers, ctx, report) end)
  end

  @doc "The events lane's name: `Datumo.Model.Diagram.events_lane/1`."
  defdelegate events_lane(model), to: Datumo.Model.Diagram

  # state change → the names of its told result frames (Datumo.Loop).
  defp result_frames(model) do
    for {_, %Slice{type: :state_change, status: status} = s} <- Model.slices(model),
        status != :retired,
        into: %{},
        do: {s.name, Enum.map(Datumo.Loop.result_frames(model, s.name), & &1.name)}
  end

  # Each view step's previous frame (since 0.7.98): the story of the step
  # that last showed the same view with the same args, for the change
  # between them. {:prev, step name} → story | nil.
  defp previous_frames(model, originals) do
    {frames, _} =
      Enum.reduce(Model.steps(model), {%{}, %{}}, fn {_, s}, {frames, last} ->
        original = if s.type == :repeat, do: originals[{:slice, s.repeats}], else: s

        if match?(%Slice{type: :state_view}, original) and told_view?(s.read_model) do
          story = s.read_model.story
          key = {original.name, story.args}
          {Map.put(frames, {:prev, s.name}, last[key]), Map.put(last, key, story)}
        else
          {frames, last}
        end
      end)

    frames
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

  defp chapter(n, chapter, producers, ctx, report) do
    columns =
      chapter.slices
      |> Enum.with_index()
      |> Enum.map(fn {slice, i} ->
        n
        |> column(i, slice, chapter.name, producers, report)
        |> with_screen(n, chapter.name, ctx)
      end)

    lands = producers[:lands]

    nav? =
      Enum.any?(columns, fn c ->
        Enum.any?(Wireframe.arrows(c.slice, ctx), &(elem(&1, 2) == chapter.name))
      end)

    # Event Modeling's top lanes, as the overview draws them
    # (`Datumo.IDE.Lanes`): a lane per person (since 0.7.105), per role,
    # then the system's
    keys = actor_lanes(columns, producers[:actors] || [])

    y_who = if nav?, do: @top + @nav_lift, else: @top

    {actor_lanes, y_flow} =
      Enum.map_reduce(keys, y_who, fn {key, name}, y ->
        h = lane_height(Enum.filter(columns, &(key in column_lanes(&1))), :who)
        {%{key: key, name: name, y: y, h: h + 2 * @lane_pad}, y + h + 2 * @lane_pad}
      end)

    lane_y = Map.new(actor_lanes, &{&1.key, &1.y})

    flow_h = lane_height(columns, :flow)
    events_h = lane_height(columns, :events)
    y_events = y_flow + flow_h + 2 * @lane_pad
    height = y_events + events_h + 2 * @lane_pad + 40
    width = @left + max(length(columns), 1) * @col + 60

    placed =
      Enum.map(columns, fn c ->
        x = @left + c.i * @col + div(@col - @node_w, 2)

        c
        |> Map.put(:x, x)
        |> Map.update!(:who, &in_lanes(&1, column_lanes(c), lane_y, x, y_who))
        |> Map.update!(:flow, &stack(&1, x, y_flow + @lane_pad))
        |> Map.update!(:events, &stack(&1, x, y_events + @lane_pad))
      end)

    nodes = Enum.flat_map(placed, &(&1.who ++ &1.flow ++ &1.events))

    %{
      n: n,
      name: chapter.name,
      width: width,
      height: height,
      lanes:
        Enum.map(actor_lanes, &Map.delete(&1, :key)) ++
          [
            %{name: "information flow", y: y_flow, h: flow_h + 2 * @lane_pad},
            %{name: producers.events_lane, y: y_events, h: events_h + 2 * @lane_pad}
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
      edges:
        (edges(placed) ++ screen_edges(placed, chapter.name, ctx) ++ land_edges(placed, lands))
        |> number()
    }
  end

  def slice_id(n, i), do: "s#{n}-#{i + 1}"

  # Whose lane a column's top nodes go in: its slice's access (a repeat's
  # original's); an automation's processor in the system's; nil when nobody
  # sees the step (it has nothing up there).
  defp column_lanes(%{who: []}), do: []
  defp column_lanes(%{slice: s, original: nil}), do: Lanes.of(s, s)
  defp column_lanes(%{slice: s, original: original}), do: Lanes.of(s, original)

  # A column's top nodes in each lane it sits in (a view people share, in
  # each of theirs); a copy's id takes the lane's place.
  defp in_lanes(nodes, lanes, lane_y, x, y_who) do
    case lanes do
      [] ->
        stack(nodes, x, y_who + @lane_pad)

      _ ->
        lanes
        |> Enum.with_index()
        |> Enum.flat_map(fn {key, k} ->
          copies = if k == 0, do: nodes, else: Enum.map(nodes, &%{&1 | id: "#{&1.id}-#{k + 1}"})
          stack(copies, x, Map.get(lane_y, key, y_who) + @lane_pad)
        end)
    end
  end

  defp actor_lanes(columns, actors) do
    keys = Lanes.ordered(actors, Enum.flat_map(columns, &column_lanes/1))

    # a chapter nobody sees still has its top lane
    if keys == [], do: [{nil, "who"}], else: keys
  end

  # A retired slice (a tombstone) keeps only its events: no actor, no
  # command or view, no portals.
  defp column(n, i, %Slice{status: :retired} = s, _chapter, _producers, _report) do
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

    %{i: i, slice: s, original: s, who: [], flow: [], events: events}
  end

  # A step: a slice where it's built, or a repeat retelling it later (since
  # 0.7.96 a repeat is a whole column too: its own lines, drawn lighter,
  # pointing at the original). `original` is the slice the step tells.
  defp column(n, i, %Slice{} = s, chapter, producers, report) do
    repeat? = s.type == :repeat
    original = if repeat?, do: producers[{:slice, s.repeats}], else: s
    id = fn kind, k -> "n#{n}-#{i + 1}-#{kind}#{k}" end

    base =
      %{slice: slice_id(n, i), column: i}
      |> Map.merge(
        if repeat?,
          do: %{repeat: true, original: s.repeats, target: producers[{:home, s.repeats}]},
          else: %{}
      )

    if original == nil do
      # a repeat of a slice the model doesn't have (an imported model)
      flow = [
        Map.merge(base, %{
          id: id.("r", ""),
          kind: :repeat,
          name: s.repeats,
          module: nil,
          fields: [{"repeats", "", []}]
        })
      ]

      %{i: i, slice: s, original: nil, who: [], flow: flow, events: []}
    else
      step(i, s, original, base, id, chapter, producers, report)
    end
  end

  defp step(i, s, original, base, id, chapter, producers, report) do
    outcome = report && Map.get(report.stories, s.name)
    # a step whose story fails is drawn red, its computed result beside it
    base = if match?({:fail, _, _}, outcome), do: Map.put(base, :failed, true), else: base

    # A repeat's top is its original's (since 0.7.106), as in the overview:
    # the same step shown again, the same screen, in its people's lanes.
    who =
      cond do
        original.type == :automation ->
          [
            Map.merge(base, %{
              id: id.("p", ""),
              kind: :processor,
              name: original.processor.name,
              module: original.processor.module,
              fields: todo_fields(s)
            })
          ]

        # nobody sees it: nothing in an actor's lane, as in Event Modeling
        original.access == nil ->
          []

        true ->
          [
            Map.merge(base, %{
              id: id.("a", ""),
              kind: :access,
              name: to_string(original.access),
              module: nil,
              fields: []
            })
          ]
      end

    flow =
      case original.type do
        :state_view ->
          [
            Map.merge(base, %{
              id: id.("v", ""),
              kind: :view,
              name: view_name(original),
              module: original.read_model.module,
              fields: if(told_view?(s.read_model), do: [], else: [no_story()]),
              table: table(s.read_model, original.read_model, producers[{:prev, s.name}]),
              hint: "reads, every step: " <> Enum.join(original.reads, ", ")
            })
          ] ++ computed(base, id, outcome, {:view, view_names(original.read_model)})

        _ ->
          [
            Map.merge(base, %{
              id: id.("c", ""),
              kind: :command,
              name: original.command.name,
              module: original.command.module,
              fields: line_fields(:command, s.command, original.command)
            })
            |> also_decides(s)
          ]
      end

    events =
      for {e, k} <- Enum.with_index(step_events(s)) do
        Map.merge(base, %{
          id: id.("e", k),
          kind: :event,
          name: e.name,
          module: e.module,
          fields: line_fields(:event, e, e)
        })
      end ++
        if(original.type == :state_view, do: [], else: computed(base, id, outcome, :decide)) ++
        refusals(s, base, id)

    # What the step reads from outside its chapter: produced in a chapter
    # before (the story runs chapter after chapter), or nowhere in it.
    {n, slices} = producers[{:chapter, chapter}]

    above =
      slices |> Enum.take(i) |> Enum.flat_map(&step_events/1) |> MapSet.new(& &1.name)

    portals =
      if original.type == :state_view do
        for {event, k} <- Enum.with_index(step_reads(s, original)),
            not MapSet.member?(above, event),
            from = Map.get(producers, event, []),
            earlier = Enum.filter(from, fn {cn, _, _} -> cn < n end),
            earlier != [] or from == [] do
          from = if earlier != [], do: earlier, else: from

          where =
            case from do
              [] -> "from outside the story"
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
            fields: [{where, "", []}],
            target: target
          })
          |> Map.delete(:repeat)
        end
      else
        []
      end

    %{i: i, slice: s, original: original, who: who, flow: flow, events: events ++ portals}
  end

  # How the step can refuse (since 0.7.108), as Adam Dymitruk draws errors:
  # one red chip per reason its scenarios expect, beside its events, its
  # `says:` and `because:` on hover. On the step itself, not its repeats.
  def refusal_reasons(%Slice{type: :state_change, scenarios: scenarios})
      when is_list(scenarios) do
    scenarios
    |> Enum.filter(&is_binary(&1.error))
    |> Enum.group_by(& &1.error)
    |> Enum.map(fn {reason, [first | _] = all} ->
      {first.line || 0, reason, Enum.find_value(all, & &1.says),
       Enum.find_value(all, &Map.get(&1, :because))}
    end)
    |> Enum.sort()
    |> Enum.map(fn {_line, reason, says, because} -> {reason, says, because} end)
  end

  def refusal_reasons(_slice), do: []

  defp refusals(s, base, id) do
    for {{reason, says, because}, k} <- Enum.with_index(refusal_reasons(s)) do
      Map.merge(base, %{
        id: id.("x", k),
        kind: :refusal,
        name: reason,
        module: nil,
        fields: [],
        hint:
          Enum.join(
            [if(says, do: "says: " <> says, else: "says: (no words)")] ++
              if(because, do: ["because: " <> because], else: []),
            "\n"
          )
      })
    end
  end

  # What a view step reads: its own `reads` (since 0.7.94), or, on a line of
  # before, the view's.
  defp step_reads(%Slice{story: %{reads: reads}}, _original) when is_list(reads), do: reads
  defp step_reads(%Slice{type: :repeat}, _original), do: []
  defp step_reads(_s, original), do: original.reads

  # When the story check of the step failed with a computed value: what it
  # computed, under the written lines (since 0.7.96).
  defp computed(base, id, {:fail, _message, value}, kind) when value != nil do
    lines =
      case {kind, value} do
        {{:view, names}, rows} when is_list(rows) -> Enum.map(rows, &row_text(&1, names))
        {{:view, names}, row} -> [row_text(row, names)]
        {:decide, {:ok, events}} -> Enum.map(events, &event_text/1)
        {:decide, other} -> [value_text(other)]
      end

    [
      Map.merge(Map.drop(base, [:repeat, :failed, :original, :target]), %{
        id: id.("x", ""),
        kind: :computed,
        name: "computed",
        module: nil,
        fields: Enum.map(if(lines == [], do: ["(nothing)"], else: lines), &{&1, "", []})
      })
    ]
  end

  defp computed(_base, _id, _outcome, _kind), do: []

  defp event_text(%{__struct__: module} = event) do
    name = module |> Module.split() |> List.last()
    values = event |> Map.from_struct() |> Map.values() |> Enum.map_join(" · ", &value_text/1)
    name <> " · " <> values
  end

  defp event_text(other), do: value_text(other)

  # A row as the frame writes it: its values, in the view's field order.
  defp row_text(row, names) when is_map(row) do
    names = if names == [], do: row |> Map.keys() |> Enum.sort(), else: names
    Enum.map_join(names, " · ", &value_text(Map.get(row, &1)))
  end

  defp row_text(other, _names), do: value_text(other)

  defp view_names(%Element{fields: fields}) when is_list(fields), do: Keyword.keys(fields)
  defp view_names(_), do: []

  # A step with a screen: its wireframe in the top lane, in place of who may
  # call it (the wireframe's title says who). A repeat without a screen of
  # its own shows its original's (since 0.7.106).
  defp with_screen(c, n, chapter, ctx) do
    case Map.get(c.slice, :screen) || (c.original && Map.get(c.original, :screen)) do
      nil ->
        c

      screen when c.slice.status != :retired ->
        node = %{
          slice: slice_id(n, c.i),
          column: c.i,
          id: "n#{n}-#{c.i + 1}-w",
          kind: :screen,
          name: screen,
          module: nil,
          fields: [],
          rows: Wireframe.rows(Map.put(c.slice, :screen, screen), chapter, ctx),
          repeat: c.slice.type == :repeat
        }

        %{c | who: [node | Enum.reject(c.who, &(&1.kind == :access))]}

      _ ->
        c
    end
  end

  defp view_name(%Slice{read_model: %Element{name: name}}) when is_binary(name), do: name
  defp view_name(%Slice{name: name}), do: name

  defp node_h(%{kind: :access}), do: 28

  defp node_h(%{kind: :view, table: table}) when table != nil,
    do: @head + table_lines(table) * @row + @pad

  defp node_h(%{kind: :screen, rows: rows}), do: length(rows) * @wire_row + 2 * @pad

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
  def max_table_rows, do: @max_table_rows

  @doc false
  # The lines a view's frame takes: its args, then its fields (a record) or
  # its columns' names and rows, or the note that it shows none.
  def table_lines(%{one: true, fields: fields} = t), do: args_line(t) + max(length(fields), 1)

  def table_lines(%{rows: rows, more: more} = t),
    do:
      args_line(t) + 1 + max(length(rows), 1) + if(more > 0, do: 1, else: 0) +
        if(Map.get(t, :removed, 0) > 0, do: 1, else: 0)

  def table_lines(%{none: true} = t), do: args_line(t) + 1

  defp args_line(%{args: nil}), do: 0
  defp args_line(_), do: 1
  def wire_row, do: @wire_row

  # Per step (since 0.7.96): a command into its events; a view step's reads
  # from the event lines above it (`:forward` when the only producer is
  # below: what `Datumo.Rules.LeftOnly` refuses); a to-do view into its
  # processor; a processor into its command.
  defp edges(placed) do
    Enum.flat_map(placed, fn c ->
      s = c.slice
      original = c.original

      cond do
        original == nil or s.status == :retired ->
          []

        original.type == :state_view ->
          [view | _] = c.flow
          portals = for p <- c.events, p.kind == :portal, into: %{}, do: {p.name, p}

          # A view of before (no rows on its lines) says all it reads on its
          # owning step: nothing there reads ahead.
          stepped? = told_view?(s.read_model)

          for type <- step_reads(s, original),
              edge = read_edge(type, c, placed, portals, view, stepped?),
              edge != nil,
              do: edge

        true ->
          [cmd | _] = c.flow
          produced = for e <- c.events, e.kind == :event, do: {cmd, e, :produces}

          case c.who do
            [%{kind: :processor} = proc | _] ->
              todo =
                if is_binary(original.todo) do
                  match = &(&1.kind == :view and &1.name == todo_name(original))
                  latest(placed, c.i, match) || earliest_after(placed, c.i, match)
                end

              [{proc, cmd, :issues}] ++
                produced ++ if(todo, do: [{todo, proc, :todo}], else: [])

            _ ->
              produced
          end
      end
    end)
  end

  defp todo_name(%Slice{todo: todo}), do: todo

  defp read_edge(type, c, placed, portals, view, stepped?) do
    match = &(&1.kind == :event and &1.name == type)

    cond do
      above = latest(placed, c.i, match) ->
        {above, view, :reads}

      portal = portals[type] ->
        {portal, view, :reads}

      below = earliest_after(placed, c.i, match) ->
        {below, view, if(stepped?, do: :forward, else: :reads)}

      true ->
        nil
    end
  end

  # The last node matching in the columns before `i`.
  defp latest(placed, i, match) do
    placed
    |> Enum.filter(&(&1.i < i))
    |> Enum.flat_map(&(&1.who ++ &1.flow ++ &1.events))
    |> Enum.filter(match)
    |> List.last()
  end

  defp earliest_after(placed, i, match) do
    placed
    |> Enum.filter(&(&1.i > i))
    |> Enum.flat_map(&(&1.who ++ &1.flow ++ &1.events))
    |> Enum.find(match)
  end

  # A screen and its step: a view shows on it, a command is issued from it;
  # and from one screen to the next (`Datumo.Model.Wireframe.arrows/2`).
  defp screen_edges(placed, chapter, ctx) do
    screens = for c <- placed, node <- c.who, node.kind == :screen, do: {c, node}

    own =
      for {c, screen} <- screens, node <- c.flow do
        case node.kind do
          :view -> {node, screen, :shows}
          :command -> {screen, node, :opens}
          _ -> nil
        end
      end

    navigates =
      for {c, from} <- screens,
          {command, to, ^chapter} <- Wireframe.arrows(c.slice, ctx),
          {t, target} <- screens,
          target.name == to,
          # to the step, not each repeat showing its original's screen again
          t.slice.type != :repeat or Map.get(t.slice, :screen) != nil,
          %Slice{name: ^command} <- [Wireframe.original(t.slice, ctx.by_name)],
          do: {from, target, :navigates}

    Enum.reject(own, &is_nil/1) ++ navigates
  end

  # A state change → the first of its result frames told right after it in
  # this chapter (since 0.7.98, when the app lands on the story).
  defp land_edges(_placed, lands) when lands in [nil, false], do: []

  defp land_edges(placed, lands) do
    for c <- placed,
        match?(%Slice{type: :state_change}, c.slice),
        frames = Map.get(lands, c.slice.name, []),
        frames != [],
        [cmd | _] = c.flow,
        target =
          placed
          |> Enum.drop(c.i + 1)
          |> Enum.take_while(&match?(%Slice{type: :state_view}, &1.original))
          |> Enum.find(&(&1.original.name in frames)),
        target != nil,
        [view | _] = target.flow,
        do: {cmd, view, :lands}
  end

  defp number(edges) do
    edges
    |> Enum.with_index()
    |> Enum.map(fn {{from, to, kind}, i} ->
      %{id: "x#{i}", from: from.id, to: to.id, kind: kind, path: path(from, to, kind)}
    end)
  end

  # From one screen to the next: an arc over the screens.
  defp path(from, to, :navigates) do
    x1 = from.x + div(from.w, 2) + 14
    x2 = to.x + div(to.w, 2) - 14
    lift = @nav_lift + 6

    "M#{x1},#{from.y} C#{x1},#{from.y - lift} #{x2},#{to.y - lift} #{x2},#{to.y}"
  end

  # A landing: from the command's side to the result frame's, over the lane.
  defp path(from, to, :lands) do
    x1 = from.x + from.w
    y1 = from.y + 10
    x2 = to.x
    y2 = to.y + 10

    "M#{x1},#{y1} C#{x1 + 30},#{y1 - 26} #{x2 - 30},#{y2 - 26} #{x2},#{y2}"
  end

  defp path(from, to, _kind), do: path(from, to)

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

  # A line's fields as its sticky note says them (since 0.7.96): `{name,
  # value, markers}`; a line without values shows its types and says it has
  # no story yet.
  defp line_fields(_kind, nil, _), do: []

  defp line_fields(kind, %Element{story: %{values: values} = story} = line, shape) do
    personal = Keyword.keys(shape.personal || [])
    one_of = Keyword.keys(shape.one_of || line.one_of || [])
    tags = shape.tags || []
    sources = Map.new(story.sources)

    for {field, value} <- values do
      name = to_string(field)

      markers =
        case kind do
          :command ->
            [
              Map.has_key?(sources, field) && {:generated, sources[field]},
              field in (shape.optional || []) && :optional,
              field in one_of && :one_of
            ]

          :event ->
            [
              tag?(name, tags) && :tag,
              field in personal && :personal,
              field in story.derived && :derived
            ]
        end

      {name, value_text(value), Enum.filter(markers, & &1)}
    end
  end

  defp line_fields(:command, %Element{module: module}, _),
    do: command_fields(module) ++ [no_story()]

  defp line_fields(:event, %Element{} = e, _), do: event_fields(e) ++ [no_story()]

  defp no_story, do: {"no story yet", "", [:note]}

  defp tag?(name, tags), do: name in tags or String.replace_suffix(name, "_id", "") in tags

  # An automation's to-do row, on its processor.
  defp todo_fields(%Slice{story: %{todo_row: row}}) when row not in [nil, []] do
    for {field, value} <- row, do: {to_string(field), value_text(value), [:row]}
  end

  defp todo_fields(_), do: []

  defp told_view?(%Element{story: %{one: _}}), do: true
  defp told_view?(_), do: false

  # A view step's frame: the rows it shows (five at most) or its record.
  @doc false
  # A view step's frame: its record, or its rows cut at `max_table_rows/0`.
  def table(line, shape, prev \\ nil)

  def table(%Element{story: %{one: _} = story}, shape, prev) do
    marks = Map.new((shape.story && shape.story[:marks]) || []) |> Map.merge(Map.new(story.marks))

    names =
      case shape.fields do
        fields when is_list(fields) and fields != [] -> Keyword.keys(fields)
        _ -> story_names(story)
      end

    args =
      story.args &&
        Enum.map_join(story.args, ", ", fn {k, v} -> "#{k} = #{value_text(v)}" end)

    if story.one do
      fields =
        case story.row do
          nil ->
            [{"no record", "", [:note]}]

          row ->
            before = prev_record(prev)

            for name <- names do
              changed =
                if before != :none and Map.get(before || %{}, name) != Map.get(row, name),
                  do: [:changed],
                  else: []

              {to_string(name), value_text(Map.get(row, name)), mark(marks[name]) ++ changed}
            end
        end

      %{one: true, args: args, fields: fields}
    else
      rows = story.rows || []
      {shown, rest} = Enum.split(rows, @max_table_rows)
      {delta, removed} = row_delta(shown, rows, prev, names)

      %{
        one: false,
        args: args,
        cols: Enum.map(names, &{to_string(&1), mark(marks[&1])}),
        rows: for(row <- shown, do: Enum.map(names, &value_text(Map.get(row, &1)))),
        delta: delta,
        removed: removed,
        more: length(rest)
      }
    end
  end

  def table(_line, _shape, _prev), do: nil

  # The record the view showed before: `:none` when it hasn't shown yet.
  defp prev_record(%{one: true, row: row}), do: row
  defp prev_record(_), do: :none

  # Each shown row against the view's previous frame: `:added` (no row with
  # its ids before), `:changed` (its ids, other values) or `:same`; and how
  # many rows before have gone. No marks on a view's first frame.
  defp row_delta(shown, rows, %{one: false, rows: before}, names) do
    before = before || []
    ids = Enum.filter(names, &String.ends_with?(to_string(&1), "_id"))
    key = fn row -> if ids == [], do: row, else: Map.take(row, ids) end
    keys = MapSet.new(before, key)

    delta =
      for row <- shown do
        cond do
          row in before -> :same
          MapSet.member?(keys, key.(row)) -> :changed
          true -> :added
        end
      end

    now = MapSet.new(rows, key)
    {delta, Enum.count(before, &(not MapSet.member?(now, key.(&1))))}
  end

  defp row_delta(shown, _rows, _prev, _names), do: {Enum.map(shown, fn _ -> :same end), 0}

  defp story_names(%{rows: [row | _]}), do: Map.keys(row)
  defp story_names(%{row: row}) when is_map(row), do: Map.keys(row)
  defp story_names(_), do: []

  defp mark(nil), do: []
  defp mark(:step), do: [:step]
  defp mark({:derived, _}), do: [:derived]
  defp mark({:from, _}), do: [:from]

  @doc false
  def value_text(v), do: Datumo.Model.Diagram.value_text(v)

  defp command_fields(nil), do: []

  defp command_fields(module) do
    if Code.ensure_loaded?(module) and function_exported?(module, :__schema__, 1) do
      generated =
        if function_exported?(module, :__datumo_generated__, 0),
          do: module.__datumo_generated__(),
          else: []

      for f <- module.__schema__(:fields) do
        {to_string(f), type_name(module.__schema__(:type, f)),
         if(f in generated, do: [:generated], else: [])}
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
        {name, "", if(tag?(name, tags), do: [:tag], else: [])}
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
  # A step's events: on an original, not the outcomes its repeats tell
  # (`Element.outcome_of`, since 0.7.111): those stand where the repeat does.
  defp step_events(%Slice{type: :repeat, produces: produces}), do: List.wrap(produces)

  defp step_events(%Slice{produces: produces}),
    do: Enum.reject(List.wrap(produces), &Map.get(&1, :outcome_of))

  # The original's command says the other outcomes its decider chooses, and
  # where the timeline tells them.
  defp also_decides(command, %Slice{type: :repeat}), do: command

  defp also_decides(command, %Slice{produces: produces}) do
    case for(e <- List.wrap(produces), Map.get(e, :outcome_of), do: "#{e.name} (#{e.outcome_of})") do
      [] -> command
      others -> Map.put(command, :hint, "can also decide: " <> Enum.join(others, ", "))
    end
  end
end
