defmodule Datumo.IDE.LayoutTest.Lands do
  use Datumo.Model, name: "Lands"

  alias Datumo.Jobs

  chapter "Jobs" do
    state_view "Overview" do
      read_model Jobs.JobsToDo
      reads [Jobs.JobRequested]
      access :member
    end

    state_change "Request job" do
      command Jobs.RequestJob
      decider Jobs.RequestDecider
      produces Jobs.JobRequested
      access :member
    end

    state_view "My jobs" do
      read_model Jobs.JobsToDo
      reads [Jobs.JobRequested]
      access :member
    end
  end
end

defmodule Datumo.IDE.LayoutTest do
  use ExUnit.Case, async: true

  alias Datumo.IDE.Layout

  test "a page per chapter: a column per slice, a lane per actor, nodes in theirs" do
    [chapter] = Layout.chapters(Datumo.Jobs.Model.__datumo_model__())

    assert chapter.n == 1

    assert Enum.map(chapter.slices, & &1.name) == [
             "Request job",
             "Jobs to do",
             "Do job",
             "Do job by hand"
           ]

    # the events lane is named after the app that tells them (since 0.7.104)
    # one lane per actor (since 0.7.104): only automations' here, the system's
    assert Enum.map(chapter.lanes, & &1.name) == [
             "System (Automation)",
             "information flow",
             "Jobs"
           ]

    [who, flow, events] = chapter.lanes

    by_kind = Enum.group_by(chapter.nodes, & &1.kind)
    assert length(by_kind.command) == 3
    assert length(by_kind.processor) == 2
    assert [%{name: "Jobs to do"}] = by_kind.view

    for n <- by_kind.processor ++ Map.get(by_kind, :access, []),
        do: assert(n.y >= who.y and n.y < flow.y)

    for n <- by_kind.command ++ by_kind.view, do: assert(n.y >= flow.y and n.y < events.y)
    for n <- by_kind.event, do: assert(n.y >= events.y)

    # the columns are in the model's order, left to right
    xs = chapter.slices |> Enum.map(& &1.x)
    assert xs == Enum.sort(xs)
  end

  test "a lane per actor, in the model's order, then the system's; nobody's steps have none" do
    model = Datumo.Jobs.Model.__datumo_model__()
    [chapter] = model.chapters

    slices =
      Enum.map(chapter.slices, fn
        %{name: "Request job"} = s -> %{s | access: :clerk}
        %{name: "Jobs to do"} = s -> %{s | access: :boss}
        s -> s
      end)

    model = %{
      model
      | chapters: [%{chapter | slices: slices}],
        actors: [
          %Datumo.Model.Actor{name: :boss, label: "Boss"},
          %Datumo.Model.Actor{name: :clerk}
        ]
    }

    [laid] = Layout.chapters(model)

    assert Enum.map(laid.lanes, & &1.name) ==
             ["Boss", "clerk", "System (Automation)", "information flow", "Jobs"]

    [boss, clerk, system | _] = laid.lanes

    lane_of = fn kind, slice ->
      Enum.find(laid.nodes, &(&1.kind == kind and &1.slice == slice))
    end

    assert lane_of.(:access, "s1-1").y in clerk.y..(clerk.y + clerk.h)
    assert lane_of.(:access, "s1-2").y in boss.y..(boss.y + boss.h)
    assert lane_of.(:processor, "s1-3").y in system.y..(system.y + system.h)

    # without access nothing is drawn up there
    [plain] = Layout.chapters(Datumo.Jobs.Model.__datumo_model__())
    refute Enum.any?(plain.nodes, &(&1.kind == :access))
  end

  test "a lane per person (since 0.7.105): Bo (Clerk), a view shared in each lane" do
    model = Datumo.Jobs.Model.__datumo_model__()
    [chapter] = model.chapters

    slices =
      Enum.map(chapter.slices, fn
        %{name: "Request job"} = s -> %{s | access: :clerk, by: ["Bo"]}
        %{name: "Jobs to do"} = s -> %{s | access: :clerk, by: ["Bo", "Cy"]}
        %{name: "Do job"} = s -> %{s | by: ["Cy"]}
        s -> s
      end)

    model = %{
      model
      | chapters: [%{chapter | slices: slices}],
        actors: [%Datumo.Model.Actor{name: :clerk, label: "Clerk", people: ["Bo", "Cy"]}]
    }

    [laid] = Layout.chapters(model)

    assert Enum.map(laid.lanes, & &1.name) ==
             ["Bo (Clerk)", "Cy (Clerk)", "System (Automation)", "information flow", "Jobs"]

    [bo, cy, system | _] = laid.lanes
    in_lane = fn n, lane -> n.y >= lane.y and n.y < lane.y + lane.h end

    [request] = Enum.filter(laid.nodes, &(&1.slice == "s1-1" and &1.kind == :access))
    assert in_lane.(request, bo)

    # the view Bo and Cy share: in each of their lanes, ids apart
    shared = Enum.filter(laid.nodes, &(&1.slice == "s1-2" and &1.kind == :access))
    assert length(shared) == 2 and Enum.uniq_by(shared, & &1.id) == shared
    assert Enum.any?(shared, &in_lane.(&1, bo)) and Enum.any?(shared, &in_lane.(&1, cy))

    # the automation serving Cy sits in Cy's lane; the other one, the system's
    [serving] = Enum.filter(laid.nodes, &(&1.slice == "s1-3" and &1.kind == :processor))
    assert in_lane.(serving, cy)
    [background] = Enum.filter(laid.nodes, &(&1.slice == "s1-4" and &1.kind == :processor))
    assert in_lane.(background, system)
  end

  test "a repeat: its own column, its own lines, lighter, pointing at the original's chapter" do
    model =
      Datumo.Model.from_map(%{
        "datumo_model" => 1,
        "name" => "R",
        "chapters" => [
          %{
            "name" => "Lending",
            "slices" => [
              %{"name" => "Lend", "type" => "state_change", "command" => %{"name" => "Lend Book"}}
            ]
          },
          %{
            "name" => "Focus",
            "slices" => [%{"name" => "Lend again", "type" => "repeat", "repeats" => "Lend"}]
          }
        ]
      })

    [_, focus] = Layout.chapters(model)
    assert [%{name: "Lend again", type: :repeat}] = focus.slices

    assert [%{kind: :command, name: "Lend Book", repeat: true, original: "Lend", target: 1}] =
             focus.nodes

    assert focus.edges == []

    html = IO.iodata_to_binary(Datumo.IDE.Page.render(model, nil, "now"))
    assert html =~ ~s(data-retells="Lend")
    assert html =~ ~s(class="node k-command repeat")
    # told in place: it opens its own card, it doesn't jump to the original
    refute html =~
             ~s(class="node k-command repeat" data-id="n2-1-c" data-slice="s2-1" data-target)

    assert html =~ "<span class=\"kind\">repeat</span> Lend again"
  end

  test "a repeat's top is its original's (0.7.106): its screen, in its own people's lane" do
    model =
      Datumo.Model.from_map(%{
        "datumo_model" => 1,
        "name" => "R",
        "actors" => [%{"name" => "member", "label" => "Member", "people" => ["Ana", "Bo"]}],
        "chapters" => [
          %{
            "name" => "Lending",
            "slices" => [
              %{
                "name" => "Lend",
                "type" => "state_change",
                "command" => %{"name" => "Lend Book"},
                "access" => "member",
                "screen" => "Desk",
                "by" => ["Ana"]
              },
              %{"name" => "Bo lends", "type" => "repeat", "repeats" => "Lend", "by" => ["Bo"]}
            ]
          }
        ]
      })

    [laid] = Layout.chapters(model)
    assert Enum.map(laid.lanes, & &1.name) |> Enum.take(2) == ["Ana (Member)", "Bo (Member)"]
    [_ana, bo | _] = laid.lanes

    assert [screen] = Enum.filter(laid.nodes, &(&1.slice == "s1-2" and &1.kind == :screen))
    assert %{name: "Desk", repeat: true} = screen
    assert screen.y >= bo.y and screen.y < bo.y + bo.h
  end

  test "edges: command → event, event → view, view → processor, processor → command" do
    [chapter] = Layout.chapters(Datumo.Jobs.Model.__datumo_model__())
    kinds = chapter.edges |> Enum.map(& &1.kind) |> Enum.frequencies()
    assert kinds == %{produces: 3, reads: 2, todo: 2, issues: 2}

    ids = MapSet.new(chapter.nodes, & &1.id)
    for e <- chapter.edges, do: assert(e.from in ids and e.to in ids)
  end

  test "a command's fields come from its schema, with their types and the generated ones" do
    [chapter] = Layout.chapters(Datumo.VerifyTest.Model.__datumo_model__())
    command = Enum.find(chapter.nodes, &(&1.kind == :command))
    assert {"book_id", "string", []} in command.fields

    event = Enum.find(chapter.nodes, &(&1.kind == :event))
    assert {"book_id", "", [:tag]} in event.fields
    assert {"loan_id", "", []} in event.fields
    # a line without values says so
    assert {"no story yet", "", [:note]} in event.fields
  end

  test "an event a view reads from elsewhere is a portal under it" do
    [chapter] = Layout.chapters(Datumo.EntryTest.Model.__datumo_model__())
    portal = Enum.find(chapter.nodes, &(&1.kind == :portal))
    assert portal.name == "BookAdded"
    assert portal.target == nil
    assert [{"from outside the story", "", []}] = portal.fields
    assert Enum.any?(chapter.edges, &(&1.from == portal.id and &1.kind == :reads))
  end

  test "a view frame shows at most 5 rows, then how many more (since 0.7.96)" do
    rows = for n <- 1..7, do: %{book_id: "b#{n}", title: "T#{n}"}

    line = %Datumo.Model.Element{
      fields: [book_id: :string, title: :string],
      story: %{one: false, args: [shelf: "s1"], rows: rows, row: nil, marks: [title: :step]}
    }

    assert %{one: false, args: "shelf = s1", more: 2, rows: shown, cols: cols} =
             Layout.table(line, line)

    assert length(shown) == Layout.max_table_rows()
    assert hd(shown) == ["b1", "T1"]
    assert {"title", [:step]} in cols

    one = %{line | story: %{line.story | one: true, rows: nil, row: nil}}
    assert %{one: true, fields: [{"no record", "", [:note]}]} = Layout.table(one, one)
  end

  test "a frame marks what changed since the view's last frame with the same args (0.7.98)" do
    line = fn rows ->
      %Datumo.Model.Element{
        fields: [book_id: :string, title: :string],
        story: %{one: false, args: nil, rows: rows, row: nil, marks: []}
      }
    end

    before = line.([%{book_id: "b1", title: "A"}, %{book_id: "b2", title: "B"}])

    now =
      line.([
        %{book_id: "b1", title: "A"},
        %{book_id: "b2", title: "B2"},
        %{book_id: "b3", title: "C"}
      ])

    assert %{delta: [:same, :same], removed: 0} = Layout.table(before, before)

    assert %{delta: [:same, :changed, :added], removed: 0} =
             Layout.table(now, now, before.story)

    assert %{delta: [], removed: 2} = Layout.table(line.([]), line.([]), before.story)

    record = fn row ->
      %Datumo.Model.Element{
        fields: [book_id: :string, title: :string],
        story: %{one: true, args: nil, rows: nil, row: row, marks: []}
      }
    end

    a = record.(%{book_id: "b1", title: "A"})
    b = record.(%{book_id: "b1", title: "B"})

    assert %{fields: [{"book_id", "b1", []}, {"title", "B", [:changed]}]} =
             Layout.table(b, b, a.story)
  end

  test "the landing arrow: a state change → its result frame, only when the app lands on the story" do
    model = Datumo.IDE.LayoutTest.Lands.__datumo_model__()
    [off] = Layout.chapters(model)
    refute Enum.any?(off.edges, &(&1.kind == :lands))

    [on] = Layout.chapters(model, nil, lands: true)
    assert [edge] = Enum.filter(on.edges, &(&1.kind == :lands))
    nodes = Map.new(on.nodes, &{&1.id, &1})
    assert nodes[edge.from].kind == :command
    assert %{kind: :view, slice: "s1-3"} = nodes[edge.to]
  end
end
