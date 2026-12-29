defmodule Datumo.StoryTest do
  use ExUnit.Case, async: true

  alias Datumo.Model
  alias Datumo.Model.{Line, Story}

  defp compile(body) do
    name = "Datumo.StoryTest.N#{System.unique_integer([:positive])}.Model"

    [{module, _} | _] =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "Test"
        alias Datumo.StoryTest, as: T
        alias Datumo.Lending, as: L
        #{body}
      end
      """)
      |> Enum.filter(fn {m, _} -> function_exported?(m, :__datumo_model__, 0) end)

    module
  end

  defp problems(body), do: assert_raise(CompileError, fn -> compile(body) end).description

  @add """
  state_change "Add book" do
    command T.AddBook, book_id: generated("b1", :id), title: "The Hobbit"
    decider T.AddBookDecider
    event L.BookAdded, book_id: tag("b1"), title: "The Hobbit"
  end
  """

  @lend """
  state_change "Lend book" do
    command L.LendBook, loan_id: "l1", book_id: "b1", member_id: "m1"
    decider L.Decider
    event L.BookLent, loan_id: "l1", book_id: tag("b1"), member_id: tag("m1")
  end
  """

  defp story(extra \\ ""), do: compile(~s|chapter "Lending" do\n#{@add}\n#{@lend}\n#{extra}\nend|)

  describe "a line with values" do
    test "is the shape: fields and types from the values, markers as the options of before" do
      model = story().__datumo_model__()
      [{_, add}, {_, lend}] = Model.slices(model)

      assert add.command.fields == [book_id: :string, title: :string]
      assert add.command.generated == [:book_id]
      assert add.command.optional == []
      assert add.command.story.values == [book_id: "b1", title: "The Hobbit"]
      assert add.command.story.sources == [book_id: :id]
      assert add.command.name == "AddBook"

      [added] = add.produces
      assert added.fields == [book_id: :string, title: :string]
      assert added.tags == ["book"]
      assert added.story.values == [book_id: "b1", title: "The Hobbit"]

      [lent] = lend.produces
      assert lent.tags == ["book", "member"]
    end

    test "its module is checked against it, as `fields:` was" do
      assert problems("""
             chapter "Lending" do
               state_change "Add book" do
                 command T.AddBook, book_id: generated("b1", :id), title: "The Hobbit", pages: 300
                 decider T.AddBookDecider
                 event L.BookAdded, book_id: tag("b1"), title: "The Hobbit"
               end
             end
             """) =~ "only in the model: pages"
    end

    test "a type in the code that isn't the value's is named" do
      assert problems("""
             chapter "Lending" do
               state_change "Add book" do
                 command T.AddBook, book_id: generated("b1", :id), title: 7
                 decider T.AddBookDecider
                 event L.BookAdded, book_id: tag("b1"), title: "The Hobbit"
               end
             end
             """) =~ "title is :integer in the model, :string in the code"
    end

    test "values and `fields:` on one line: never both" do
      assert problems("""
             chapter "Lending" do
               state_change "Add book" do
                 command T.AddBook, fields: [book_id: :string, title: :string], title: "The Hobbit"
                 decider T.AddBookDecider
                 event L.BookAdded
               end
             end
             """) =~ "a line has values or `fields:`, never both"
    end

    test "an old option among values is refused, naming its marker" do
      assert problems("""
             chapter "Lending" do
               state_change "Add book" do
                 command T.AddBook, book_id: generated("b1", :id), title: "The Hobbit"
                 decider T.AddBookDecider
                 event L.BookAdded, book_id: "b1", title: "The Hobbit", tags: [:book_id]
               end
             end
             """) =~ "`tags:` on a line with values"
    end

    test "a marker on the wrong element, and a value with no type" do
      message =
        problems("""
        chapter "Lending" do
          state_change "Add book" do
            command T.AddBook, book_id: tag("b1"), title: nil
            decider T.AddBookDecider
            event L.BookAdded, book_id: tag("b1"), title: "The Hobbit"
          end
        end
        """)

      assert message =~ "book_id: `tag(…)` doesn't go on a command"
      assert message =~ "title: nil has no type: write `typed(nil, :string)`"
    end
  end

  describe "types from values" do
    test "the literal table" do
      assert Line.infer("a") == {:ok, :string}
      assert Line.infer(2) == {:ok, :integer}
      assert Line.infer(2.5) == {:ok, :float}
      assert Line.infer(Decimal.new("9.5")) == {:ok, :decimal}
      assert Line.infer(true) == {:ok, :boolean}
      assert Line.infer(~D[2026-03-05]) == {:ok, :date}
      assert Line.infer(~T[09:00:00]) == {:ok, :time}
      assert Line.infer(~U[2026-03-05 09:00:00Z]) == {:ok, :utc_datetime}
      assert Line.infer(~N[2026-03-05 09:00:00]) == {:ok, :naive_datetime}
      assert Line.infer(%{"room" => "A"}) == {:ok, :map}
      assert Line.infer(["a", "b"]) == {:ok, {:array, :string}}
      assert Line.infer([%{"a" => 1}]) == {:ok, {:array, :map}}
    end

    test "what can't say its type" do
      assert {:error, "nil has no type" <> _} = Line.infer(nil)
      assert {:error, "[] has no element type" <> _} = Line.infer([])
      assert {:error, "its elements aren't of one type" <> _} = Line.infer(["a", 1])
      assert {:error, ":cacao is an atom" <> _} = Line.infer(:cacao)
      assert {:error, "a %URI{} has no field type" <> _} = Line.infer(%URI{})
    end
  end

  describe "the story" do
    test "the given is the event lines above the step" do
      model = story().__datumo_model__()
      assert Story.given(model, "Add book") == []

      assert Story.given(model, "Lend book") == [
               %Datumo.Lending.BookAdded{book_id: "b1", title: "The Hobbit"}
             ]
    end

    test "each step decides its command into exactly its event lines" do
      module = story()
      assert {:ok, [_]} = Story.check(module, "Add book")
      assert {:ok, [%Datumo.Lending.BookLent{loan_id: "l1"}]} = Story.check(module, "Lend book")
    end

    test "a repeat retells a step with its own values, and is checked too" do
      module =
        story("""
        repeats "Lend book", as: "Lent again" do
          command L.LendBook, loan_id: "l2", book_id: "b1", member_id: "m2"
          event L.BookLent, loan_id: "l2", book_id: "b1", member_id: "m2"
        end
        """)

      assert ["Add book", "Lend book", "Lent again"] ==
               Enum.map(Story.checked(module.__datumo_model__()), & &1.title)

      # The book is lent already: the decider refuses, the story says otherwise.
      assert {:error, message} = Story.check(module, "Lent again")
      assert message =~ "story: Lent again (repeats \"Lend book\")"
      assert message =~ "{:error, :book_already_lent}"
    end

    test "a repeat tells another outcome of the slice, where it happens" do
      module =
        compile("""
        chapter "Lending" do
          #{@add}
          state_change "Add another book" do
            command T.AddBook, book_id: generated("b2", :id), title: "Dune"
            decider T.AddBookDecider
            event L.BookAdded, book_id: tag("b2"), title: "Dune"
          end
          state_change "Inspect book" do
            command T.InspectBook, book_id: "b1", damage: typed(nil, :string)
            decider T.InspectBookDecider
            event T.BookShelved, book_id: tag("b1")
          end
          repeats "Inspect book", as: "Inspect book · damaged" do
            command T.InspectBook, book_id: "b2", damage: "torn cover"
            event T.BookSetAside, book_id: tag("b2"), why: "torn cover"
          end
        end
        """)

      model = module.__datumo_model__()
      {_, inspect} = Enum.find(Model.slices(model), fn {_, s} -> s.name == "Inspect book" end)

      # Both outcomes are the slice's; the second is told by the repeat.
      assert [%{name: "BookShelved", outcome_of: nil}, set_aside] = inspect.produces
      assert set_aside.name == "BookSetAside"
      assert set_aside.outcome_of == "Inspect book · damaged"
      assert set_aside.tags == ["book"]

      steps = Map.new(Story.steps(model), &{&1.title, &1})
      assert Enum.map(steps["Inspect book"].events, & &1.name) == ["BookShelved"]
      assert Enum.map(steps["Inspect book · damaged"].events, & &1.name) == ["BookSetAside"]

      assert {:ok, [%Datumo.StoryTest.BookShelved{book_id: "b1"}]} =
               Story.check(module, "Inspect book")

      assert {:ok, [%Datumo.StoryTest.BookSetAside{why: "torn cover"}]} =
               Story.check(module, "Inspect book · damaged")

      # The JSON model keeps who tells it.
      back = model |> Model.to_map() |> Jason.encode!() |> Jason.decode!() |> Model.from_map()
      {_, again} = Enum.find(Model.slices(back), fn {_, s} -> s.name == "Inspect book" end)
      assert Enum.map(again.produces, & &1.outcome_of) == [nil, "Inspect book · damaged"]
    end

    test "a repeat's line says values only, every field, of the original's types" do
      message =
        problems("""
        chapter "Lending" do
          #{@add}
          #{@lend}
          repeats "Lend book", as: "Lent again" do
            command L.LendBook, loan_id: tag("l2"), book_id: "b1", member_id: "m2"
            event L.BookLent, loan_id: "l2", book_id: 3
          end
        end
        """)

      assert message =~ "a repeat's line has values only"
      assert message =~ "field member_id has no value"
      assert message =~ ~s|field book_id (string) is 3, which isn't one|
    end
  end

  describe "the rules" do
    test ":stories names the state changes without values" do
      module =
        compile("""
        chapter "Lending" do
          #{@add}
          state_change "Lend book" do
            command L.LendBook
            decider L.Decider
            event L.BookLent
          end
        end
        """)

      assert [{"Lend book", _}] = Datumo.Rules.Stories.check(%Datumo.Rules{model: module})
      assert Datumo.Rules.Stories.check(%Datumo.Rules{model: story()}) == []
    end

    test ":carry names an event value that isn't the command's" do
      module =
        compile("""
        chapter "Lending" do
          state_change "Add book" do
            command T.AddBook, book_id: generated("b1", :id), title: "The Hobbit"
            decider T.AddBookDecider
            event L.BookAdded, book_id: tag("b1"), title: "the hobbit"
          end
        end
        """)

      assert [{"Add book", message}] = Datumo.Rules.Carry.check(%Datumo.Rules{model: module})
      assert message =~ ~s|BookAdded.title is "the hobbit", the command's "The Hobbit"|
      assert Datumo.Rules.Carry.check(%Datumo.Rules{model: story()}) == []
    end

    test ":example_types and :example_emails read the lines too" do
      module =
        compile("""
        chapter "Lending" do
          state_change "Add book" do
            command T.AddBook, book_id: generated("b1", :id), title: "2026-03-05"
            decider T.AddBookDecider
            event L.BookAdded, book_id: tag("b1"), title: "ana@gmail.com"
          end
        end
        """)

      assert [{"Add book", types}] = Datumo.Rules.ExampleTypes.check(%Datumo.Rules{model: module})
      assert types =~ "a string that looks like a date"

      assert [{"Add book", emails}] =
               Datumo.Rules.ExampleEmails.check(%Datumo.Rules{model: module})

      assert emails =~ "@gmail.com"
    end
  end

  describe "views and automations (since 0.7.94)" do
    @shelf """
    state_view "Shelf" do
      reads L.BookAdded
      read_model T.Shelf,
        rows: [[book_id: "b1", title: "The Hobbit", lent: derived(false), next_step: step("Lend book")]]
    end
    """

    @to_lend """
    state_view "To lend" do
      reads L.BookAdded
      read_model T.ToLend, rows: [[book_id: "b1"]]
    end
    """

    @lend_auto """
    automation "Lend book" do
      processor T.Lender, name: "Lender"
      todo "To lend", row: [book_id: "b1"]
      command L.LendBook, loan_id: "l-b1", book_id: "b1", member_id: "m1"
      decider L.Decider
      event L.BookLent, loan_id: "l-b1", book_id: tag("b1"), member_id: tag("m1")
    end
    """

    @after_lend """
    repeats "To lend", as: "Nothing to lend" do
      reads L.BookLent
      read_model T.ToLend, rows: []
    end

    repeats "Shelf", as: "Lent" do
      reads L.BookLent
      read_model T.Shelf, rows: [[book_id: "b1", title: "The Hobbit", lent: true, next_step: nil]]
    end
    """

    defp library(body \\ nil),
      do:
        compile(
          ~s|chapter "Lending" do\n#{body || @add <> @shelf <> @to_lend <> @lend_auto <> @after_lend}\nend|
        )

    test "an automation's repeat says its to-do row, and is checked like the original" do
      body =
        @add <>
          """
          state_change "Add another book" do
            command T.AddBook, book_id: generated("b2", :id), title: "Dune"
            decider T.AddBookDecider
            event L.BookAdded, book_id: tag("b2"), title: "Dune"
          end
          state_view "To lend" do
            reads L.BookAdded
            read_model T.ToLend
          end
          """ <>
          @lend_auto <>
          """
          repeats "Lend book", as: "Lend the second" do
            todo "To lend", row: [book_id: "b2"]
            command L.LendBook, loan_id: "l-b2", book_id: "b2", member_id: "m1"
            event L.BookLent, loan_id: "l-b2", book_id: "b2", member_id: "m1"
          end
          """

      module = library(body)
      model = module.__datumo_model__()
      second = Enum.find(Story.steps(model), &(&1.title == "Lend the second"))
      assert second.todo_row == %{book_id: "b2"}

      assert "Lend the second" in Enum.map(Story.checked(model), & &1.title)

      assert {:ok, [%Datumo.Lending.BookLent{loan_id: "l-b2"}]} =
               Story.check(module, "Lend the second")

      # A row the view doesn't show at that step fails the story.
      wrong = library(String.replace(body, ~s|row: [book_id: "b2"]|, ~s|row: [book_id: "b9"]|))
      assert {:error, message} = Story.check(wrong, "Lend the second")
      assert message =~ "doesn't show the row it works"

      # Another view's name is not the original's to-do: refused.
      message =
        problems(
          ~s|chapter "Lending" do\n| <>
            String.replace(
              body,
              ~s|todo "To lend", row: [book_id: "b2"]|,
              ~s|todo "Shelf", row: [book_id: "b2"]|
            ) <>
            "\nend"
        )

      assert message =~ "`todo` in a repeat"
    end

    test "the rows are the shape; the view's reads are the union of its steps'" do
      model = library().__datumo_model__()

      slice = fn name ->
        model |> Model.slices() |> Enum.find_value(fn {_, s} -> s.name == name && s end)
      end

      shelf = slice.("Shelf")

      assert shelf.reads == ["BookAdded", "BookLent"]
      assert shelf.story == %{reads: ["BookAdded"]}
      assert shelf.read_model.returns == :list
      assert shelf.read_model.next_step == :next_step

      assert shelf.read_model.fields == [
               book_id: :string,
               title: :string,
               lent: :boolean,
               next_step: :string
             ]

      # A view whose own line shows no row takes its shape from the first that does.
      assert slice.("To lend").read_model.fields == [book_id: :string]
    end

    test "each view step shows its rows, each automation works its to-do row" do
      module = library()

      assert ["Add book", "Shelf", "To lend", "Lend book", "Nothing to lend", "Lent"] ==
               Enum.map(Story.checked(module.__datumo_model__()), & &1.title)

      for step <- ["Shelf", "To lend", "Lend book", "Nothing to lend", "Lent"],
          do: assert({:ok, _} = Story.check(module, step))
    end

    test "the model's JSON carries every line's story, repeats' included (since 0.7.96)" do
      model = library().__datumo_model__()
      map = model |> Model.to_map() |> Jason.encode!() |> Jason.decode!()
      slices = Enum.flat_map(map["chapters"], & &1["slices"])
      find = fn name -> Enum.find(slices, &(&1["name"] == name)) end

      assert find.("Add book")["command"]["story"] == %{
               "values" => [["book_id", "b1"], ["title", "The Hobbit"]],
               "sources" => [["book_id", "id"]]
             }

      assert find.("Shelf")["read_model"]["story"]["marks"] == [
               ["lent", "derived"],
               ["next_step", "step"]
             ]

      assert find.("Lend book")["todo_row"] == %{"book_id" => "b1"}
      assert find.("Lent")["step_reads"] == ["BookLent"]
      assert [%{"lent" => true}] = find.("Lent")["read_model"]["story"]["rows"]

      back = map |> Model.from_map() |> Model.to_map() |> Jason.encode!() |> Jason.decode!()
      assert back == map
    end

    test "the IDE draws the story: values, frames, a read arrow per step (since 0.7.96)" do
      model = library().__datumo_model__()
      report = Datumo.Verify.run(model)

      assert Enum.all?(report.stories, fn {_, outcome} -> outcome == :pass end)
      assert %{steps_passed: 6, steps_failed: 0} = Datumo.Verify.summary(report)

      [chapter] = Datumo.IDE.Layout.chapters(model, report)
      node = fn kind, name -> Enum.find(chapter.nodes, &(&1.kind == kind and &1.name == name)) end

      add = node.(:command, "AddBook")
      assert {"book_id", "b1", [{:generated, :id}]} in add.fields
      assert {"title", "The Hobbit", []} in add.fields

      [shelf | _] = Enum.filter(chapter.nodes, &(&1.kind == :view and &1.slice == "s1-2"))

      assert %{one: false, more: 0, rows: [["b1", "The Hobbit", "false", "Lend book"]]} =
               shelf.table

      # each step's arrow: the events it reads, from above it; none forward
      kinds = Enum.map(chapter.edges, & &1.kind)
      refute :forward in kinds

      lent =
        Enum.find(
          chapter.nodes,
          &(&1.kind == :view and &1[:repeat] == true and &1.slice == "s1-6")
        )

      assert [%{kind: :reads}] = Enum.filter(chapter.edges, &(&1.to == lent.id))
      refute Enum.any?(chapter.nodes, &(&1.kind == :computed))

      html = IO.iodata_to_binary(Datumo.IDE.Page.render(model, report, "now"))
      assert html =~ "✓ Valid · 6 steps"
      assert html =~ ~s(data-retells="Shelf")
    end

    test "a failing step is red, its computed result beside the written one (since 0.7.96)" do
      model =
        library(
          @add <>
            @shelf <>
            @to_lend <> @lend_auto <> String.replace(@after_lend, "lent: true", "lent: false")
        ).__datumo_model__()

      report = Datumo.Verify.run(model)
      assert {:fail, message, [%{lent: true}]} = report.stories["Lent"]
      assert message =~ "the view isn't the step's rows"
      refute Datumo.Verify.ok?(report)
      assert Datumo.Verify.slice_status(report, "Lent") == :fail

      [chapter] = Datumo.IDE.Layout.chapters(model, report)
      assert [computed] = Enum.filter(chapter.nodes, &(&1.kind == :computed))
      assert computed.fields == [{"b1 · The Hobbit · true · nil", "", []}]
      assert Enum.any?(chapter.nodes, &(&1[:failed] == true and &1.slice == computed.slice))

      html = IO.iodata_to_binary(Datumo.IDE.Page.render(model, report, "now"))
      assert html =~ "failed"
      assert html =~ "✗ 1 step(s)"

      # the verify page lists it, linked to its step; the card says why
      assert html =~ "5 step(s) do what their lines say, 1 don't."
      assert html =~ ~s(<a href="#c1-s6">Lent</a>)
      assert html =~ "Its story fails: the code doesn't do what its lines say."
    end

    test "a step that reads an event told only later gets a red arrow (since 0.7.96)" do
      shelf = String.replace(@shelf, "reads L.BookAdded", "reads [L.BookAdded, L.BookLent]")

      model = library(@add <> shelf <> @to_lend <> @lend_auto <> @after_lend).__datumo_model__()

      [chapter] = Datumo.IDE.Layout.chapters(model, nil)
      shelf_view = Enum.find(chapter.nodes, &(&1.kind == :view and &1.slice == "s1-2"))
      assert [%{to: to}] = Enum.filter(chapter.edges, &(&1.kind == :forward))
      assert to == shelf_view.id
    end

    test "the inspector card shows each line: value, type, markers (since 0.7.96)" do
      model = library().__datumo_model__()
      [chapter] = model.chapters
      [add | _] = chapter.slices
      card = IO.iodata_to_binary(Datumo.Model.Diagram.card(1, 1, add, chapter.name, %{}, nil))

      assert card =~ "<td>book_id</td><td>b1</td>"
      assert card =~ "generated (a new id)"
      assert card =~ "<h3>event BookAdded"
      assert card =~ "tag"

      shelf = Enum.at(chapter.slices, 1)
      card = IO.iodata_to_binary(Datumo.Model.Diagram.card(1, 2, shelf, chapter.name, %{}, nil))
      assert card =~ "<h3>read model"
      assert card =~ "(derived)"
      assert card =~ "(next step)"
      assert card =~ "<td>The Hobbit</td>"
    end

    test "a view step whose rows aren't what the view shows fails" do
      module =
        library(
          @add <>
            @shelf <>
            @to_lend <> @lend_auto <> String.replace(@after_lend, "lent: true", "lent: false")
        )

      assert {:error, message} = Story.check(module, "Lent")
      assert message =~ "the view isn't the step's rows"
    end

    test "an automation's to-do row must be one its view shows, and work/1 must make the command line" do
      module =
        library(
          @add <>
            @shelf <>
            @to_lend <>
            String.replace(@lend_auto, ~s|row: [book_id: "b1"]|, ~s|row: [book_id: "b2"]|)
        )

      assert {:error, message} = Story.check(module, "Lend book")
      assert message =~ ~s|its to-do view "To lend" doesn't show the row it works|

      module =
        library(
          (@add <>
             @shelf <>
             @to_lend <>
             String.replace(
               @lend_auto,
               ~s|member_id: "m1", decider|,
               ~s|member_id: "m2", decider|
             ))
          |> String.replace(~s|member_id: "m1"\n|, ~s|member_id: "m2"\n|)
        )

      assert {:error, message} = Story.check(module, "Lend book")
      assert message =~ "work/1 doesn't turn the to-do row into the command line"
    end

    test "markers go on the first line that shows a row; rows fit the shape; steps are slices" do
      message =
        problems(
          ~s|chapter "Lending" do\n| <>
            @add <>
            @shelf <>
            @to_lend <>
            @lend_auto <>
            """
            repeats "Shelf", as: "Lent" do
              reads L.BookLent
              read_model T.Shelf, rows: [[book_id: "b1", title: 7, lent: derived(true), next_step: nil, pages: 3]]
            end
            end
            """
        )

      assert message =~ "markers go on the first line that shows a row of the view (\"Shelf\")"
      assert message =~ "field title (string) is 7, which isn't one"
      assert message =~ "field pages isn't one of the view's"

      assert problems(
               ~s|chapter "Lending" do\n| <>
                 @add <>
                 String.replace(@shelf, ~s|step("Lend book")|, ~s|step("Lend it")|) <> "end"
             ) =~
               ~s|next_step: step("Lend it") isn't a slice of the model|
    end

    test "a repeat of a view says that view's read model, rows and args only" do
      assert problems(
               ~s|chapter "Lending" do\n| <>
                 @add <>
                 @shelf <>
                 """
                 repeats "Shelf", as: "Again" do
                   read_model T.ToLend, rows: []
                 end
                 end
                 """
             ) =~ "Datumo.StoryTest.ToLend isn't the read model of the view it repeats"
    end

    test "the rules: stories, carry on rows, left-only, reads once, view reads" do
      rules = & &1.check(%Datumo.Rules{model: library(&2)})

      assert rules.(Datumo.Rules.LeftOnly, nil) == []
      assert rules.(Datumo.Rules.ReadsOnce, nil) == []
      assert rules.(Datumo.Rules.ViewReads, nil) == []
      assert rules.(Datumo.Rules.Carry, nil) == []
      assert rules.(Datumo.Rules.Stories, nil) == []

      forward = String.replace(@shelf, "reads L.BookAdded", "reads [L.BookAdded, L.BookLent]")

      assert [{"Shelf", left}] =
               rules.(
                 Datumo.Rules.LeftOnly,
                 @add <> forward <> @to_lend <> @lend_auto <> @after_lend
               )

      assert left =~ "reads BookLent, which no step above it produces"

      assert [{"Lent", once}] =
               rules.(
                 Datumo.Rules.ReadsOnce,
                 @add <> forward <> @to_lend <> @lend_auto <> @after_lend
               )

      assert once =~ "reads BookLent again"

      unread =
        String.replace(
          @after_lend,
          ~s|reads L.BookLent\n  read_model T.Shelf|,
          ~s|read_model T.Shelf|
        )

      unread =
        String.replace(
          unread,
          "repeats \"Shelf\", as: \"Lent\" do\n  reads L.BookLent\n",
          "repeats \"Shelf\", as: \"Lent\" do\n"
        )

      assert [{"Shelf", selects}] =
               rules.(Datumo.Rules.ViewReads, @add <> @shelf <> @to_lend <> @lend_auto <> unread)

      assert selects =~ "its query selects BookLent, which no step of it reads"

      plain = String.replace(@shelf, "lent: derived(false)", "lent: false")

      carried = rules.(Datumo.Rules.Carry, @add <> plain <> @to_lend <> @lend_auto <> @after_lend)
      assert {"Shelf", carry} = List.keyfind(carried, "Shelf", 0)
      assert carry =~ "Shelf.lent: is false, and no event line above it"

      untold = String.replace(@to_lend, ~s|, rows: [[book_id: "b1"]]|, "")

      assert {"To lend", _} =
               List.keyfind(
                 rules.(Datumo.Rules.Stories, @add <> @shelf <> untold <> @lend_auto),
                 "To lend",
                 0
               )
    end
  end
end
