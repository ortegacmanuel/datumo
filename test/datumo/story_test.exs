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
end
