defmodule Datumo.IDE.Overview do
  @moduledoc false
  # The whole model on one page (EM2, since 0.7.104), computed, never stored:
  # every chapter in the model's order, every step a column with names only
  # as Event Modeling lays them out: the screens in a lane per actor (an
  # automation in the system's), commands and views in the central lane,
  # the events below. Zoomed out, each chapter is a card with
  # its steps' events in order, repeats' too; zoomed in, its steps' names. Between chapters, one link per
  # pair with the count of reads of what the other told: a link pointing
  # back is a read of a later chapter (`pending: [left_only: …]` only); a
  # pack's chapters are outside that order.
  #
  # %{width, height, lanes: [%{name, y, h}], chapters: [card], steps: [step],
  #   links: [link]}
  # card: %{n, name, x, w, counts: %{state_change:, state_view:, automation:,
  #   repeat:}}
  # arrows: %{kind (:sends | :tells | :feeds | :shows | :works), from, to (step ids),
  #   x1, y1, x2, y2, event and foot (the y it runs along) for :feeds;
  #   :works is a to-do view to its processor}
  # step: %{n, i, no ("3.2"), id ("s3-2"), name, kind, repeat, lanes (its
  #   top's lane keys, `Datumo.IDE.Lanes`), lane_ys (their y),
  #   top ({:screen | :no_screen | :automation, text} | nil: the actor's
  #   lane), flow ({:command | :view, name}: the central lane), sub, events,
  #   refusals ([{reason, says, because}], zoomed in under the events),
  #   x, w, event_xs (where each event starts, zoomed out), lane_y (the
  #   first), flow_y}
  # link: %{from, to, count, back, reads: [%{step, no, id, event, told_by}]}

  alias Datumo.Model
  alias Datumo.Model.Slice

  @col 176
  @chip_w 160
  @chip_h 40
  @lane_h 56
  @event_gap 6
  @gap 48
  @left 70
  @links_h 110
  @card_h 58

  def col, do: @col
  def chip_w, do: @chip_w
  def chip_h, do: @chip_h
  def event_gap, do: @event_gap
  def card_h, do: @card_h
  def links_h, do: @links_h

  @doc "Step numbers: `{n, i}` for each step's chapter and place, \"n.i\"."
  def number(n, i), do: "#{n}.#{i}"

  def layout(%Model{} = model) do
    originals =
      for {_, %Slice{type: type} = s} <- Model.all_slices(model),
          type != :repeat,
          into: %{},
          do: {s.name, s}

    # Each step, numbered, with what it is and who it's for.
    {cards, steps, _x} =
      model.chapters
      |> Enum.with_index(1)
      |> Enum.reduce({[], [], @left}, fn {chapter, n}, {cards, steps, x} ->
        chapter_steps =
          chapter.slices
          |> Enum.with_index(1)
          |> Enum.map(fn {s, i} ->
            original = if s.type == :repeat, do: originals[s.repeats], else: s
            kind = if original, do: original.type, else: s.type

            %{
              n: n,
              i: i,
              no: number(n, i),
              id: "s#{n}-#{i}",
              name: s.name,
              kind: kind,
              repeat: s.type == :repeat,
              lanes: lanes_of(s, original),
              top: top(s, original),
              flow: flow(s, original),
              sub: sub(s, original),
              pack: original != nil and original.pack != nil,
              events: Enum.map(List.wrap(s.produces), & &1.name),
              refusals: Datumo.IDE.Layout.refusal_reasons(s),
              reads: reads(s, original),
              todo: todo(original),
              x: 0
            }
          end)
          # Each step as wide as its events need zoomed out, one after the
          # other: the chapter grows to fit them.
          |> Enum.map_reduce(x, fn st, at ->
            {xs, events_w} = event_slots(st.events)
            w = max(@col, events_w)
            {%{st | x: at} |> Map.merge(%{w: w, event_xs: Enum.map(xs, &(&1 + at))}), at + w}
          end)
          |> elem(0)

        w =
          case chapter_steps do
            [] -> @col
            _ -> Enum.reduce(chapter_steps, 0, &(&1.w + &2))
          end

        card = %{
          n: n,
          name: chapter.name,
          x: x,
          w: w,
          counts: counts(chapter.slices)
        }

        {cards ++ [card], steps ++ chapter_steps, x + w + @gap}
      end)

    lanes = lanes(model, steps)
    lane_y = Map.new(lanes, &{&1.key, &1.y})

    flow_y = Map.fetch!(lane_y, :flow)

    steps =
      for s <- steps do
        s
        |> Map.put(:lane_ys, if(s.top, do: Enum.map(s.lanes, &Map.fetch!(lane_y, &1)), else: []))
        |> then(&Map.put(&1, :lane_y, List.first(&1.lane_ys)))
        |> Map.put(:flow_y, flow_y)
      end

    events_lane = List.last(lanes)
    arrows = arrows(steps, events_lane)

    # the events lane deep enough for the arrows' tracks along its foot
    foot = arrows |> Enum.map(&Map.get(&1, :foot, 0)) |> Enum.max(fn -> 0 end)
    events_lane = %{events_lane | h: max(events_lane.h, foot + 12 - events_lane.y)}
    lanes = List.replace_at(lanes, -1, events_lane)

    width =
      case List.last(cards) do
        nil -> @left + @col
        c -> c.x + c.w + @left
      end

    %{
      width: width,
      height: events_lane.y + events_lane.h + 20,
      lanes: lanes,
      chapters: cards,
      steps: steps,
      links: links(steps, cards),
      arrows: arrows
    }
  end

  # Zoomed out, the events are written large, one after the other: where
  # each starts in its step, and how wide the step must be for them.
  @event_char 25
  @event_pad 48
  @doc "An event's box width, zoomed out."
  def event_w(name), do: String.length(name) * @event_char + 24

  defp event_slots(events) do
    Enum.map_reduce(events, 0, fn e, at ->
      {at + 16, at + String.length(e) * @event_char + @event_pad}
    end)
  end

  # The actor's lane, Event Modeling's top: the screen a person sees (a
  # repeat shows its original's), the step's title when it names none; an
  # automation's processor in the system's lane; nothing for a step nobody
  # sees (no access).
  defp top(_s, %Slice{type: :automation} = original),
    do: {:automation, (original.processor && original.processor.name) || original.name}

  defp top(s, %Slice{access: access} = original) when access != nil do
    case s.screen || original.screen do
      nil -> {:no_screen, s.name}
      screen -> {:screen, screen}
    end
  end

  defp top(_s, _original), do: nil

  # The central lane: the command a step sends, or the view it shows.
  defp flow(s, %Slice{type: type} = original) when type in [:state_change, :automation] do
    case s.command || original.command do
      %{module: m} when m != nil -> {:command, short(m)}
      _ -> {:command, original.name}
    end
  end

  defp flow(_s, %Slice{type: :state_view, name: name}), do: {:view, name}
  defp flow(s, _original), do: {:view, s.name}

  # Under the central lane's name: the step's title when it says more (a
  # repeat's own title, a state change's).
  defp sub(s, original) do
    label =
      case flow(s, original || s) do
        {_, label} -> label
      end

    if s.name != label, do: s.name
  end

  defp short(module), do: module |> Module.split() |> List.last()

  # Who a step is for: its slice's access; an automation is the system's.
  defp lanes_of(s, nil), do: Datumo.IDE.Lanes.of(s, s)
  defp lanes_of(s, original), do: Datumo.IDE.Lanes.of(s, original)

  # What a step reads: its own reads when the model says them, else the
  # view's (a view written before reads per step).
  defp reads(%Slice{story: %{reads: reads}}, _original) when is_list(reads) and reads != [],
    do: Enum.map(reads, &to_string/1)

  defp reads(%Slice{type: :state_view, story: story}, %Slice{reads: reads})
       when story == nil or not is_map_key(story, :reads),
       do: Enum.map(reads || [], &to_string/1)

  # a repeat of a view reads what its view reads
  defp reads(%Slice{type: :repeat}, %Slice{type: :state_view, reads: reads}),
    do: Enum.map(reads || [], &to_string/1)

  defp reads(_s, _original), do: []

  # the state view an automation works from (its to-do list)
  defp todo(%Slice{type: :automation, todo: todo}) when is_binary(todo), do: todo
  defp todo(_), do: nil

  @doc "Where a step's chips sit, zoomed in: its screen, its command or view, its k-th event."
  def chip_x(st), do: st.x + 8
  def top_y(st), do: st.lane_y + 8
  def flow_chip_y(st), do: st.flow_y + 8
  def event_y(events_lane, k), do: events_lane.y + 8 + k * (@chip_h + @event_gap)

  # Event Modeling's arrows inside each chapter, zoomed in: the screen
  # sends the command, the command tells its events, an event feeds the
  # views (and deciders) that read it, a view feeds its screen. An event
  # feeds a reader from the nearest step before it in the chapter that
  # tells it; reads of another chapter are its links.
  defp arrows(steps, events_lane) do
    Enum.flat_map(steps, fn st ->
      x = chip_x(st)
      mid = x + div(@chip_w, 2)
      flow_top = flow_chip_y(st)

      # one arrow per lane the step's top sits in (a view several people
      # share is drawn in each of their lanes)
      top =
        for y <- st.lane_ys, st.top != nil do
          if elem(st.flow, 0) == :view,
            do: %{
              kind: :shows,
              from: st.id,
              to: st.id,
              x1: mid,
              y1: flow_top,
              x2: mid,
              y2: y + 8 + @chip_h
            },
            else: %{
              kind: :sends,
              from: st.id,
              to: st.id,
              x1: mid,
              y1: y + 8 + @chip_h,
              x2: mid,
              y2: flow_top
            }
        end

      tells =
        if st.events != [] and elem(st.flow, 0) == :command,
          do: [
            %{
              kind: :tells,
              from: st.id,
              to: st.id,
              x1: mid,
              y1: flow_top + @chip_h,
              x2: mid,
              y2: event_y(events_lane, 0)
            }
          ],
          else: []

      before = Enum.filter(steps, &(&1.n == st.n and &1.i < st.i))

      feeds =
        for event <- Enum.uniq(st.reads),
            teller = before |> Enum.filter(&(event in &1.events)) |> List.last(),
            teller != nil do
          # from under the teller's events, along the foot of the events
          # lane, up the reader's column (a view's column has no events)
          k = Enum.find_index(teller.events, &(&1 == event))
          last = length(teller.events) - 1

          %{
            kind: :feeds,
            event: event,
            from: teller.id,
            to: st.id,
            x1: chip_x(teller) + div(@chip_w, 2) + 12 * k,
            y1: event_y(events_lane, last) + @chip_h,
            x2: mid,
            y2: flow_top + @chip_h
          }
        end

      # the processor works from its to-do view: from the nearest step
      # before it in the chapter that shows that view, up into the
      # system's lane and along to the processor
      works =
        with name when is_binary(name) <- st.todo,
             %{} = view <- before |> Enum.filter(&(&1.flow == {:view, name})) |> List.last(),
             y when is_integer(y) <- st.lane_y do
          vx = chip_x(view) + div(@chip_w, 2)

          [
            %{
              kind: :works,
              from: view.id,
              to: st.id,
              x1: vx,
              y1: flow_chip_y(view),
              x2: x,
              y2: top_y(st) + div(@chip_h, 2)
            }
          ]
        else
          _ -> []
        end

      top ++ tells ++ feeds ++ works
    end)
    |> tracks(events_lane.y + events_lane.h + 4)
  end

  # Each arrow along the foot of the events lane on a track of its own
  # where its span overlaps another's, so each can be followed.
  @track 9
  defp tracks(arrows, base) do
    {feeds, others} = Enum.split_with(arrows, &(&1.kind == :feeds))

    {placed, _} =
      feeds
      |> Enum.sort_by(&{&1.x1, &1.x2})
      |> Enum.map_reduce([], fn a, ends ->
        track = Enum.find_index(ends, &(&1 + 6 < a.x1)) || length(ends)

        ends =
          if track < length(ends), do: List.replace_at(ends, track, a.x2), else: ends ++ [a.x2]

        {Map.put(a, :foot, base + track * @track), ends}
      end)

    others ++ placed
  end

  defp counts(slices) do
    base = %{state_change: 0, state_view: 0, automation: 0, repeat: 0}
    Enum.reduce(slices, base, fn s, acc -> Map.update(acc, s.type, 1, &(&1 + 1)) end)
  end

  # Event Modeling's lanes: one per actor a step shows a screen to, in the
  # model's order (others after), the system's for automations; the
  # central lane for commands and views; the events lane last.
  defp lanes(model, steps) do
    used = for s <- steps, s.top, k <- s.lanes, do: k
    keys = Datumo.IDE.Lanes.ordered(model.actors, used)

    top = @links_h + @card_h + 16

    actor_lanes =
      keys
      |> Enum.with_index()
      |> Enum.map(fn {{key, name}, k} ->
        %{key: key, name: name, y: top + k * @lane_h, h: @lane_h}
      end)

    flow_y = top + length(actor_lanes) * @lane_h
    # zoomed in, a step's refusals sit under its events (since 0.7.108)
    most =
      steps
      |> Enum.map(&(length(&1.events) + length(Map.get(&1, :refusals, []))))
      |> Enum.max(fn -> 0 end)

    events_y = flow_y + @lane_h

    actor_lanes ++
      [
        %{key: :flow, name: "Commands, views", y: flow_y, h: @lane_h},
        %{
          key: :events,
          name: Datumo.IDE.Layout.events_lane(model),
          y: events_y,
          h: max(most, 1) * (@chip_h + @event_gap) + 16 - @event_gap
        }
      ]
  end

  # One link per chapter pair: the reads in chapter `to` of events chapter
  # `from` tells and `to` doesn't tell itself; `from` is the first chapter
  # that tells the event. Events no step tells (a contract's, a pack's,
  # elsewhere) link nothing.
  defp links(steps, cards) do
    told =
      steps
      |> Enum.filter(&(&1.kind in [:state_change, :automation]))
      |> Enum.reduce(%{}, fn s, acc ->
        Enum.reduce(s.events, acc, fn e, acc -> Map.update(acc, e, [s], &(&1 ++ [s])) end)
      end)

    names = Map.new(cards, &{&1.n, &1.name})

    # A pack's chapters are outside the one order (EM2): a link that
    # touches one is never a warning.
    packs =
      steps
      |> Enum.group_by(& &1.n)
      |> Enum.filter(fn {_, ss} -> Enum.all?(ss, & &1.pack) end)
      |> MapSet.new(fn {n, _} -> n end)

    reads =
      for s <- steps,
          event <- s.reads,
          tellers = Map.get(told, event, []),
          tellers != [],
          not Enum.any?(tellers, &(&1.n == s.n)),
          teller = hd(tellers) do
        %{
          from: teller.n,
          to: s.n,
          step: s.name,
          no: s.no,
          id: s.id,
          event: event,
          told_by: teller
        }
      end

    reads
    |> Enum.group_by(&{&1.from, &1.to})
    |> Enum.sort()
    |> Enum.map(fn {{from, to}, rs} ->
      %{
        from: from,
        to: to,
        from_name: names[from],
        to_name: names[to],
        count: length(rs),
        back: from > to and not MapSet.member?(packs, from) and not MapSet.member?(packs, to),
        reads:
          for r <- rs do
            %{
              step: r.step,
              no: r.no,
              id: r.id,
              event: r.event,
              told_by: "#{r.told_by.no} #{r.told_by.name}"
            }
          end
      }
    end)
  end
end
