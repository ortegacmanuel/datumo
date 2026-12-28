defmodule Datumo.IDE.Page do
  @moduledoc false
  # The IDE's page: the whole model rendered on the server — one SVG per
  # chapter (`Datumo.IDE.Layout`), the chapters tree, each slice's card and
  # the verification — and `priv/ide/ide.js` making it a canvas (pan, zoom,
  # select and trace, the palette, the lenses). Nothing in it edits the model.

  alias Datumo.IDE.{Layout, Overview}
  alias Datumo.Model.Diagram
  alias Datumo.Verify

  def render(%Datumo.Model{} = model, report, stamp, opts \\ []) do
    chapters = Layout.chapters(model, report, lands: Keyword.get(opts, :lands, false))
    producers = Diagram.producers(model)
    numbered = model.chapters |> Enum.with_index(1) |> Enum.map(fn {c, n} -> {n, c, c.slices} end)
    overview = Overview.layout(model)
    statuses = Map.new(chapters, &{&1.n, chapter_status(&1, report)})
    version = Application.spec(:datumo, :vsn) |> to_string()

    IO.iodata_to_binary([
      "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n",
      "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<title>",
      esc(model.name || "Datumo"),
      " · Datumo IDE</title>\n",
      "<link rel=\"stylesheet\" href=\"/assets/ide.css?v=#{version}\">\n</head>\n",
      "<body class=\"lens-model\" data-stamp=\"#{stamp}\">\n",
      topbar(model),
      sidebar(chapters, report),
      "<main id=\"canvas\" class=\"canvas\">\n",
      overview_svg(overview, statuses, report),
      Enum.map(chapters, &chapter_svg(&1, report)),
      "<div id=\"lane-labels\" class=\"lane-labels\" aria-hidden=\"true\"></div>",
      zoom_controls(),
      "</main>\n",
      rail(),
      "<aside id=\"panel\" class=\"panel\" hidden><button class=\"panel-close\" title=\"Close (Esc)\">×</button>",
      "<div id=\"panel-body\"></div></aside>\n",
      statusbar(model, report, version, opts),
      palette(),
      templates(numbered, producers, report),
      link_templates(overview),
      "<script id=\"index\" type=\"application/json\">",
      index_json(chapters),
      "</script>\n<script src=\"/assets/ide.js?v=#{version}\"></script>\n</body>\n</html>\n"
    ])
  end

  ## Chrome

  defp topbar(model) do
    [
      "<header class=\"topbar\"><span class=\"brand\">",
      esc(model.name || "Datumo"),
      "</span><span class=\"tag\">view · verify · inspect</span><span class=\"spacer\"></span>",
      "<nav id=\"crumb\" class=\"crumb\"></nav>",
      "<button id=\"palette-open\" class=\"btn\" title=\"Search the model\">⌘K</button>",
      "<button id=\"fit\" class=\"btn\" title=\"Fit the chapter (F)\">Fit</button>",
      "</header>\n"
    ]
  end

  defp sidebar(chapters, report) do
    [
      "<aside class=\"sidebar\"><div class=\"side-title\">Chapters</div><ul class=\"tree\">\n",
      "<li class=\"ch ov-row\" data-chapter=\"o\"><a class=\"ch-row\" href=\"#o\">",
      "<span class=\"ov-icon\">▦</span><span class=\"ch-name\">Overview</span></a></li>\n",
      for ch <- chapters do
        status = chapter_status(ch, report)

        [
          "<li class=\"ch\" data-chapter=\"#{ch.n}\"><a class=\"ch-row\" href=\"#c=#{ch.n}\">",
          "<span class=\"dot st-#{status}\"></span><span class=\"ch-name\">",
          "<span class=\"no\">#{ch.n}</span>",
          esc(ch.name),
          "</span><span class=\"count\">#{length(ch.slices)}</span></a><ul class=\"slices\">",
          for s <- ch.slices do
            [
              "<li><a class=\"sl-row#{life(s)}\" href=\"#c=#{ch.n}&s=#{s.id}\" data-slice=\"#{s.id}\">",
              "<span class=\"kind k-#{s.type}\"></span>",
              "<span class=\"dot st-#{slice_status(report, s.name)}\"></span>",
              "<span class=\"no\">#{number(s.id)}</span>",
              esc(s.name),
              life_tag(s),
              "</a></li>"
            ]
          end,
          "</ul></li>\n"
        ]
      end,
      "</ul></aside>\n"
    ]
  end

  # Deprecated and retired slices, marked in the tree and on the canvas.
  defp life(%{status: nil}), do: ""
  defp life(%{status: status}), do: " life-#{status}"

  defp life_tag(%{status: :deprecated}), do: "<span class=\"life-tag\">deprecated</span>"
  defp life_tag(%{status: :retired}), do: "<span class=\"life-tag\">retired</span>"
  defp life_tag(_), do: ""

  defp chapter_status(ch, report) do
    statuses = Enum.map(ch.slices, &slice_status(report, &1.name))

    cond do
      :fail in statuses -> "fail"
      :pass in statuses -> "pass"
      true -> "none"
    end
  end

  defp slice_status(nil, _), do: :none
  defp slice_status(report, name), do: Verify.slice_status(report, name)

  defp zoom_controls do
    [
      "<div class=\"zoom\"><button data-zoom=\"in\" title=\"Zoom in\">+</button>",
      "<button data-zoom=\"out\" title=\"Zoom out\">−</button>",
      "<button data-zoom=\"fit\" title=\"Fit\">⤢</button></div>\n"
    ]
  end

  defp rail do
    [
      "<nav class=\"rail\">",
      "<button data-lens=\"model\" class=\"on\" title=\"Model\">",
      icon(:model),
      "</button>",
      "<button data-lens=\"verify\" title=\"Verify: the code against the model\">",
      icon(:verify),
      "</button>",
      "<button data-lens=\"live\" title=\"Live: the running app (mix datumo.ide --node)\">",
      icon(:live),
      "</button>",
      "<button data-lens=\"inspect\" title=\"Inspect: read a view on the running app\">",
      icon(:inspect),
      "</button>",
      "</nav>\n"
    ]
  end

  defp icon(:model),
    do:
      ~s(<svg viewBox="0 0 24 24"><rect x="3" y="4" width="7" height="5" rx="1"/><rect x="14" y="4" width="7" height="5" rx="1"/><rect x="8.5" y="15" width="7" height="5" rx="1"/><path d="M6.5 9v3h11V9M12 12v3"/></svg>)

  defp icon(:inspect),
    do:
      ~s(<svg viewBox="0 0 24 24"><circle cx="10.5" cy="10.5" r="6"/><path d="M15 15l5.5 5.5"/></svg>)

  defp icon(:live),
    do: ~s(<svg viewBox="0 0 24 24"><path d="M3 12h4l2.5-6 5 12 2.5-6h4"/></svg>)

  defp icon(:verify),
    do:
      ~s(<svg viewBox="0 0 24 24"><path d="M12 3l8 3v6c0 4.5-3.4 8-8 9-4.6-1-8-4.5-8-9V6z"/><path d="M8.5 12l2.5 2.5 4.5-5"/></svg>)

  defp statusbar(model, report, version, opts) do
    chip =
      case report do
        nil ->
          ~s(<a class="chip bad" href="#lens=verify">doesn't compile</a>)

        report ->
          s = Verify.summary(report)

          if Verify.ok?(report),
            do:
              ~s(<a class="chip ok" data-lens-link="verify">✓ Valid · #{s.steps_passed} steps · #{s.passed} scenarios</a>),
            else:
              ~s[<a class="chip bad" data-lens-link="verify">✗ #{s.steps_failed} step(s) · #{s.failed} scenario(s) failing · #{s.breaches} rule breach(es)</a>]
      end

    slices = model |> Datumo.Model.slices() |> length()

    [
      "<footer class=\"statusbar\"><span class=\"live-dot\"></span>",
      "datumo v#{version} · ",
      esc(model.name || ""),
      " · #{length(model.chapters)} chapters · #{slices} slices",
      contract_note(model),
      if(root = opts[:root], do: [" · ", esc(root)], else: ""),
      "<span class=\"spacer\"></span>",
      ~s[<a class="chip chip-live" data-lens-link="live" title="The running app (Live lens)"></a>],
      chip,
      "</footer>\n"
    ]
  end

  defp palette do
    [
      "<div id=\"palette\" class=\"palette-wrap\" hidden><div class=\"palette\">",
      "<input id=\"palette-input\" placeholder=\"Search chapters, slices, commands, events, views…\" autocomplete=\"off\">",
      "<ul id=\"palette-list\"></ul></div></div>\n"
    ]
  end

  # The events of the contract no slice produces yet, named in the title.
  defp contract_note(model) do
    case Datumo.Model.contract_events(model) do
      [] ->
        ""

      events ->
        names = Enum.map_join(events, ", ", fn {_, e} -> e.name end)

        [
          ~s( · <span title="),
          esc("Events of the contract no slice produces yet: " <> names),
          ~s[">#{length(events)} event(s) not produced yet</span>]
        ]
    end
  end

  # A step's number from its id ("s3-2" → "3.2"), never stored.
  defp number("s" <> rest), do: String.replace(rest, "-", ".")

  ## The overview (EM2, since 0.7.104)

  defp overview_svg(ov, statuses, report) do
    top = Overview.links_h()
    card_h = Overview.card_h()
    chip_w = Overview.chip_w()
    chip_h = Overview.chip_h()
    events = List.last(ov.lanes)
    step_status = fn name -> slice_status(report, name) end

    [
      "<svg class=\"chapter ov\" data-chapter=\"o\" data-w=\"#{ov.width}\" data-h=\"#{ov.height}\" hidden>",
      "<defs><marker id=\"arrowo\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"6\" ",
      "markerHeight=\"6\" orient=\"auto-start-reverse\"><path d=\"M0,0 L10,5 L0,10 z\"/></marker></defs>",
      "<g class=\"viewport\">",
      for l <- ov.lanes do
        [
          "<rect class=\"lane\" data-name=\"#{esc(l.name)}\" x=\"0\" y=\"#{l.y}\" width=\"#{ov.width}\" height=\"#{l.h}\"/>",
          "<text class=\"lane-name\" transform=\"translate(16 #{l.y + div(l.h, 2)}) rotate(-90)\" text-anchor=\"middle\">",
          esc(truncate(l.name, 14)),
          "</text>"
        ]
      end,
      # level 1, zoomed out: a card per chapter over its steps, with every
      # event its steps tell, repeats' too, one after the other
      for c <- ov.chapters do
        steps = Enum.filter(ov.steps, &(&1.n == c.n))

        [
          "<g class=\"ov-big\" data-target=\"#{c.n}\"><rect x=\"#{c.x + 4}\" y=\"#{top}\" width=\"#{c.w - 8}\" ",
          "height=\"#{events.y + events.h - top}\" rx=\"10\"/>",
          "<circle class=\"dot st-#{statuses[c.n]}\" cx=\"#{c.x + 30}\" cy=\"#{top + 40}\" r=\"12\"/>",
          "<text class=\"ov-big-name\" x=\"#{c.x + 54}\" y=\"#{top + 54}\">",
          esc("#{c.n} · #{c.name}"),
          "</text>",
          if Enum.all?(steps, &(&1.events == [])) do
            "<text class=\"ov-big-none\" x=\"#{c.x + 30}\" y=\"#{top + 130}\">no events</text>"
          else
            for st <- steps, {e, ex} <- Enum.zip(st.events, st.event_xs) do
              [
                "<g class=\"ov-big-event#{if st.repeat, do: " repeat", else: ""}\">",
                "<rect x=\"#{ex - 12}\" y=\"#{top + 92}\" width=\"#{Overview.event_w(e)}\" height=\"64\" rx=\"8\"/>",
                "<text x=\"#{ex}\" y=\"#{top + 137}\">",
                esc(e),
                "</text><title>#{esc(st.no)} #{esc(st.name)}: #{esc(e)}</title></g>"
              ]
            end
          end,
          "</g>"
        ]
      end,
      # level 2, zoomed in: each step's names
      "<g class=\"ov-names\">",
      # the arrows first, under the chips
      for a <- ov.arrows do
        d =
          cond do
            a.kind == :works ->
              r = 10

              "M#{a.x1},#{a.y1} L#{a.x1},#{a.y2 + r} Q#{a.x1},#{a.y2} #{a.x1 + r},#{a.y2} L#{a.x2 - 2},#{a.y2}"

            a.kind == :feeds ->
              r = 10

              "M#{a.x1},#{a.y1} L#{a.x1},#{a.foot - r} Q#{a.x1},#{a.foot} #{a.x1 + r},#{a.foot} " <>
                "L#{a.x2 - r},#{a.foot} Q#{a.x2},#{a.foot} #{a.x2},#{a.foot - r} L#{a.x2},#{a.y2 + 2}"

            true ->
              "M#{a.x1},#{a.y1} L#{a.x2},#{if a.y2 > a.y1, do: a.y2 - 2, else: a.y2 + 2}"
          end

        title =
          case a.kind do
            :feeds -> "<title>#{esc(a.event)}</title>"
            :works -> "<title>to-do list</title>"
            _ -> ""
          end

        "<path class=\"ov-arrow k-#{a.kind}\" data-from=\"#{a.from}\" data-to=\"#{a.to}\" d=\"#{d}\" marker-end=\"url(#arrowo)\">#{title}</path>"
      end,
      for c <- ov.chapters do
        [
          "<g class=\"ov-card\" data-target=\"#{c.n}\"><rect x=\"#{c.x + 4}\" y=\"#{top}\" width=\"#{c.w - 8}\" height=\"#{card_h}\" rx=\"6\"/>",
          "<circle class=\"dot st-#{statuses[c.n]}\" cx=\"#{c.x + 18}\" cy=\"#{top + 20}\" r=\"4\"/>",
          "<text class=\"ov-card-name\" x=\"#{c.x + 30}\" y=\"#{top + 25}\">",
          esc(truncate("#{c.n} · #{c.name}", max(8, div(c.w, 9)))),
          "<title>",
          esc(c.name),
          "</title></text>",
          "<text class=\"ov-card-count\" x=\"#{c.x + 18}\" y=\"#{top + 45}\">",
          esc(Enum.join(count_lines(c.counts), " · ")),
          "</text></g>"
        ]
      end,
      for st <- ov.steps do
        x = st.x + 8
        data = "data-slice=\"#{st.id}\" data-target=\"#{st.n}\""
        repeat = if st.repeat, do: " repeat", else: ""
        {flow_kind, flow_name} = st.flow

        [
          # the actor's lane: the screen (or the automation)
          case st.top do
            nil ->
              []

            {kind, text} ->
              # in each lane it sits in: a view people share, in each of theirs
              for y <- st.lane_ys do
                [
                  "<g class=\"ov-step ov-top k-#{kind}#{repeat}\" #{data}>",
                  "<rect x=\"#{x}\" y=\"#{y + 8}\" width=\"#{chip_w}\" height=\"#{chip_h}\" rx=\"4\"/>",
                  "<text class=\"ov-step-name\" x=\"#{x + 8}\" y=\"#{y + 32}\">",
                  esc(truncate(top_text(kind, text), 22)),
                  "</text><title>#{esc(top_title(kind, text))}</title></g>"
                ]
              end
          end,
          # the central lane: the command or the view
          "<g class=\"ov-step k-#{flow_kind}#{repeat} st-#{step_status.(st.name)}\" #{data}>",
          "<rect x=\"#{x}\" y=\"#{st.flow_y + 8}\" width=\"#{chip_w}\" height=\"#{chip_h}\" rx=\"4\"/>",
          "<text class=\"ov-step-name\" x=\"#{x + 8}\" y=\"#{st.flow_y + 24}\"><tspan class=\"no\">#{st.no}</tspan> ",
          esc(truncate(if(st.repeat, do: "↺ " <> flow_name, else: flow_name), 20)),
          "</text>",
          if(st.sub,
            do: [
              "<text class=\"ov-step-sub\" x=\"#{x + 8}\" y=\"#{st.flow_y + 40}\">",
              esc(truncate(st.sub, 24)),
              "</text>"
            ],
            else: []
          ),
          "<title>#{esc(st.no)} #{esc(st.name)}</title></g>",
          # the app's lane: each event the step tells, a chip of its own
          for {e, k} <- Enum.with_index(st.events) do
            y = events.y + 8 + k * (chip_h + Overview.event_gap())

            [
              "<g class=\"ov-step k-event#{repeat}\" #{data}>",
              "<rect x=\"#{x}\" y=\"#{y}\" width=\"#{chip_w}\" height=\"#{chip_h}\" rx=\"4\"/>",
              "<text class=\"ov-step-name\" x=\"#{x + 8}\" y=\"#{y + 25}\">",
              esc(truncate(e, 22)),
              "</text><title>#{esc(e)}</title></g>"
            ]
          end,
          # how it can refuse (since 0.7.108): a red chip per reason, under
          # its events, its words and why on hover
          for {{reason, says, because}, k} <- Enum.with_index(Map.get(st, :refusals, [])) do
            y = events.y + 8 + (length(st.events) + k) * (chip_h + Overview.event_gap())

            [
              "<g class=\"ov-step k-refusal\" #{data}>",
              "<rect x=\"#{x}\" y=\"#{y}\" width=\"#{chip_w}\" height=\"#{chip_h}\" rx=\"4\"/>",
              "<text class=\"ov-step-name\" x=\"#{x + 8}\" y=\"#{y + 25}\">",
              esc(truncate("✕ " <> reason, 22)),
              "</text><title>",
              esc(refusal_title(reason, says, because)),
              "</title></g>"
            ]
          end
        ]
      end,
      "</g>",
      # one link per chapter pair, above the cards
      for l <- ov.links do
        from = Enum.find(ov.chapters, &(&1.n == l.from))
        to = Enum.find(ov.chapters, &(&1.n == l.to))
        x1 = from.x + div(from.w, 2) - 8
        x2 = to.x + div(to.w, 2) + 8
        h = min(top - 14, 24 + div(abs(x2 - x1), 40))
        mid = div(x1 + x2, 2)

        [
          "<g class=\"ov-link#{if l.back, do: " back", else: ""}\" data-link=\"#{l.from}-#{l.to}\">",
          "<path class=\"ov-hit\" d=\"M#{x1},#{top} Q#{mid},#{top - 2 * h} #{x2},#{top}\"/>",
          "<path d=\"M#{x1},#{top} Q#{mid},#{top - 2 * h} #{x2},#{top}\" marker-end=\"url(#arrowo)\"/>",
          "<rect x=\"#{mid - 14}\" y=\"#{top - h - 9}\" width=\"28\" height=\"18\" rx=\"9\"/>",
          "<text x=\"#{mid}\" y=\"#{top - h + 4}\" text-anchor=\"middle\">#{l.count}</text>",
          "<title>#{l.count} read(s) in #{esc(l.to_name)} of what #{esc(l.from_name)} tells</title></g>"
        ]
      end,
      "</g></svg>\n"
    ]
  end

  defp top_text(:screen, screen), do: "▭ " <> screen
  defp top_text(:automation, name), do: "⚙ " <> name
  defp top_text(:no_screen, title), do: title

  defp refusal_title(reason, says, because),
    do:
      Enum.join(
        [":" <> reason, "says: " <> (says || "(no words)")] ++
          if(because, do: ["because: " <> because], else: []),
        "\n"
      )

  defp top_title(:screen, screen), do: "screen: " <> screen
  defp top_title(:automation, name), do: "automation: " <> name
  defp top_title(:no_screen, title), do: title <> " (names no screen)"

  defp count_lines(counts) do
    for {key, word} <- [
          state_change: "state change",
          state_view: "view",
          automation: "automation",
          repeat: "repeat"
        ],
        (n = counts[key]) > 0,
        do: "#{n} #{word}#{if n == 1, do: "", else: "s"}"
  end

  # A link's reads, for the panel.
  defp link_templates(ov) do
    for l <- ov.links do
      [
        "<template id=\"link-#{l.from}-#{l.to}\"><section class=\"card\">",
        "<h1>#{esc(l.to_name)} ← #{esc(l.from_name)}</h1>",
        "<p class=\"muted\">#{l.count} read(s) in chapter #{l.to} of what chapter #{l.from} tells",
        if(l.back,
          do:
            ": a later chapter, so each is a read of what hasn't happened yet (pending left-only).",
          else: "."
        ),
        "</p><ul class=\"link-reads\">",
        for r <- l.reads do
          [_, n, i] = Regex.run(~r/^s(\d+)-(\d+)$/, r.id)

          [
            "<li><a href=\"#c#{n}-s#{i}\">#{esc(r.no)} #{esc(r.step)}</a> reads <code>",
            esc(r.event),
            "</code>, told by #{esc(r.told_by)}</li>"
          ]
        end,
        "</ul></section></template>\n"
      ]
    end
  end

  ## A chapter's canvas

  defp chapter_svg(ch, report) do
    [
      "<svg class=\"chapter\" data-chapter=\"#{ch.n}\" data-w=\"#{ch.width}\" data-h=\"#{ch.height}\" hidden>",
      "<defs><marker id=\"arrow#{ch.n}\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"6\" ",
      "markerHeight=\"6\" orient=\"auto-start-reverse\"><path d=\"M0,0 L10,5 L0,10 z\"/></marker></defs>",
      "<g class=\"viewport\">",
      # the slices' columns, behind everything
      for s <- ch.slices do
        [
          "<rect class=\"col#{life(s)}\" data-slice=\"#{s.id}\" x=\"#{s.x}\" y=\"40\" width=\"#{s.w}\" height=\"#{ch.height - 40}\"/>"
        ]
      end,
      for l <- ch.lanes do
        [
          "<rect class=\"lane\" data-name=\"#{esc(l.name)}\" x=\"0\" y=\"#{l.y}\" width=\"#{ch.width}\" height=\"#{l.h}\"/>",
          "<text class=\"lane-name\" transform=\"translate(16 #{l.y + div(l.h, 2)}) rotate(-90)\" text-anchor=\"middle\">",
          esc(l.name),
          "</text>"
        ]
      end,
      # the chapter's flow, left to right
      "<line class=\"flow\" x1=\"40\" y1=\"18\" x2=\"#{ch.width - 30}\" y2=\"18\" marker-end=\"url(#arrow#{ch.n})\"/>",
      "<text class=\"flow-name\" x=\"56\" y=\"22\">",
      esc(truncate(ch.name, 90)),
      "</text>",
      for s <- ch.slices do
        status = slice_status(report, s.name)

        [
          "<g class=\"slice-head\" data-slice=\"#{s.id}\"><rect x=\"#{s.x}\" y=\"40\" width=\"#{s.w}\" height=\"22\" rx=\"3\"/>",
          "<circle class=\"dot st-#{status}\" cx=\"#{s.x + 10}\" cy=\"51\" r=\"3.5\"/>",
          "<text x=\"#{s.x + div(s.w, 2)}\" y=\"55\" text-anchor=\"middle\">",
          esc(truncate(s.name, 34)),
          "<title>",
          esc(s.name),
          "</title></text></g>"
        ]
      end,
      for e <- ch.edges do
        [
          "<path id=\"#{e.id}\" class=\"edge k-#{e.kind}\" data-from=\"#{e.from}\" data-to=\"#{e.to}\" d=\"",
          e.path,
          "\" marker-end=\"url(#arrow#{ch.n})\"/>"
        ]
      end,
      Enum.map(ch.nodes, &node_svg(&1, Map.new(ch.slices, fn sl -> {sl.id, sl.name} end))),
      "</g></svg>\n"
    ]
  end

  defp node_svg(%{kind: :access} = n, _names) do
    [
      "<g class=\"node k-access\" data-id=\"#{n.id}\" data-slice=\"#{n.slice}\" transform=\"translate(#{n.x} #{n.y})\">",
      "<rect width=\"#{n.w}\" height=\"#{n.h}\" rx=\"14\"/>",
      "<text x=\"#{div(n.w, 2)}\" y=\"18\" text-anchor=\"middle\">",
      if(n.name == "internal", do: "internal · no access", else: ["access · ", esc(n.name)]),
      "</text></g>"
    ]
  end

  # A step's wireframe (`Datumo.Model.Wireframe`): what the person looks at
  # and what they type there.
  defp node_svg(%{kind: :screen} = n, _names) do
    r = Layout.wire_row()
    inner = n.w - 16

    [
      "<g class=\"node k-screen#{if n.repeat, do: " repeat", else: ""}\" data-id=\"#{n.id}\" data-slice=\"#{n.slice}\" ",
      "data-screen=\"",
      esc(n.name),
      "\" transform=\"translate(#{n.x} #{n.y})\"><title>",
      esc(n.name),
      "</title><rect class=\"body\" width=\"#{n.w}\" height=\"#{n.h}\" rx=\"5\"/>",
      for {row, j} <- Enum.with_index(n.rows) do
        wire_row(row, 8, 6 + j * r, inner, r)
      end,
      "</g>"
    ]
  end

  defp node_svg(n, names) do
    w = n.w

    [
      "<g class=\"node k-#{n.kind}#{if n[:repeat], do: " repeat", else: ""}#{if n[:failed], do: " failed", else: ""}\" data-id=\"#{n.id}\" data-slice=\"#{n.slice}\"",
      # A portal or an unplaced repeat jumps elsewhere; a repeat told in
      # place opens its own card (its lines), linked to the original by name.
      if(n[:target] && n.kind in [:portal, :repeat],
        do: " data-target=\"#{n.target}\"",
        else: ""
      ),
      if(n[:original],
        do: [" data-retells=\"", esc(n.original), "\""],
        else: ""
      ),
      # what the Live lens matches its numbers to
      case n.kind do
        k when k in [:event, :portal] -> [" data-event=\"", esc(n.name), "\""]
        :processor -> [" data-automation=\"", esc(names[n.slice]), "\""]
        :view -> [" data-view=\"", esc(names[n.slice]), "\""]
        :repeat -> [" data-original=\"", esc(n.name), "\""]
        _ -> ""
      end,
      " transform=\"translate(#{n.x} #{n.y})\"><title>",
      esc(n.name),
      if(n.module, do: ["\n", esc(inspect(n.module))], else: ""),
      if(n[:repeat], do: ["\nretells ", esc(n.original)], else: ""),
      if(n[:hint], do: ["\n", esc(n.hint)], else: ""),
      "</title>",
      "<rect class=\"body\" width=\"#{w}\" height=\"#{n.h}\" rx=\"5\"/>",
      "<path class=\"head\" d=\"M0,5 a5,5 0 0 1 5,-5 h#{w - 10} a5,5 0 0 1 5,5 v#{Layout.head() - 5} h-#{w} z\"/>",
      "<text class=\"title\" x=\"9\" y=\"16\">",
      case n.kind do
        :portal -> "↗ "
        :repeat -> "↻ "
        :refusal -> "✕ "
        _ -> if n[:repeat], do: "↻ ", else: ""
      end,
      esc(truncate(n.name, 28)),
      "</text>",
      if(n[:table], do: table_svg(n.table, w), else: fields_svg(n.fields, w)),
      "</g>"
    ]
  end

  defp line_y(i), do: Layout.head() + 12 + i * Layout.row()

  defp fields_svg(fields, w) do
    rows = Layout.max_rows()
    {shown, rest} = Enum.split(fields, rows)

    [
      for {{name, value, markers}, i} <- Enum.with_index(shown) do
        field_svg(name, value, markers, line_y(i), w)
      end,
      if(rest != [],
        do: [
          "<text class=\"field more\" x=\"9\" y=\"#{line_y(rows)}\">+ #{length(rest)} more</text>"
        ],
        else: ""
      )
    ]
  end

  # `name  value`: the value at the right, its markers as badges before the
  # name (`#` a tag, `◆` generated, …), said in full on hover.
  defp field_svg(name, value, markers, y, w) do
    note? = :note in markers
    badges = Enum.map_join(markers, "", &badge/1)

    [
      "<text class=\"field#{Enum.map_join(markers, "", &" f-#{marker_class(&1)}")}\" x=\"9\" y=\"#{y}\">",
      if(markers != [] and not note?,
        do: ["<title>", esc(marker_words(markers)), "</title>"],
        else: ""
      ),
      esc(badges),
      esc(truncate(name, if(value == "", do: 30, else: 15))),
      "</text>",
      if(value != "",
        do: [
          "<text class=\"type value\" x=\"#{w - 9}\" y=\"#{y}\" text-anchor=\"end\">",
          esc(truncate(value, 15)),
          "<title>",
          esc(value),
          "</title></text>"
        ],
        else: ""
      )
    ]
  end

  defp badge(:tag), do: "# "
  defp badge({:generated, _}), do: "◆ "
  defp badge(:generated), do: "◆ "
  defp badge(:optional), do: "○ "
  defp badge(:one_of), do: "≡ "
  defp badge(:personal), do: "※ "
  defp badge(:derived), do: "ƒ "
  defp badge(:from), do: "← "
  defp badge(:step), do: "→ "
  defp badge(:row), do: ""
  defp badge(:note), do: ""
  defp badge(:changed), do: "~ "

  defp marker_class({:generated, _}), do: "generated"
  defp marker_class(m), do: to_string(m)

  defp marker_words(markers) do
    Enum.map_join(markers, "; ", fn
      :tag -> "a tag"
      {:generated, :id} -> "generated: a new id"
      {:generated, :now} -> "generated: the time"
      {:generated, {:actor, f}} -> "generated: the caller's #{f}"
      {:generated, _} -> "generated by the slice's Input"
      :generated -> "generated"
      :optional -> "optional"
      :one_of -> "one of a list"
      :personal -> "personal"
      :derived -> "derived: computed, not carried"
      :from -> "from another event's field"
      :step -> "the row's next step"
      :row -> "the to-do row it works"
      :note -> ""
      :changed -> "changed since the view's last frame"
    end)
  end

  # A view step's frame: its args, then its record or its rows.
  defp table_svg(%{one: true} = t, w) do
    offset = if t.args, do: 1, else: 0

    [
      args_svg(t),
      for {{name, value, markers}, i} <- Enum.with_index(t.fields) do
        field_svg(name, value, markers, line_y(i + offset), w)
      end
    ]
  end

  defp table_svg(%{one: false} = t, _w) do
    offset = if t.args, do: 1, else: 0

    cols =
      Enum.map_join(t.cols, " · ", fn {name, markers} ->
        Enum.map_join(markers, "", &badge/1) <> name
      end)

    [
      args_svg(t),
      "<text class=\"field cols\" x=\"9\" y=\"#{line_y(offset)}\">",
      esc(truncate(cols, 34)),
      "<title>",
      esc(cols),
      "</title></text>",
      if(t.rows == [],
        do: ["<text class=\"field f-note\" x=\"9\" y=\"#{line_y(offset + 1)}\">no rows</text>"],
        else:
          for {{row, change}, i} <-
                Enum.with_index(
                  Enum.zip(t.rows, Map.get(t, :delta) || List.duplicate(:same, length(t.rows)))
                ) do
            text = Enum.join(row, " · ")
            {prefix, class, words} = row_change(change)

            [
              "<text class=\"field rowline#{class}\" x=\"9\" y=\"#{line_y(offset + 1 + i)}\">",
              esc(truncate(prefix <> text, 34)),
              "<title>",
              esc(text <> words),
              "</title></text>"
            ]
          end
      ),
      if(t.more > 0,
        do: [
          "<text class=\"field more\" x=\"9\" y=\"#{line_y(offset + 1 + length(t.rows))}\">+ #{t.more} more</text>"
        ],
        else: ""
      ),
      case Map.get(t, :removed, 0) do
        0 ->
          ""

        k ->
          y = line_y(offset + 1 + max(length(t.rows), 1) + if(t.more > 0, do: 1, else: 0))

          [
            "<text class=\"field row-removed\" x=\"9\" y=\"#{y}\">− #{k} gone since the last frame",
            "<title>rows this view showed before and doesn't now</title></text>"
          ]
      end
    ]
  end

  # A row against the view's previous frame (since 0.7.98).
  defp row_change(:added), do: {"+ ", " row-added", " (new since the last frame)"}
  defp row_change(:changed), do: {"~ ", " row-changed", " (changed since the last frame)"}
  defp row_change(_), do: {"", "", ""}

  defp args_svg(%{args: nil}), do: ""

  defp args_svg(%{args: args}),
    do: [
      "<text class=\"field args\" x=\"9\" y=\"#{line_y(0)}\">args: ",
      esc(truncate(args, 28)),
      "</text>"
    ]

  defp wire_row({:title, text}, x, y, w, r),
    do: [
      "<rect class=\"bar\" x=\"0\" y=\"0\" width=\"#{w + 16}\" height=\"#{y + r}\" rx=\"5\"/>",
      "<text class=\"title\" x=\"#{x}\" y=\"#{y + 11}\">",
      esc(truncate(text, 30)),
      "</text>"
    ]

  defp wire_row({:cols, names}, x, y, w, r) do
    cw = div(w, length(names))

    for {name, k} <- Enum.with_index(names) do
      [
        "<rect class=\"th\" x=\"#{x + k * cw}\" y=\"#{y + 2}\" width=\"#{cw - 2}\" height=\"#{r - 3}\"/>",
        "<text class=\"wf\" x=\"#{x + k * cw + 3}\" y=\"#{y + 11}\">",
        esc(truncate(human(name), div(cw, 6))),
        "</text>"
      ]
    end
  end

  defp wire_row(:cell, x, y, w, r),
    do: "<rect class=\"td\" x=\"#{x}\" y=\"#{y + 2}\" width=\"#{w}\" height=\"#{r - 3}\"/>"

  defp wire_row({kind, name}, x, y, w, r) when kind in [:fact, :input] do
    half = div(w, 2)

    [
      "<text class=\"wf\" x=\"#{x}\" y=\"#{y + 11}\">",
      esc(truncate(human(name), div(half, 6))),
      "</text>",
      if(kind == :input,
        do:
          "<rect class=\"in\" x=\"#{x + half}\" y=\"#{y + 2}\" width=\"#{half}\" height=\"#{r - 3}\" rx=\"2\"/>",
        else:
          "<line class=\"ln\" x1=\"#{x + half}\" y1=\"#{y + 12}\" x2=\"#{x + w}\" y2=\"#{y + 12}\"/>"
      )
    ]
  end

  defp wire_row({:note, text}, x, y, _w, _r),
    do: ["<text class=\"wn\" x=\"#{x}\" y=\"#{y + 11}\">", esc(truncate(text, 34)), "</text>"]

  defp wire_row({:button, text}, x, y, w, r) do
    bw = min(w, 16 + 6 * String.length(text))

    [
      "<rect class=\"btn\" x=\"#{x + w - bw}\" y=\"#{y + 1}\" width=\"#{bw}\" height=\"#{r - 2}\" rx=\"3\"/>",
      "<text class=\"wb\" x=\"#{x + w - div(bw, 2)}\" y=\"#{y + 11}\" text-anchor=\"middle\">",
      esc(truncate(text, div(bw, 6))),
      "</text>"
    ]
  end

  defp wire_row(_row, _x, _y, _w, _r), do: ""

  defp human(name), do: name |> to_string() |> String.replace("_", " ")

  ## What the panel shows, rendered once

  defp templates(numbered, producers, report) do
    [
      for {n, chapter, slices} <- numbered, {slice, i} <- Enum.with_index(slices, 1) do
        [
          "<template id=\"card-s#{n}-#{i}\">",
          Diagram.card(n, i, slice, chapter.name, producers, report),
          "</template>\n"
        ]
      end,
      "<template id=\"verify-summary\">",
      if(report,
        do: Diagram.verification_page(numbered, report),
        else: "<section><h1>The project doesn't compile</h1></section>"
      ),
      "</template>\n"
    ]
  end

  # What the palette searches: chapters, slices and their elements.
  defp index_json(chapters) do
    entries =
      for ch <- chapters do
        [%{"label" => ch.name, "kind" => "chapter", "c" => ch.n, "no" => "#{ch.n}"}] ++
          for(
            s <- ch.slices,
            do: %{
              "label" => s.name,
              "kind" => "slice",
              "c" => ch.n,
              "s" => s.id,
              "no" => number(s.id),
              "sub" => kind(s.type)
            }
          ) ++
          for(
            node <- ch.nodes,
            node.kind in [:command, :event, :view, :processor],
            do: %{
              "label" => node.name,
              "kind" => to_string(node.kind),
              "c" => ch.n,
              "n" => node.id,
              "s" => node.slice,
              "sub" => ch.name
            }
          )
      end

    entries |> List.flatten() |> Jason.encode!() |> String.replace("</", "<\\/")
  end

  defp kind(:state_change), do: "state change"
  defp kind(:state_view), do: "state view"
  defp kind(:automation), do: "automation"
  defp kind(:repeat), do: "repeat"

  defp truncate(text, n) do
    text = to_string(text)
    if String.length(text) > n, do: String.slice(text, 0, n - 1) <> "…", else: text
  end

  defp esc(text) do
    text
    |> to_string()
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
  end
end
