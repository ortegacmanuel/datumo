defmodule Datumo.IDE.OverviewTest do
  use ExUnit.Case, async: true

  alias Datumo.IDE.{Overview, Page}

  # "Early desk" reads what "Lending" tells later: a read of what hasn't
  # happened yet, which only a pending left-only allows. "Desk" reads it
  # after.
  defp model do
    name = "Datumo.IDE.OverviewTest.M#{System.unique_integer([:positive])}"

    [{module, _}] =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "Overview"
        alias Datumo.Lending

        actors do
          actor :member, "Member"
        end

        chapter "Early desk" do
          state_view "Early loans" do
            read_model Lending.Loans
            reads [Lending.BookLent]
            access :member
          end
        end

        chapter "Lending" do
          state_change "Lend" do
            command Lending.LendBook
            decider Lending.Decider
            produces Lending.BookLent
            access :member
          end

          state_view "Loans" do
            read_model Lending.Loans
            reads [Lending.BookLent]
          end

          repeats "Loans", as: "Loans again"
        end

        chapter "Desk" do
          state_view "Desk loans" do
            read_model Lending.Loans
            reads [Lending.BookLent]
            access :member
            screen "Desk"
          end
        end
      end
      """)

    module.__datumo_model__()
  end

  test "a card per chapter in order, a numbered column per step" do
    ov = Overview.layout(model())

    assert Enum.map(ov.chapters, &{&1.n, &1.name}) == [
             {1, "Early desk"},
             {2, "Lending"},
             {3, "Desk"}
           ]

    assert %{state_change: 1, state_view: 1, repeat: 1, automation: 0} =
             Enum.at(ov.chapters, 1).counts

    assert Enum.map(ov.steps, &{&1.no, &1.name}) == [
             {"1.1", "Early loans"},
             {"2.1", "Lend"},
             {"2.2", "Loans"},
             {"2.3", "Loans again"},
             {"3.1", "Desk loans"}
           ]

    lend = Enum.find(ov.steps, &(&1.name == "Lend"))
    assert lend.flow == {:command, "LendBook"} and lend.sub == "Lend"
    assert lend.top == {:no_screen, "Lend"}
    assert lend.events == ["BookLent"]
    again = Enum.find(ov.steps, &(&1.name == "Loans again"))
    assert again.repeat and again.kind == :state_view
    assert again.flow == {:view, "Loans"} and again.sub == "Loans again" and again.top == nil
    desk = Enum.find(ov.steps, &(&1.name == "Desk loans"))

    assert desk.top == {:screen, "Desk"} and desk.flow == {:view, "Desk loans"} and
             desk.sub == nil

    xs = Enum.map(ov.steps, & &1.x)
    assert xs == Enum.sort(xs)
  end

  test "zoomed out: every step's events, one after the other, the step as wide as they need" do
    m = model()

    long =
      put_in(m.chapters, [
        %{hd(m.chapters) | slices: []},
        %{
          Enum.at(m.chapters, 1)
          | slices: [
              %Datumo.Model.Slice{
                type: :state_change,
                name: "Lend",
                produces: [
                  %Datumo.Model.Element{name: "BookLentToAMemberOfTheLibrary"},
                  %Datumo.Model.Element{name: "LoanOpened"}
                ]
              },
              %Datumo.Model.Slice{type: :state_view, name: "Loans"}
            ]
        }
      ])

    ov = Overview.layout(long)
    [lend, loans] = ov.steps
    [first, second] = lend.event_xs
    assert lend.x < first and first < second
    assert loans.x >= second + String.length("LoanOpened") * 20
    assert lend.w > Overview.col() and loans.w == Overview.col()

    html = Page.render(m, nil, "stamp")
    assert html =~ ~r{class="ov-big-event"><rect [^>]*/><text [^>]*>BookLent<}
    refute html =~ "ov-big-count"
  end

  test "Event Modeling's lanes: screens per actor, commands and views in the middle, events" do
    ov = Overview.layout(model())
    assert Enum.map(ov.lanes, & &1.name) == ["Member", "Commands, views", "Overview"]
    [member, flow, _] = ov.lanes

    desk = Enum.find(ov.steps, &(&1.name == "Desk loans"))
    assert desk.lane_y == member.y and desk.flow_y == flow.y

    # nobody sees it: nothing in an actor's lane
    loans = Enum.find(ov.steps, &(&1.name == "Loans"))
    assert loans.top == nil and loans.lane_y == nil and loans.flow_y == flow.y

    html = Page.render(model(), nil, "stamp")
    assert html =~ ~s(<g class="ov-step ov-top k-screen" data-slice="s3-1")
    assert html =~ "▭ Desk"
    assert html =~ ~s(<g class="ov-step k-command st-none" data-slice="s2-1")

    assert html =~
             ~r{<g class="ov-step k-event" data-slice="s2-1"[^>]*><rect [^>]*/><text [^>]*>BookLent<}
  end

  test "arrows inside a chapter: screen to command, command to events, event to its readers" do
    ov = Overview.layout(model())
    desk = Enum.find(ov.steps, &(&1.name == "Desk loans"))
    lend = Enum.find(ov.steps, &(&1.name == "Lend"))
    loans = Enum.find(ov.steps, &(&1.name == "Loans"))

    kinds = fn id -> for a <- ov.arrows, a.to == id, do: a.kind end

    # Lend names no screen but someone sees it: its chip sends the command
    assert :sends in kinds.(lend.id) and :tells in kinds.(lend.id)

    # Loans reads BookLent, told by Lend before it in the same chapter
    assert [%{from: from, event: "BookLent"}] =
             Enum.filter(ov.arrows, &(&1.kind == :feeds and &1.to == loans.id))

    assert from == lend.id

    # a view feeds its screen
    assert :shows in kinds.(desk.id)

    html = Page.render(model(), nil, "stamp")
    assert html =~ ~s(class="ov-arrow k-feeds" data-from="#{lend.id}" data-to="#{loans.id}")
  end

  test "a processor's arrow comes from the to-do view it works from" do
    ov = Overview.layout(Datumo.Jobs.Model.__datumo_model__())
    view = Enum.find(ov.steps, &(&1.name == "Jobs to do"))

    for name <- ["Do job", "Do job by hand"] do
      auto = Enum.find(ov.steps, &(&1.name == name))
      assert auto.top == {:automation, if(name == "Do job", do: "Worker", else: "Hand")}

      assert [%{from: from, y2: y2}] =
               Enum.filter(ov.arrows, &(&1.kind == :works and &1.to == auto.id))

      assert from == view.id and y2 > auto.lane_y and y2 < auto.lane_y + Overview.chip_h() + 8
    end
  end

  test "a lane per person (since 0.7.105), then the role's for steps that name no one" do
    m = model()

    m = %{
      m
      | actors: [%Datumo.Model.Actor{name: :member, label: "Member", people: ["Ana", "Bo"]}],
        chapters:
          Enum.map(m.chapters, fn c ->
            %{
              c
              | slices:
                  Enum.map(c.slices, fn
                    %{name: "Lend"} = s -> %{s | by: ["Ana"]}
                    %{name: "Desk loans"} = s -> %{s | by: ["Ana", "Bo"]}
                    s -> s
                  end)
            }
          end)
    }

    ov = Overview.layout(m)

    assert Enum.map(ov.lanes, & &1.name) == [
             "Ana (Member)",
             "Bo (Member)",
             "Member",
             "Commands, views",
             "Overview"
           ]

    [ana, bo, member | _] = ov.lanes

    lend = Enum.find(ov.steps, &(&1.name == "Lend"))
    assert lend.lane_ys == [ana.y]
    desk = Enum.find(ov.steps, &(&1.name == "Desk loans"))
    assert desk.lane_ys == [ana.y, bo.y]
    early = Enum.find(ov.steps, &(&1.name == "Early loans"))
    assert early.lane_ys == [member.y]

    # the shared view's screen shows in both lanes, an arrow to each
    assert 2 == Enum.count(ov.arrows, &(&1.kind == :shows and &1.to == desk.id))
  end

  test "one link per chapter pair, counted; a link back is a read of a later chapter" do
    ov = Overview.layout(model())

    assert [back, ahead] = ov.links
    assert {back.from, back.to, back.count, back.back} == {2, 1, 1, true}
    assert {ahead.from, ahead.to, ahead.count, ahead.back} == {2, 3, 1, false}

    assert [%{no: "3.1", step: "Desk loans", event: "BookLent", told_by: "2.1 Lend"}] =
             ahead.reads
  end

  test "the page: the overview's canvas, its links' panels, numbers in the tree" do
    html = Page.render(model(), nil, "stamp")

    assert html =~ ~s(<svg class="chapter ov" data-chapter="o")
    assert html =~ ~s(<g class="ov-link back" data-link="2-1">)
    assert html =~ ~s(<template id="link-2-3">)
    assert html =~ ~s(<a href="#c3-s1">3.1 Desk loans</a> reads <code>BookLent</code>)
    assert html =~ ~s(<li class="ch ov-row" data-chapter="o">)
    assert html =~ ~s(<span class="no">2.3</span>Loans again)
    assert html =~ ~s("no":"2.1")
  end

  # How a step can refuse (since 0.7.108): Adam Dymitruk's error cards.
  defp refusing_model do
    name = "Datumo.IDE.OverviewTest.R#{System.unique_integer([:positive])}"

    modules =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "Refusals"
        alias Datumo.Lending

        actors do
          actor :member, "Member"
        end

        chapter "Lending" do
          state_change "Lend" do
            command Lending.LendBook
            decider Lending.Decider
            produces Lending.BookLent
            access :member

            scenarios do
              scenario "Lent already" do
                given [%Lending.BookLent{loan_id: "l0", book_id: "b1", member_id: "m0"}]
                decide %Lending.LendBook{loan_id: "l1", book_id: "b1", member_id: "m1"}

                expect {:error, :book_already_lent},
                  says: "Someone has this book already.",
                  because: "a BookLent for it, not returned"
              end

              scenario "Lent already, to another" do
                given [%Lending.BookLent{loan_id: "l0", book_id: "b1", member_id: "m0"}]
                decide %Lending.LendBook{loan_id: "l2", book_id: "b1", member_id: "m2"}
                expect {:error, :book_already_lent}, says: "Someone has this book already."
              end

              scenario "Lends" do
                decide %Lending.LendBook{loan_id: "l1", book_id: "b1", member_id: "m1"}
                expect {:ok, [%Lending.BookLent{}]}
              end
            end
          end

          repeats "Lend", as: "Lend again"
        end
      end
      """)

    {module, _} = List.keyfind(modules, Module.concat([name]), 0)
    module.__datumo_model__()
  end

  test "a step's refusals: a red chip per reason under its events, words and why on hover" do
    model = refusing_model()
    ov = Overview.layout(model)
    [lend, again] = ov.steps

    assert lend.refusals == [
             {"book_already_lent", "Someone has this book already.",
              "a BookLent for it, not returned"}
           ]

    # on the step, not its repeat
    assert again.refusals == []

    html = Page.render(model, nil, "stamp")
    assert html =~ ~s(<g class="ov-step k-refusal" data-slice="s1-1")
    assert html =~ "✕ book_already_lent"

    assert html =~
             ":book_already_lent\nsays: Someone has this book already.\nbecause: a BookLent for it, not returned"

    # the chapter page: a node beside its events
    [chapter] = Datumo.IDE.Layout.chapters(model)
    [refusal] = Enum.filter(chapter.nodes, &(&1.kind == :refusal))
    [event | _] = Enum.filter(chapter.nodes, &(&1.kind == :event and &1.slice == refusal.slice))
    assert refusal.name == "book_already_lent"
    assert refusal.x == event.x and refusal.y > event.y

    assert refusal.hint ==
             "says: Someone has this book already.\nbecause: a BookLent for it, not returned"

    assert html =~ "✕ book_already_lent</text>"
  end
end
