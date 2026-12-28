defmodule Datumo.Model.Diagram do
  @moduledoc """
  The model as pictures: a self-contained HTML page and Mermaid, computed
  from the model itself (`%Datumo.Model{}`), never drawn by hand.

      Datumo.Model.Diagram.html(Library.Model.__datumo_model__())
      Datumo.Model.Diagram.mermaid(Library.Model.__datumo_model__())

  Or `mix datumo.model --format html --output model.html`.

  The **HTML** page needs no server and no JavaScript. Its first page is the
  index: every chapter with its slices and scenarios counted. Each chapter is
  a page of its own, laid out as an event model: one column per slice, in
  the model's order, over Event Modeling's lanes,

    * **the top lanes**: one per person a step is `by` (since 0.7.105,
      `Bo (Student)`), one per role for steps that name no one, then
      `System (Automation)`: a step's screen, an automation's processor, or
      who may call it (its `access`); nothing for a step nobody sees;
    * **information flow**: a state change's or automation's command, a state
      view's read model;
    * **the app's events** (the lane takes the model's name): the events a
      slice produces;

  with arrows from a command to its events, from an event to the views in
  the chapter that read it, from a view to the automation whose to-do list it
  is, and from a processor to its command. Under the picture, each slice's
  card: its modules, what it reads and from which chapter, and its
  scenarios as given → when → then.

  **Mermaid** is a `flowchart` with a subgraph per slice (and per chapter),
  for READMEs, docs and Livebook (`Kino.Mermaid`).

  Both take `chapter:` to draw one chapter (its name or its position, from
  1).

  The picture only shows the model; it doesn't edit it. The model stays in
  code.
  """

  alias Datumo.Model
  alias Datumo.Model.{Element, Scenario, Slice, Wireframe}

  @doc "The model as one self-contained HTML page."
  def html(%Model{} = model, opts \\ []) do
    chapters = chapters(model, opts)
    producers = producers(model)
    v = Keyword.get(opts, :verification)
    env = env(model)

    IO.iodata_to_binary([
      "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n",
      "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n",
      "<title>",
      esc(model.name || "Event model"),
      "</title>\n<style>",
      css(),
      "</style>\n",
      Keyword.get(opts, :head, ""),
      "</head>\n<body>\n",
      header(model, chapters, v),
      "<main>\n",
      index(chapters, v),
      verification_page(chapters, v),
      Enum.map(chapters, &chapter_page(&1, producers, v, env)),
      "</main>\n</body>\n</html>\n"
    ])
  end

  @doc "The model as a Mermaid `flowchart`."
  def mermaid(%Model{} = model, opts \\ []) do
    chapters = chapters(model, opts)
    producers = producers(model)
    ids = ids(model)

    produced_here =
      for {_, _, slices} <- chapters, s <- slices, e <- s.produces, into: MapSet.new(), do: e.name

    views_here =
      for {_, _, slices} <- chapters,
          s <- slices,
          s.type == :state_view,
          into: MapSet.new(),
          do: view_name(s)

    body =
      for {n, chapter, slices} <- chapters do
        [
          "  subgraph c#{n}[\"",
          label(chapter.name),
          "\"]\n    direction LR\n",
          Enum.map(slices, &mermaid_slice(&1, ids)),
          "  end\n"
        ]
      end

    # Events read here but produced in other chapters (or elsewhere).
    outside =
      for {_, _, slices} <- chapters,
          s <- slices,
          event <- s.reads,
          event not in produced_here,
          uniq: true do
        where = producers |> Map.get(event, []) |> Enum.map(&elem(&1, 0))
        note = if where == [], do: "produced elsewhere", else: Enum.join(where, ", ")

        [
          "  ",
          ids.event.(event),
          "[\"",
          label(event),
          "<br/><small>",
          label(note),
          "</small>\"]:::outside\n"
        ]
      end

    edges =
      for {_, _, slices} <- chapters, s <- slices do
        own =
          case s.type do
            :state_change ->
              for e <- s.produces, do: [ids.command.(s), " --> ", ids.event.(e.name)]

            :automation ->
              [[ids.processor.(s), " --> ", ids.command.(s)]] ++
                for(e <- s.produces, do: [ids.command.(s), " --> ", ids.event.(e.name)]) ++
                if(is_binary(s.todo) and s.todo in views_here,
                  do: [[ids.view.(s.todo), " -.-> ", ids.processor.(s)]],
                  else: []
                )

            :state_view ->
              for e <- s.reads, do: [ids.event.(e), " --> ", ids.view.(view_name(s))]
          end

        Enum.map(own, &["  ", &1, "\n"])
      end

    IO.iodata_to_binary([
      "flowchart LR\n",
      body,
      outside,
      edges,
      "  classDef command fill:#bfe9f7,stroke:#1593b8,color:#0b3a4a\n",
      "  classDef event fill:#ffd9b8,stroke:#e07a1f,color:#4a2508\n",
      "  classDef view fill:#c9f0d4,stroke:#2f9e55,color:#0f3a1e\n",
      "  classDef processor fill:#f6dcfa,stroke:#a650b8,color:#3d1446\n",
      "  classDef outside fill:#fff,stroke:#e07a1f,stroke-dasharray:4 3,color:#4a2508\n"
    ])
  end

  defp mermaid_slice(%Slice{} = s, ids) do
    nodes =
      case s.type do
        :state_change ->
          [node(ids.command.(s), s.command.name, "command") | events(s, ids)]

        :automation ->
          [
            node(ids.processor.(s), s.processor.name, "processor"),
            node(ids.command.(s), s.command.name, "command") | events(s, ids)
          ]

        :state_view ->
          [node(ids.view.(view_name(s)), view_name(s), "view")]
      end

    ["    subgraph ", ids.slice.(s), "[\"", label(s.name), "\"]\n", nodes, "    end\n"]
  end

  # An event produced by several slices is drawn once, in the first.
  defp events(s, ids),
    do:
      for(
        e <- s.produces,
        ids.first.(e.name) == s.name,
        do: node(ids.event.(e.name), e.name, "event")
      )

  defp node(id, name, class), do: ["      ", id, "[\"", label(name), "\"]:::", class, "\n"]

  # Mermaid ids: short and stable within one picture, never a name.
  defp ids(model) do
    slices = Model.slices(model) |> Enum.map(&elem(&1, 1))
    slice_ix = slices |> Enum.with_index(1) |> Map.new(fn {s, i} -> {s.name, i} end)

    events =
      (Enum.flat_map(slices, fn s -> Enum.map(s.produces, & &1.name) ++ s.reads end) ++
         model.produced_elsewhere)
      |> Enum.uniq()
      |> Enum.with_index(1)
      |> Map.new()

    views =
      slices
      |> Enum.filter(&(&1.type == :state_view))
      |> Enum.with_index(1)
      |> Map.new(fn {s, i} -> {view_name(s), i} end)

    first =
      for s <- Enum.reverse(slices), e <- s.produces, into: %{}, do: {e.name, s.name}

    %{
      first: fn event -> first[event] end,
      slice: fn s -> "s#{slice_ix[s.name]}" end,
      command: fn s -> "k#{slice_ix[s.name]}" end,
      processor: fn s -> "p#{slice_ix[s.name]}" end,
      event: fn name -> "e#{Map.fetch!(events, name)}" end,
      view: fn name -> if i = views[name], do: "v#{i}", else: "v_" <> slug(name) end
    }
  end

  defp label(text), do: text |> to_string() |> String.replace("\"", "#quot;")

  defp slug(text), do: text |> String.replace(~r/[^A-Za-z0-9]+/u, "_")

  ## Which chapters, and who produces what

  defp chapters(%Model{chapters: chapters}, opts) do
    # A repeat is a step of the timeline, not code: the diagram draws code.
    numbered =
      chapters
      |> Enum.with_index(1)
      |> Enum.map(fn {c, n} -> {n, c, Enum.reject(c.slices, &(&1.type == :repeat))} end)

    case Keyword.get(opts, :chapter) do
      nil ->
        numbered

      n when is_integer(n) ->
        Enum.filter(numbered, &(elem(&1, 0) == n)) |> found!(n)

      name ->
        Enum.filter(numbered, &(elem(&1, 1).name == name)) |> found!(name)
    end
  end

  defp found!([], wanted), do: raise(ArgumentError, "no chapter #{inspect(wanted)} in the model")
  defp found!(chapters, _), do: chapters

  # event name → [{chapter name, slice name}] of the slices that produce it
  @doc false
  def producers(model) do
    for {chapter, s} <- Model.slices(model), e <- s.produces, reduce: %{} do
      acc -> Map.update(acc, e.name, [{chapter, s.name}], &(&1 ++ [{chapter, s.name}]))
    end
  end

  defp view_name(%Slice{read_model: %Element{name: name}}) when is_binary(name), do: name
  defp view_name(%Slice{name: name}), do: name

  ## HTML: header and index

  defp header(model, chapters, v) do
    slices = for {_, _, ss} <- chapters, s <- ss, do: s
    scenarios = slices |> Enum.map(&length(&1.scenarios || [])) |> Enum.sum()

    [
      "<header><a class=\"home\" href=\"#index\">",
      esc(model.name || "Event model"),
      "</a><span class=\"meta\">",
      "#{length(chapters)} chapter(s) · #{length(slices)} slice(s) · #{scenarios} scenario(s)",
      "</span>",
      verification_chip(v),
      "</header>\n"
    ]
  end

  defp index(chapters, v) do
    rows =
      for {n, chapter, slices} <- chapters do
        counts = Enum.frequencies_by(slices, & &1.type)
        scenarios = slices |> Enum.map(&length(&1.scenarios || [])) |> Enum.sum()
        without = Enum.count(slices, &((&1.scenarios || []) == []))

        [
          "<tr><td class=\"n\">#{n}</td><td><a href=\"#c#{n}\">",
          esc(chapter.name),
          "</a></td><td class=\"n\">#{Map.get(counts, :state_change, 0)}</td>",
          "<td class=\"n\">#{Map.get(counts, :state_view, 0)}</td>",
          "<td class=\"n\">#{Map.get(counts, :automation, 0)}</td>",
          "<td class=\"n\">#{scenarios}</td>",
          "<td class=\"n#{if without > 0, do: " warn", else: ""}\">#{without}</td>",
          if(v, do: failing_cell(v, slices), else: ""),
          "</tr>\n"
        ]
      end

    [
      "<section class=\"page\" id=\"index\"><h1>Chapters</h1>\n",
      "<table class=\"index\"><thead><tr><th></th><th>Chapter</th>",
      "<th>State changes</th><th>State views</th><th>Automations</th>",
      "<th>Scenarios</th><th>Nothing checks</th>",
      if(v, do: "<th>Failing scenarios</th>", else: ""),
      "</tr></thead><tbody>\n",
      rows,
      "</tbody></table></section>\n"
    ]
  end

  ## HTML: the verification (`Datumo.Verify`), when given

  defp verification_chip(nil), do: ""

  defp verification_chip(v) do
    s = Datumo.Verify.summary(v)
    class = if Datumo.Verify.ok?(v), do: "ok", else: "bad"

    [
      "<a class=\"chip #{class}\" href=\"#verify\">",
      "#{s.passed} passing · #{s.failed} failing",
      if(v.rules, do: " · #{s.breaches} rule breach(es)", else: ""),
      "</a>"
    ]
  end

  defp failing_cell(v, slices) do
    failing =
      for s <- slices, {_, {:fail, _}} <- Map.get(v.scenarios, s.name, []), reduce: 0 do
        acc -> acc + 1
      end

    "<td class=\"n#{if failing > 0, do: " warn", else: ""}\">#{failing}</td>"
  end

  @doc false
  def verification_page(_chapters, nil), do: ""

  def verification_page(chapters, v) do
    s = Datumo.Verify.summary(v)

    located =
      for {n, chapter, slices} <- chapters,
          {slice, i} <- Enum.with_index(slices, 1),
          do: {n, i, chapter, slice}

    failing =
      for {n, i, _chapter, slice} <- located,
          {name, {:fail, message}} <- Map.get(v.scenarios, slice.name, []) do
        [
          "<li><a href=\"#c#{n}-s#{i}\">",
          esc(slice.name),
          "</a>: ",
          esc(name),
          "<details><summary>why it fails</summary><pre>",
          esc(message),
          "</pre></details></li>\n"
        ]
      end

    by_title =
      located
      |> Enum.map(fn {n, i, _chapter, slice} -> {slice.name, {n, i}} end)
      |> Enum.sort_by(fn {name, _} -> -String.length(name) end)

    link = fn title ->
      case List.keyfind(by_title, title, 0) do
        {_, {n, i}} -> ["<a href=\"#c#{n}-s#{i}\">", esc(title), "</a>"]
        nil -> esc(title)
      end
    end

    # A rule's message names its step first (`Title: …`): linked to it.
    linked = fn message ->
      case Enum.find(by_title, fn {name, _} -> String.starts_with?(message, name <> ":") end) do
        {name, _} ->
          [link.(name), esc(String.replace_prefix(message, name, ""))]

        nil ->
          esc(message)
      end
    end

    stories =
      for {title, {:fail, message, _}} <- Enum.sort(Map.get(v, :stories, %{})) do
        [
          "<li>",
          link.(title),
          "<details><summary>why it fails</summary><pre>",
          esc(message),
          "</pre></details></li>\n"
        ]
      end

    warnings =
      for {name, description, messages} <- v.warnings || [], messages != [] do
        [
          "<h3><code>",
          esc(inspect(name)),
          "</code> ",
          esc(description),
          " <span class=\"muted\">(#{length(messages)} pending)</span></h3>\n<ul class=\"pending\">",
          Enum.map(messages, &["<li>", linked.(&1), "</li>\n"]),
          "</ul>\n"
        ]
      end

    without =
      for {n, i, _chapter, slice} <- located,
          Datumo.Verify.slice_status(v, slice.name) == :none do
        ["<li><a href=\"#c#{n}-s#{i}\">", esc(slice.name), "</a></li>\n"]
      end

    rules =
      case v.rules do
        nil ->
          "<p class=\"muted\">The architecture rules didn't run (no configuration).</p>\n"

        rules ->
          [
            "<table class=\"rules\"><thead><tr><th>Rule</th><th>What it holds</th><th>Breaches</th>",
            "</tr></thead><tbody>\n",
            for {name, description, messages} <- rules do
              [
                "<tr class=\"#{if messages == [], do: "pass", else: "fail"}\"><td><code>",
                esc(inspect(name)),
                "</code></td><td>",
                esc(description),
                "</td><td>",
                if(messages == [],
                  do: "none",
                  else: ["<ul>", Enum.map(messages, &["<li>", esc(&1), "</li>"]), "</ul>"]
                ),
                "</td></tr>\n"
              ]
            end,
            "</tbody></table>\n"
          ]
      end

    [
      "<section class=\"page\" id=\"verify\"><h1>Verification</h1>\n",
      "<p>The model is the source of truth: this is the code checked against it. ",
      "#{s.passed} scenario(s) pass, #{s.failed} fail; ",
      "#{s.without_scenarios} slice(s) have no story and no scenarios.</p>\n",
      "<h2>The story</h2>\n",
      "<p>#{s.steps_passed} step(s) do what their lines say, #{s.steps_failed} don't.</p>\n",
      if(stories == [], do: "", else: ["<ul class=\"failing\">", stories, "</ul>\n"]),
      "<h2>Failing scenarios</h2>\n",
      if(failing == [],
        do: "<p class=\"muted\">None.</p>\n",
        else: ["<ul class=\"failing\">", failing, "</ul>\n"]
      ),
      "<h2>Architecture rules</h2>\n",
      rules,
      "<h2>Warnings: what's pending</h2>\n",
      if(warnings == [],
        do: "<p class=\"muted\">None.</p>\n",
        else: warnings
      ),
      "<h2>Slices nothing checks (no story, no scenarios)</h2>\n",
      if(without == [],
        do: "<p class=\"muted\">None.</p>\n",
        else: ["<ul class=\"cols\">", without, "</ul>\n"]
      ),
      "</section>\n"
    ]
  end

  ## HTML: a chapter

  @col 196
  @box 172
  @line 14
  @pad 8
  @gap 10
  @lane_label 26
  @row 14
  @nav_lift 26

  # What the timeline's screens need (`Datumo.Model.Wireframe`), and where
  # each slice's card is, for the columns and the repeats to link to.
  defp env(model) do
    cards =
      for {n, _, slices} <- chapters(model, []),
          {s, i} <- Enum.with_index(slices, 1),
          into: %{},
          do: {s.name, "c#{n}-s#{i}"}

    originals = for {_, s} <- Model.all_slices(model), into: %{}, do: {s.name, s}

    %{
      ctx: Wireframe.context(model),
      cards: cards,
      events_lane: events_lane(model),
      actors: model.actors || [],
      originals: originals
    }
  end

  @doc """
  The events lane's name (since 0.7.104): the app that tells them, the
  model's name, as Event Modeling names a lane after the system it stands
  for. One app per model today; with several apps in one project, each
  app's events get a lane of their own, named after it.
  """
  def events_lane(%Model{name: name}) when is_binary(name) and name != "", do: name
  def events_lane(_model), do: "events"

  defp chapter_page({n, chapter, slices}, producers, v, env) do
    # the timeline: the chapter's slices, and the repeats that name a screen
    timeline =
      Enum.filter(chapter.slices, fn s ->
        s in slices or (s.type == :repeat and Map.get(s, :screen) != nil)
      end)

    [
      "<section class=\"page\" id=\"c#{n}\">\n<h1>",
      esc(chapter.name),
      "</h1>\n<div class=\"canvas\">",
      svg(n, chapter.name, timeline, v, env),
      "</div>\n<div class=\"cards\">\n",
      Enum.with_index(slices, 1)
      |> Enum.map(fn {s, i} -> card(n, i, s, chapter.name, producers, v) end),
      "</div>\n</section>\n"
    ]
  end

  defp svg(n, chapter, slices, v, env) do
    columns =
      slices |> Enum.with_index() |> Enum.map(fn {s, i} -> column(s, i, chapter, env.ctx) end)

    # the top lanes as the IDE draws them (`Datumo.IDE.Lanes`): a lane per
    # person, per role, then the system's
    lanes_of = fn c -> column_lanes(c, env.originals) end
    keys = Datumo.IDE.Lanes.ordered(env.actors, Enum.flat_map(columns, lanes_of))
    keys = if keys == [], do: [{nil, "who"}], else: keys

    flow_h = lane_height(columns, :flow)
    events_h = lane_height(columns, :events)

    # room over the screens for the arrows from one to the next
    nav? =
      Enum.any?(columns, fn c ->
        Enum.any?(Wireframe.arrows(c.slice, env.ctx), &(elem(&1, 2) == chapter))
      end)

    top = if nav?, do: 30 + @nav_lift, else: 30

    {top_lanes, y_flow} =
      Enum.map_reduce(keys, top, fn {key, name}, y ->
        h = lane_height(Enum.filter(columns, &(key in lanes_of.(&1))), :who)
        {%{key: key, name: name, y: y, h: h + 2 * @gap}, y + h + 2 * @gap}
      end)

    lane_y = Map.new(top_lanes, &{&1.key, &1.y + @gap})

    y_events = y_flow + flow_h + 2 * @gap
    height = y_events + events_h + 2 * @gap
    width = @lane_label + length(slices) * @col + @gap

    placed =
      Enum.map(columns, fn c ->
        ys = for k <- lanes_of.(c), do: Map.get(lane_y, k, top + @gap)
        place(c, if(ys == [], do: [top + @gap], else: ys), y_flow + @gap, y_events + @gap)
      end)

    edges = edges(placed) ++ screen_arrows(placed, chapter, env.ctx)

    [
      "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"#{width}\" height=\"#{height}\" ",
      "viewBox=\"0 0 #{width} #{height}\" role=\"img\">\n",
      "<defs><marker id=\"a#{n}\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"7\" ",
      "markerHeight=\"7\" orient=\"auto-start-reverse\"><path d=\"M0,0 L10,5 L0,10 z\" ",
      "class=\"head\"/></marker></defs>\n",
      for(l <- top_lanes, do: lane(0, l.y, width, l.h, l.name)),
      lane(1, y_flow, width, flow_h + 2 * @gap, "flow"),
      lane(2, y_events, width, events_h + 2 * @gap, env.events_lane),
      Enum.map(placed, &slice_head(&1, v, env)),
      Enum.map(edges, &edge(&1, n)),
      Enum.map(placed, &boxes/1),
      "</svg>"
    ]
  end

  defp lane(i, y, width, h, name) do
    [
      "<rect class=\"lane l#{i}\" x=\"0\" y=\"#{y}\" width=\"#{width}\" height=\"#{h}\"/>",
      "<text class=\"lane-name\" transform=\"translate(16 #{y + div(h, 2)}) rotate(-90)\" ",
      "text-anchor=\"middle\">",
      name,
      "</text>\n"
    ]
  end

  # A slice's boxes before they're placed: {kind, name, lines}. A repeat
  # with a screen is a light column: only its screen.
  defp column(%Slice{type: :repeat} = s, i, chapter, ctx) do
    who = [{:screen, s.screen, Wireframe.rows(s, chapter, ctx)}]
    %{slice: s, i: i, who: who, flow: [], events: []}
  end

  # A retired slice (a tombstone) keeps only its events, as in the IDE.
  defp column(%Slice{status: :retired} = s, i, _chapter, _ctx) do
    events = for e <- s.produces, do: {:event, e.name, wrap(e.name)}
    %{slice: s, i: i, who: [], flow: [], events: events}
  end

  defp column(%Slice{} = s, i, chapter, ctx) do
    who =
      cond do
        s.type == :automation -> [{:processor, s.processor.name}]
        Map.get(s, :screen) -> [{:screen, s.screen, Wireframe.rows(s, chapter, ctx)}]
        # nobody sees it: nothing up top, as in Event Modeling
        s.access == nil -> []
        true -> [{:access, to_string(s.access)}]
      end

    flow =
      case s.type do
        :state_view -> [{:view, view_name(s)}]
        _ -> [{:command, s.command.name}]
      end

    events = for e <- s.produces, do: {:event, e.name}

    wrap =
      fn items ->
        Enum.map(items, fn
          {:screen, name, rows} -> {:screen, name, rows}
          {k, name} -> {k, name, wrap(name)}
        end)
      end

    %{slice: s, i: i, who: wrap.(who), flow: wrap.(flow), events: wrap.(events)}
  end

  defp column_lanes(%{who: []}, _originals), do: []

  defp column_lanes(%{slice: %Slice{type: :repeat} = s}, originals),
    do: Datumo.IDE.Lanes.of(s, originals[s.repeats] || s)

  defp column_lanes(%{slice: s}, _originals), do: Datumo.IDE.Lanes.of(s, s)

  defp lane_height(columns, lane) do
    columns
    |> Enum.map(fn c -> stack_height(Map.fetch!(c, lane)) end)
    |> Enum.max(fn -> 0 end)
    |> max(box_height(1))
  end

  defp stack_height(items),
    do:
      items
      |> Enum.map(fn {k, _, lines} -> item_height(k, lines) + @gap end)
      |> Enum.sum()
      |> Kernel.-(@gap)
      |> max(0)

  defp box_height(lines), do: lines * @line + 2 * @pad

  defp item_height(:screen, rows), do: length(rows) * @row + 2 * @pad
  defp item_height(_kind, lines), do: box_height(length(lines))

  # Gives each box its rectangle: {kind, name, lines, x, y, h}
  defp place(c, who_ys, y_flow, y_events) do
    x = @lane_label + c.i * @col + div(@col - @box, 2)

    stack = fn items, y0 ->
      {placed, _} =
        Enum.map_reduce(items, y0, fn {k, name, lines}, y ->
          h = item_height(k, lines)
          {%{kind: k, name: name, lines: lines, x: x, y: y, h: h}, y + h + @gap}
        end)

      placed
    end

    %{
      c
      | who: Enum.flat_map(who_ys, &stack.(c.who, &1)),
        flow: stack.(c.flow, y_flow),
        events: stack.(c.events, y_events)
    }
    |> Map.put(:x, x)
  end

  defp slice_head(%{slice: %Slice{type: :repeat} = s, x: x}, _v, env) do
    [
      "<a href=\"##{env.cards[s.repeats]}\"><text class=\"slice-name repeat\" x=\"#{x + div(@box, 2)}\" y=\"18\" ",
      "text-anchor=\"middle\">↻ ",
      esc(truncate(s.name, 28)),
      "<title>",
      esc(s.name),
      " (repeats ",
      esc(s.repeats),
      ")</title></text></a>\n"
    ]
  end

  defp slice_head(%{slice: s, x: x}, v, env) do
    [
      if(v,
        do: [
          "<circle class=\"dot #{Datumo.Verify.slice_status(v, s.name)}\" cx=\"#{x + 4}\" cy=\"14\" r=\"4\">",
          "<title>#{Datumo.Verify.slice_status(v, s.name)}</title></circle>"
        ],
        else: []
      ),
      "<a href=\"##{env.cards[s.name]}\"><text class=\"slice-name\" x=\"#{x + div(@box, 2)}\" y=\"18\" ",
      "text-anchor=\"middle\">",
      esc(truncate(s.name, 30)),
      "<title>",
      esc(s.name),
      "</title></text></a>\n"
    ]
  end

  defp boxes(%{slice: slice, who: who, flow: flow, events: events}) do
    who = for b <- who, do: Map.put(b, :repeat, slice.type == :repeat)
    for b <- who ++ flow ++ events, do: box(b)
  end

  defp box(%{kind: :screen} = b) do
    [
      "<g class=\"box screen#{if b[:repeat], do: " repeat", else: ""}\"><title>",
      esc(b.name),
      "</title><rect x=\"#{b.x}\" y=\"#{b.y}\" width=\"#{@box}\" height=\"#{b.h}\" rx=\"4\"/>",
      b.lines
      |> Enum.with_index()
      |> Enum.map(fn {row, j} ->
        screen_row(row, b.x + @pad, b.y + @pad + j * @row, @box - 2 * @pad)
      end),
      "</g>\n"
    ]
  end

  defp box(b) do
    ty = b.y + @pad + @line - 3

    [
      "<g class=\"box #{b.kind}\"><title>",
      esc(b.name),
      "</title><rect x=\"#{b.x}\" y=\"#{b.y}\" width=\"#{@box}\" height=\"#{b.h}\" rx=\"4\"/>",
      for {line, j} <- Enum.with_index(b.lines) do
        [
          "<text x=\"#{b.x + div(@box, 2)}\" y=\"#{ty + j * @line}\" text-anchor=\"middle\">",
          esc(line),
          "</text>"
        ]
      end,
      "</g>\n"
    ]
  end

  defp screen_row({:title, text}, x, y, w) do
    [
      "<rect class=\"bar\" x=\"#{x - @pad}\" y=\"#{y - @pad}\" width=\"#{w + 2 * @pad}\" height=\"#{@row + @pad - 2}\" rx=\"4\"/>",
      "<text class=\"st\" x=\"#{x}\" y=\"#{y + 9}\">",
      esc(truncate(text, 30)),
      "</text>"
    ]
  end

  defp screen_row({:cols, names}, x, y, w) do
    cw = div(w, length(names))

    for {name, k} <- Enum.with_index(names) do
      [
        "<rect class=\"th\" x=\"#{x + k * cw}\" y=\"#{y + 1}\" width=\"#{cw - 2}\" height=\"#{@row - 3}\"/>",
        "<text class=\"sf\" x=\"#{x + k * cw + 3}\" y=\"#{y + 10}\">",
        esc(truncate(human(name), div(cw, 6))),
        "</text>"
      ]
    end
  end

  defp screen_row(:cell, x, y, w),
    do: "<rect class=\"td\" x=\"#{x}\" y=\"#{y + 1}\" width=\"#{w - 2}\" height=\"#{@row - 3}\"/>"

  defp screen_row({:fact, name}, x, y, w), do: label_and(name, x, y, w, :line)
  defp screen_row({:input, name}, x, y, w), do: label_and(name, x, y, w, :input)

  defp screen_row({:note, text}, x, y, _w),
    do: ["<text class=\"sn\" x=\"#{x}\" y=\"#{y + 10}\">", esc(text), "</text>"]

  defp screen_row({:button, text}, x, y, w) do
    bw = min(w, 14 + 6 * String.length(text))

    [
      "<rect class=\"btn\" x=\"#{x + w - bw}\" y=\"#{y + 1}\" width=\"#{bw}\" height=\"#{@row - 2}\" rx=\"3\"/>",
      "<text class=\"sb\" x=\"#{x + w - div(bw, 2)}\" y=\"#{y + 10}\" text-anchor=\"middle\">",
      esc(truncate(text, div(bw, 6))),
      "</text>"
    ]
  end

  defp label_and(name, x, y, w, what) do
    half = div(w, 2)

    [
      "<text class=\"sf\" x=\"#{x}\" y=\"#{y + 10}\">",
      esc(truncate(human(name), div(half, 6))),
      "</text>",
      case what do
        :input ->
          "<rect class=\"in\" x=\"#{x + half}\" y=\"#{y + 1}\" width=\"#{half - 2}\" height=\"#{@row - 3}\" rx=\"2\"/>"

        :line ->
          "<line class=\"ln\" x1=\"#{x + half}\" y1=\"#{y + 11}\" x2=\"#{x + w - 2}\" y2=\"#{y + 11}\"/>"
      end
    ]
  end

  defp human(name), do: name |> to_string() |> String.replace("_", " ")

  # {from box, to box, style}
  defp edges(placed) do
    events = for c <- placed, b <- c.events, into: %{}, do: {b.name, b}
    views = for c <- placed, b <- c.flow, b.kind == :view, into: %{}, do: {b.name, b}

    Enum.flat_map(placed, fn c ->
      s = c.slice

      case s.type do
        _ when s.type == :repeat or s.status == :retired ->
          []

        :state_change ->
          [cmd] = c.flow
          screen = for b <- c.who, b.kind == :screen, do: {b, cmd, :down}
          screen ++ for e <- c.events, do: {cmd, e, :down}

        :automation ->
          [proc | _] = c.who
          [cmd] = c.flow
          todo = if is_binary(s.todo), do: views[s.todo]

          [{proc, cmd, :down}] ++
            for(e <- c.events, do: {cmd, e, :down}) ++
            if(todo, do: [{todo, proc, :up}], else: [])

        :state_view ->
          [view] = c.flow
          screen = for b <- c.who, b.kind == :screen, do: {view, b, :up}
          screen ++ for name <- s.reads, e <- List.wrap(events[name]), do: {e, view, :up}
      end
    end)
  end

  # From a screen to the next one (`Datumo.Model.Wireframe.arrows/2`), when
  # both are in this chapter; one in another chapter is a note on the screen.
  defp screen_arrows(placed, chapter, ctx) do
    screens =
      for c <- placed, b <- c.who, b.kind == :screen, do: {c, b}

    for {c, from} <- screens,
        {command, to, ^chapter} <- Wireframe.arrows(c.slice, ctx),
        {t, target} <- screens,
        target.name == to,
        %Slice{name: ^command} <- [Wireframe.original(t.slice, ctx.by_name)],
        do: {from, target, :side}
  end

  # Over the screens, from the top of one to the top of the other.
  defp edge({from, to, :side}, n) do
    x1 = from.x + div(@box, 2) + 12
    x2 = to.x + div(@box, 2) - 12
    lift = @nav_lift - 2

    [
      "<path class=\"edge nav\" d=\"M#{x1},#{from.y} C#{x1},#{from.y - lift} ",
      "#{x2},#{to.y - lift} #{x2},#{to.y}\" marker-end=\"url(#a#{n})\"/>\n"
    ]
  end

  defp edge({from, to, dir}, n) do
    {x1, y1, x2, y2} =
      case dir do
        :down -> {from.x + div(@box, 2), from.y + from.h, to.x + div(@box, 2), to.y}
        :up -> {from.x + div(@box, 2), from.y, to.x + div(@box, 2), to.y + to.h}
      end

    path =
      if x1 == x2 do
        "M#{x1},#{y1} L#{x2},#{y2}"
      else
        mid = div(y1 + y2, 2)
        "M#{x1},#{y1} C#{x1},#{mid} #{x2},#{mid} #{x2},#{y2}"
      end

    class = if from.kind == :view and to.kind != :screen, do: "edge todo", else: "edge"
    ["<path class=\"#{class}\" d=\"", path, "\" marker-end=\"url(#a#{n})\"/>\n"]
  end

  defp wrap(text, width \\ 24, max_lines \\ 4) do
    lines =
      text
      |> String.split(~r/\s+/u, trim: true)
      |> Enum.reduce([], fn
        word, [] ->
          [word]

        word, [line | rest] ->
          if String.length(line) + 1 + String.length(word) <= width,
            do: [line <> " " <> word | rest],
            else: [word, line | rest]
      end)
      |> Enum.reverse()
      |> Enum.flat_map(&split_long(&1, width))

    case Enum.split(lines, max_lines) do
      {kept, []} -> kept
      {kept, _} -> List.update_at(kept, -1, &(truncate(&1, width - 1) <> "…"))
    end
    |> case do
      [] -> [""]
      lines -> lines
    end
  end

  # CamelCase event names have no spaces: break them where they must.
  defp split_long(word, width) do
    if String.length(word) <= width,
      do: [word],
      else: word |> String.graphemes() |> Enum.chunk_every(width) |> Enum.map(&Enum.join/1)
  end

  defp truncate(text, n) do
    if String.length(text) > n, do: String.slice(text, 0, n - 1) <> "…", else: text
  end

  ## HTML: a slice's card

  @doc false
  def card(n, i, %Slice{type: :repeat} = s, _chapter, _producers, v) do
    [
      "<article class=\"card repeat\" id=\"c#{n}-s#{i}\">\n<h2><span class=\"kind\">repeat</span> ",
      esc(s.name),
      "</h2>\n<dl>",
      dd("repeats", esc(s.repeats)),
      "</dl>\n<p>The same slice, told again at this point of the story with its own ",
      "values: its code, access and scenarios are the original's.</p>\n",
      story_outcome(s, v),
      lines(s),
      "</article>\n"
    ]
  end

  def card(n, i, %Slice{} = s, chapter, producers, v) do
    status = if v, do: " status-#{Datumo.Verify.slice_status(v, s.name)}", else: ""

    [
      "<article class=\"card #{s.type}#{status}\" id=\"c#{n}-s#{i}\">\n<h2><span class=\"kind\">",
      kind(s.type),
      "</span> ",
      esc(s.name),
      "</h2>\n<dl>",
      dd("access", if(s.access, do: to_string(s.access), else: "internal (no access)")),
      parts(s),
      reads(s, chapter, producers),
      "</dl>\n",
      story_outcome(s, v),
      lines(s),
      scenarios(s, v),
      "</article>\n"
    ]
  end

  defp kind(:state_change), do: "state change"
  defp kind(:state_view), do: "state view"
  defp kind(:automation), do: "automation"

  # The step's lines, as the story says them (since 0.7.96): each field's
  # value, type and markers; where a module comes from; a derived one's
  # source; a view step's args and every row.
  defp lines(%Slice{} = s) do
    elements =
      [{"command", s.command} | Enum.map(List.wrap(s.produces), &{"event", &1})] ++
        [{"read model", s.read_model}]

    blocks =
      for {what, %Element{story: story} = e} <- elements, story != nil do
        case story do
          %{values: _} -> line_block(what, e, s)
          %{one: _} -> view_block(e, s)
        end
      end

    todo =
      case s.story do
        %{todo_row: row} when row not in [nil, []] ->
          [
            "<h3>to-do row</h3>\n<table class=\"line\"><tbody>",
            for(
              {f, v} <- row,
              do: ["<tr><td>", esc(to_string(f)), "</td><td>", esc(value_text(v)), "</td></tr>"]
            ),
            "</tbody></table>\n"
          ]

        _ ->
          ""
      end

    if blocks == [] and todo == "",
      do: "<p class=\"none\">No story yet: its lines have no values.</p>\n",
      else: ["<section class=\"lines\">", todo, blocks, "</section>\n"]
  end

  # The step's story check, when it fails (`Datumo.Verify`).
  defp story_outcome(%Slice{name: name}, %{stories: stories}) do
    case Map.get(stories, name) do
      {:fail, message, _} ->
        [
          "<p class=\"story-fail\">Its story fails: the code doesn't do what its lines say.</p>",
          "<details open><summary>why</summary><pre>",
          esc(message),
          "</pre></details>\n"
        ]

      _ ->
        ""
    end
  end

  defp story_outcome(_slice, _v), do: ""

  defp line_block(what, %Element{story: story} = e, slice) do
    types = Map.new(e.fields || [])
    sources = Map.new(story.sources)
    personal = Keyword.keys(e.personal || [])
    one_of = Map.new(e.one_of || [])

    rows =
      for {field, value} <- story.values do
        markers =
          Enum.filter(
            [
              Map.has_key?(sources, field) && "generated (#{source_words(sources[field])})",
              field in (e.optional || []) && "optional",
              Map.has_key?(one_of, field) && "one of #{Enum.join(one_of[field], ", ")}",
              what == "event" && tag_field?(field, e.tags) && "tag",
              field in personal && "personal",
              field in story.derived && "derived",
              field in story.typed && "typed"
            ],
            & &1
          )

        [
          "<tr><td>",
          esc(to_string(field)),
          "</td><td>",
          esc(value_text(value)),
          "</td><td class=\"type\">",
          esc(type_words(Map.get(types, field))),
          "</td><td class=\"markers\">",
          esc(Enum.join(markers, ", ")),
          "</td></tr>"
        ]
      end

    [
      "<h3>",
      what,
      " ",
      esc(e.name),
      " <span class=\"origin\">",
      origin_words(e),
      "</span></h3>\n<table class=\"line\"><thead><tr><th>field</th><th>value</th><th>type</th>",
      "<th>markers</th></tr></thead><tbody>",
      rows,
      "</tbody></table>\n",
      derived_source(what, e, slice)
    ]
  end

  defp source_words(:id), do: "a new id"
  defp source_words(:now), do: "the time"
  defp source_words({:actor, f}), do: "the caller's #{f}"
  defp source_words(_), do: "the slice's Input"

  defp tag_field?(field, tags) do
    name = to_string(field)
    tags = tags || []
    name in tags or String.replace_suffix(name, "_id", "") in tags
  end

  defp type_words(nil), do: ""
  defp type_words(type), do: inspect(type)

  defp origin_words(%Element{origin: :derived, module: m}),
    do: ["derived from its line: ", esc(inspect(m))]

  defp origin_words(%Element{origin: :own, module: m}), do: ["the app's own: ", esc(inspect(m))]
  defp origin_words(%Element{module: m}) when is_atom(m) and m != nil, do: esc(inspect(m))
  defp origin_words(_), do: ""

  defp derived_source(what, %Element{origin: :derived} = e, %Slice{type: type} = slice)
       when type != :repeat do
    kind = if what == "command", do: :command, else: :event

    source =
      try do
        Datumo.Model.Derive.element_source(slice, e, kind)
      rescue
        _ -> nil
      end

    if source,
      do: [
        "<details><summary>the module, as the model derives it</summary><pre>",
        esc(source),
        "</pre></details>\n"
      ],
      else: ""
  end

  defp derived_source(_, _, _), do: ""

  defp view_block(%Element{story: story} = e, _slice) do
    rows = if story.one, do: List.wrap(story.row), else: story.rows || []

    names =
      case e.fields do
        fields when is_list(fields) and fields != [] -> Keyword.keys(fields)
        _ -> rows |> Enum.flat_map(&Map.keys/1) |> Enum.uniq()
      end

    marks = Map.new(story.marks)

    [
      "<h3>read model ",
      esc(e.name || ""),
      " <span class=\"origin\">",
      if(story.one, do: "one record", else: "#{length(rows)} row(s)"),
      "</span></h3>\n",
      if(story.args,
        do: [
          "<p class=\"args\">args: ",
          esc(Enum.map_join(story.args, ", ", fn {k, v} -> "#{k} = #{value_text(v)}" end)),
          "</p>\n"
        ],
        else: ""
      ),
      "<table class=\"line\"><thead><tr>",
      for(name <- names, do: ["<th>", esc(to_string(name)), mark_words(marks[name]), "</th>"]),
      "</tr></thead><tbody>",
      if(rows == [],
        do: ["<tr><td colspan=\"#{max(length(names), 1)}\" class=\"none\">no rows</td></tr>"],
        else:
          for row <- rows do
            [
              "<tr>",
              for(name <- names, do: ["<td>", esc(value_text(Map.get(row, name))), "</td>"]),
              "</tr>"
            ]
          end
      ),
      "</tbody></table>\n"
    ]
  end

  defp mark_words(nil), do: ""
  defp mark_words(:step), do: " <span class=\"markers\">(next step)</span>"
  defp mark_words({:derived, _}), do: " <span class=\"markers\">(derived)</span>"
  defp mark_words({:from, from}), do: [" <span class=\"markers\">(from ", esc(from), ")</span>"]

  @doc false
  # A value as a sticky note shows it.
  def value_text(nil), do: "nil"
  def value_text(v) when is_binary(v), do: v
  def value_text(%Date{} = v), do: Date.to_iso8601(v)
  def value_text(%DateTime{} = v), do: DateTime.to_iso8601(v)
  def value_text(%NaiveDateTime{} = v), do: NaiveDateTime.to_iso8601(v)
  def value_text(%Time{} = v), do: Time.to_iso8601(v)
  def value_text(%Decimal{} = v), do: Decimal.to_string(v)
  def value_text(v) when is_atom(v), do: inspect(v)
  def value_text(v) when is_number(v), do: to_string(v)
  def value_text(v), do: inspect(v, limit: 8, printable_limit: 40)

  defp parts(%Slice{type: :state_view} = s), do: [element("read model", s.read_model)]

  defp parts(%Slice{} = s) do
    [
      if(s.type == :automation, do: [element("processor", s.processor), todo(s.todo)], else: []),
      element("command", s.command),
      dd("decider", code(s.decider)),
      dd("produces", s.produces |> Enum.map(&event_name/1) |> Enum.intersperse(", "))
    ]
  end

  defp todo(:none), do: dd("to-do list", "none: runs when the app starts")
  defp todo(name), do: dd("to-do list", esc(name))

  defp event_name(%Element{name: name, tags: tags}) do
    tags =
      if tags in [nil, []],
        do: "",
        else: [" <span class=\"tags\">", esc(Enum.join(tags, ", ")), "</span>"]

    ["<span class=\"ev\">", esc(name), "</span>", tags]
  end

  defp reads(%Slice{type: :state_view, reads: reads}, chapter, producers) do
    items =
      for event <- reads do
        where =
          case Map.get(producers, event, []) do
            [] -> " <span class=\"from\">(produced elsewhere)</span>"
            list -> if Enum.any?(list, &(elem(&1, 0) == chapter)), do: "", else: from(list)
          end

        ["<span class=\"ev\">", esc(event), "</span>", where]
      end

    dd("reads", Enum.intersperse(items, ", "))
  end

  defp reads(_, _, _), do: []

  defp from(list) do
    [
      " <span class=\"from\">(from ",
      list |> Enum.map(&esc(elem(&1, 1))) |> Enum.intersperse("; "),
      ")</span>"
    ]
  end

  defp element(_, nil), do: []

  defp element(what, %Element{name: name, module: module}),
    do: dd(what, [esc(name), if(module, do: [" ", code(module)], else: [])])

  defp code(nil), do: "—"
  defp code(module), do: ["<code>", esc(inspect(module)), "</code>"]

  defp dd(term, value), do: ["<dt>", term, "</dt><dd>", value, "</dd>"]

  defp scenarios(%Slice{scenarios: nil}, _), do: ""
  defp scenarios(%Slice{scenarios: []}, _), do: "<p class=\"none\">No scenarios.</p>\n"

  defp scenarios(%Slice{scenarios: scenarios} = slice, v) do
    data = scenario_data(slice)
    repeated = repeated_given(data)
    source = scenarios_source(slice.scenarios_module)

    rows =
      for %Scenario{} = sc <- scenarios do
        result = v && Datumo.Verify.outcome(v, slice.name, sc.name)

        [
          "<tr",
          case result do
            nil -> ""
            :pass -> " class=\"pass\""
            {:fail, _} -> " class=\"fail\""
          end,
          "><td>",
          esc(sc.name),
          "</td><td>",
          names(sc.given, "no events"),
          "</td><td>",
          if(sc.when, do: ["<span class=\"cmd\">", esc(sc.when), "</span>"], else: "read"),
          "</td><td>",
          outcome(sc),
          "</td></tr>\n",
          scenario_detail(sc, Map.get(data, sc.name), repeated, source),
          case result do
            {:fail, message} ->
              [
                "<tr class=\"fail why\"><td colspan=\"4\"><details><summary>why it fails</summary><pre>",
                esc(message),
                "</pre></details></td></tr>\n"
              ]

            _ ->
              ""
          end
        ]
      end

    [
      "<table class=\"scenarios\"><thead><tr><th>Scenario</th><th>Given</th><th>When</th>",
      "<th>Then</th></tr></thead><tbody>\n",
      rows,
      "</tbody></table>\n"
    ]
  end

  defp outcome(%Scenario{error: error, says: says} = sc) when is_binary(error),
    do: [
      "<span class=\"error\">",
      esc(error),
      "</span>",
      if(says, do: [" <q class=\"says\">", esc(says), "</q>"], else: ""),
      because(sc)
    ]

  defp outcome(%Scenario{then: then, when: nil}) when then in [nil, []], do: "the view"
  defp outcome(%Scenario{then: then}), do: names(then, "no events")

  # Why it refuses (since 0.7.108), under its words: for whoever reads the
  # model, never a screen.
  defp because(%Scenario{} = sc) do
    case Map.get(sc, :because) do
      why when is_binary(why) -> ["<span class=\"because\">because ", esc(why), "</span>"]
      _ -> ""
    end
  end

  # Each scenario's data, from its compiled module (since 0.7.87): `%{name =>
  # %{given:, input:, expect:}}`, empty when the module isn't loaded (a
  # model read from JSON).
  defp scenario_data(%Slice{scenarios_module: module, scenarios: scenarios})
       when is_atom(module) and module != nil do
    if Code.ensure_loaded?(module) and function_exported?(module, :__datumo_scenario__, 1) do
      for %Scenario{name: name} <- scenarios, into: %{} do
        {name, module.__datumo_scenario__(name)}
      end
    else
      %{}
    end
  rescue
    _ -> %{}
  end

  defp scenario_data(_slice), do: %{}

  # A `given` event written the same in two scenarios or more of the slice is
  # their shared background: it folds to one line, opened on demand.
  defp repeated_given(data) do
    data
    |> Map.values()
    |> Enum.flat_map(fn d -> if is_list(d.given), do: Enum.uniq(d.given), else: [] end)
    |> Enum.frequencies()
    |> Enum.filter(fn {_, n} -> n > 1 end)
    |> Map.new()
  end

  defp scenarios_source(module) when is_atom(module) and module != nil do
    with true <- Code.ensure_loaded?(module),
         source when is_list(source) <- module.__info__(:compile)[:source] do
      Path.relative_to_cwd(List.to_string(source))
    else
      _ -> nil
    end
  end

  defp scenarios_source(_), do: nil

  defp scenario_detail(%Scenario{} = sc, data, repeated, source) do
    where =
      if source,
        do: [
          " <code class=\"where\">",
          esc(source),
          if(sc.line, do: ":#{sc.line}", else: ""),
          "</code>"
        ],
        else: ""

    body =
      case data do
        nil ->
          []

        %{given: given, input: input, expect: expect} ->
          [
            "<dl class=\"data\">",
            "<dt>Given</dt><dd>",
            given_data(given, repeated),
            "</dd>",
            if(sc.when,
              do: ["<dt>When</dt><dd>", event_data(input), "</dd>"],
              else: ["<dt>Read</dt><dd><pre>", esc(inspect(input, pretty: true)), "</pre></dd>"]
            ),
            "<dt>Then</dt><dd><pre>",
            esc(expect),
            "</pre>",
            if(sc.says, do: ["<q class=\"says\">", esc(sc.says), "</q>"], else: ""),
            because(sc),
            "</dd></dl>"
          ]
      end

    if body == [] and where == "",
      do: "",
      else: [
        "<tr class=\"data\"><td colspan=\"4\"><details><summary>the data",
        where,
        "</summary>",
        body,
        "</details></td></tr>\n"
      ]
  end

  defp given_data(given, repeated) when is_list(given) and given != [] do
    {shared, own} = Enum.split_with(given, &Map.has_key?(repeated, &1))

    [
      if(shared == [],
        do: "",
        else: [
          "<details class=\"folded\"><summary>",
          shared |> Enum.map(&event_label/1) |> Enum.map(&esc/1) |> Enum.intersperse(", "),
          " <span class=\"muted\">(repeated in other scenarios)</span></summary>",
          Enum.map(shared, &event_data/1),
          "</details>"
        ]
      ),
      Enum.map(own, &event_data/1)
    ]
  end

  defp given_data(given, _repeated) when given in [nil, []],
    do: "<span class=\"unknown\">no events</span>"

  defp given_data(given, _repeated), do: event_data(given)

  # Structs by their last segment, as a scenario writes them.
  defp event_data(value) do
    text =
      value
      |> inspect(pretty: true, limit: :infinity, width: 72)
      |> String.replace(~r/%(?:[A-Z][A-Za-z0-9_]*\.)+([A-Z][A-Za-z0-9_]*)\{/, "%\\1{")

    ["<pre>", esc(text), "</pre>"]
  end

  defp event_label(%{__struct__: module}), do: module |> Module.split() |> List.last()
  defp event_label(%{type: type}) when is_binary(type), do: type
  defp event_label(other), do: inspect(other, limit: 3)

  defp names(nil, _), do: "<span class=\"unknown\">a pattern (see the scenario)</span>"
  defp names([], none), do: ["<span class=\"unknown\">", none, "</span>"]

  defp names(list, _),
    do: list |> Enum.map(&["<span class=\"ev\">", esc(&1), "</span>"]) |> Enum.intersperse(", ")

  defp esc(text) do
    text
    |> to_string()
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
  end

  defp css do
    """
    :root{--ink:#1d2329;--muted:#66707a;--line:#d9dee3;--bg:#fafbfc;
    --cmd:#bfe9f7;--cmd-b:#1593b8;--ev:#ffd9b8;--ev-b:#e07a1f;--view:#c9f0d4;--view-b:#2f9e55;
    --proc:#f6dcfa;--proc-b:#a650b8;--who:#eceff2;--who-b:#9aa4ad}
    *{box-sizing:border-box}
    body{margin:0;font:14px/1.45 system-ui,-apple-system,"Segoe UI",sans-serif;color:var(--ink);background:var(--bg)}
    header{position:sticky;top:0;z-index:1;display:flex;gap:16px;align-items:baseline;padding:10px 20px;
    background:#fff;border-bottom:1px solid var(--line)}
    header .home{font-weight:600;color:var(--ink);text-decoration:none}
    header .meta{color:var(--muted)}
    main{padding:0 20px 40px}
    .page{display:none;scroll-margin-top:48px}
    .page:target,.page:has(:target),main:not(:has(:target)) #index{display:block}
    h1{font-size:20px;margin:20px 0 12px}
    h2{font-size:15px;margin:0 0 8px}
    a{color:#1565c0}
    table{border-collapse:collapse;background:#fff}
    th,td{border:1px solid var(--line);padding:5px 8px;text-align:left;vertical-align:top}
    th{background:#f1f3f5;font-weight:600}
    td.n{text-align:right;font-variant-numeric:tabular-nums}
    td.warn{color:#b3261e;font-weight:600}
    .lines h3{font-size:13px;margin:12px 0 6px}.lines .origin,.lines .markers,.lines .type{color:#6b7280;font-weight:400}
    .lines pre{font-size:11px;white-space:pre-wrap;background:#f6f7f9;padding:8px}
    .canvas{overflow-x:auto;background:#fff;border:1px solid var(--line);border-radius:6px}
    svg{display:block;font-size:12px}
    .lane{stroke:var(--line);stroke-width:1}
    .lane.l0{fill:#fbfbfd}.lane.l1{fill:#fff}.lane.l2{fill:#fffaf5}
    .lane-name{fill:var(--muted);font-size:11px;text-transform:uppercase;letter-spacing:.05em}
    .slice-name{fill:var(--ink);font-weight:600}
    .box rect{stroke-width:1.2}
    .box text{fill:var(--ink)}
    .box.command rect{fill:var(--cmd);stroke:var(--cmd-b)}
    .box.event rect{fill:var(--ev);stroke:var(--ev-b)}
    .box.view rect{fill:var(--view);stroke:var(--view-b)}
    .box.processor rect{fill:var(--proc);stroke:var(--proc-b)}
    .box.access rect{fill:var(--who);stroke:var(--who-b);stroke-dasharray:3 2}
    .box.screen>rect{fill:#fff;stroke:var(--who-b)}
    .box.screen.repeat>rect{stroke-dasharray:4 3}.box.screen.repeat{opacity:.85}
    .slice-name.repeat{fill:var(--muted);font-weight:500}
    .edge.nav{stroke:var(--cmd-b);opacity:.9}
    .box.screen .bar{fill:var(--who);stroke:none}
    .box.screen .st{font-size:10px;font-weight:600;fill:var(--ink)}
    .box.screen .sf{font-size:9px;fill:var(--ink)}
    .box.screen .sn{font-size:9px;font-style:italic;fill:var(--muted)}
    .box.screen .th{fill:var(--who);stroke:none}
    .box.screen .td,.box.screen .in{fill:#fff;stroke:var(--line)}
    .box.screen .ln{stroke:var(--line)}
    .box.screen .btn{fill:var(--cmd);stroke:var(--cmd-b)}
    .box.screen .sb{font-size:9px;fill:var(--ink)}
    .edge{fill:none;stroke:#7b8794;stroke-width:1.2;opacity:.75}
    .edge.todo{stroke-dasharray:5 4}
    .head{fill:#7b8794}
    .cards{display:grid;grid-template-columns:repeat(auto-fill,minmax(520px,1fr));gap:12px;margin-top:14px}
    .card{background:#fff;border:1px solid var(--line);border-left:5px solid var(--cmd-b);border-radius:6px;padding:12px 14px}
    .card.state_view{border-left-color:var(--view-b)}.card.automation{border-left-color:var(--proc-b)}
    .card{scroll-margin-top:56px}.card:target{outline:2px solid #1565c0}
    .kind{font-size:11px;text-transform:uppercase;letter-spacing:.05em;color:var(--muted);font-weight:500}
    dl{display:grid;grid-template-columns:max-content 1fr;gap:3px 12px;margin:0 0 10px}
    dt{color:var(--muted)}dd{margin:0}
    code{font-size:12px;color:var(--muted)}
    .ev{background:var(--ev);border-radius:3px;padding:0 4px}
    .cmd{background:var(--cmd);border-radius:3px;padding:0 4px}
    .error{background:#fde2e1;color:#8c1d18;border-radius:3px;padding:0 4px}
    .tags,.from,.unknown{color:var(--muted);font-size:12px}
    .scenarios{width:100%;font-size:13px}
    .scenarios tr.data td{padding-top:0}.scenarios tr.data summary{color:var(--muted);cursor:pointer;font-size:12px}
    .scenarios dl.data{display:grid;grid-template-columns:max-content 1fr;gap:2px 10px;margin:4px 0}
    .scenarios dl.data pre{margin:2px 0;white-space:pre-wrap;font-size:12px}
    .scenarios details.folded>summary{font-size:12px}.scenarios .muted{color:var(--muted)}
    .scenarios q.says{display:block;font-style:italic;color:var(--ink)}.scenarios .because{display:block;font-size:12px;color:var(--muted)}.scenarios code.where{font-size:11px;color:var(--muted)}
    .none{color:#b3261e;margin:0}
    .chip{margin-left:auto;padding:2px 10px;border-radius:12px;text-decoration:none;font-size:13px}
    .chip.ok{background:#d6f3df;color:#14532d}.chip.bad{background:#fde2e1;color:#8c1d18}
    .dot.pass{fill:#2f9e55}.dot.fail{fill:#d93025}.dot.none{fill:#c3c9cf}
    .card.status-fail{box-shadow:0 0 0 1px #d93025}
    tr.pass td:first-child{box-shadow:inset 3px 0 #2f9e55}
    tr.fail td:first-child{box-shadow:inset 3px 0 #d93025}
    tr.fail{background:#fff6f5}tr.why td{border-top:0;padding-top:0}
    details summary{cursor:pointer;color:#8c1d18;font-size:12px}
    pre{white-space:pre-wrap;font-size:12px;background:#f6f8fa;padding:8px;border-radius:4px;max-height:320px;overflow:auto}
    .muted{color:var(--muted)}
    ul.cols{columns:3}
    .rules td ul{margin:0;padding-left:18px}
    """
  end
end
