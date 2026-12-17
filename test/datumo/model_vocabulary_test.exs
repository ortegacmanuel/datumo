defmodule Datumo.ModelVocabularyTest.ReserveBook do
  use Datumo.Command

  embedded_schema do
    field(:book_id, :string)
    field(:format, Ecto.Enum, values: [:paperback, :ebook, :audio])
    field(:pick_up_on, :date)
  end
end

defmodule Datumo.ModelVocabularyTest.PackScenarios do
  use Datumo.Model.Scenarios, slice: "Request thing"

  alias Datumo.TestPack.Events.ThingRequested
  alias Datumo.TestPack.RequestThing

  scenario "A thing asked for twice" do
    given [%ThingRequested{subject_id: "s1"}]
    decide %RequestThing{subject_id: "s1"}
    expect {:error, :already_requested}
  end
end

defmodule Datumo.ModelVocabularyTest.PackModel do
  use Datumo.Model, name: "Words pack"

  vocabulary do
    label(:note, "Note")
    label(:subject_id, "Subject")
    message(:already_requested, "It was asked for already.")
  end

  chapter "Things" do
    state_change "Request thing" do
      command Datumo.TestPack.RequestThing
      decider Datumo.TestPack.RequestDecider
      produces Datumo.TestPack.Events.ThingRequested
      scenarios Datumo.ModelVocabularyTest.PackScenarios
    end
  end
end

defmodule Datumo.ModelVocabularyTest.Pack do
  use Datumo.Pack,
    namespace: "datumo.testpack",
    versions: [{1, Datumo.ModelVocabularyTest.PackModel}]
end

defmodule Datumo.ModelVocabularyTest do
  use ExUnit.Case, async: true

  alias Datumo.{Model, Vocabulary}

  defmodule LendScenarios do
    use Datumo.Model.Scenarios, slice: "Lend book"

    alias Datumo.Lending.{BookAdded, BookLent, LendBook}

    scenario "An added book is lent" do
      given [%BookAdded{book_id: "b1", title: "Dune"}]
      decide %LendBook{loan_id: "l1", book_id: "b1", member_id: "m1"}
      expect {:ok, [%BookLent{loan_id: "l1", book_id: "b1"}]}
    end

    scenario "A book never added can't be lent" do
      decide %LendBook{loan_id: "l1", book_id: "b9", member_id: "m1"}
      expect {:error, :book_not_found}
    end

    scenario "A book lent can't be lent again" do
      given [%BookAdded{book_id: "b1", title: "Dune"}]
      decide %LendBook{loan_id: "l2", book_id: "b1", member_id: "m2"}
      expect {:error, :book_already_lent}
    end
  end

  defp compile(body, top \\ "") do
    name = "Datumo.ModelVocabularyTest.M#{System.unique_integer([:positive])}"

    [{module, _}] =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "Test"

        produced_elsewhere Datumo.Lending.BookAdded

        #{top}

        chapter "Lending" do
          #{body}
        end
      end
      """)

    module
  end

  defp problems(body, top \\ "") do
    assert_raise(CompileError, fn -> compile(body, top) end).description
  end

  defp lend(opts \\ "", inside \\ "") do
    """
    state_change "Lend book" do
      command Datumo.Lending.LendBook#{opts}
      decider Datumo.Lending.Decider
      produces Datumo.Lending.BookLent
      scenarios Datumo.ModelVocabularyTest.LendScenarios
      #{inside}
    end
    """
  end

  @reserve """
  state_change "Reserve book" do
    command Datumo.ModelVocabularyTest.ReserveBook
    decider Datumo.Lending.Decider
    produces Datumo.Lending.BookLent
  end
  """

  @vocabulary """
  vocabulary do
    label :book_id, "Book"
    label :member_id, "Member"
    label :format, "Format", values: [paperback: "Paperback", ebook: "E-book"]
    message :book_not_found, "We don't have that book."
    message :store_unavailable, "Try again in a moment."
  end
  """

  describe "labels" do
    test "the slice's own, then the vocabulary's, then the field's name made readable" do
      model = compile(lend(~s|, labels: [book_id: "Copy"]|), @vocabulary)

      assert Vocabulary.label(model, "Lend book", :book_id) == "Copy"
      assert Vocabulary.label(model, "Lend book", :member_id) == "Member"
      assert Vocabulary.label(model, "Lend book", :loan_id) == "Loan id"
      assert Vocabulary.label(model, "Lend book", "member_id") == "Member"

      assert Vocabulary.label(model, "Lend book", "no_such_field_anywhere_zz") ==
               "No such field anywhere zz"

      assert Vocabulary.label(model, nil, :member_id) == "Member"
    end

    test "an enum field's values, in the Ecto.Enum's order, with their words" do
      model = compile(@reserve, @vocabulary)

      assert Vocabulary.values(model, "Reserve book", :format) == [
               paperback: "Paperback",
               ebook: "E-book",
               audio: "Audio"
             ]

      assert Vocabulary.value(model, "Reserve book", :format, "ebook") == "E-book"
      assert Vocabulary.values(model, "Reserve book", :book_id) == []
    end

    test "a command's own values: over the vocabulary's" do
      body =
        String.replace(
          @reserve,
          "ReserveBook\n",
          ~s|ReserveBook, values: [format: [ebook: "Digital"]]\n|
        )

      model = compile(body, @vocabulary)
      assert Vocabulary.value(model, "Reserve book", :format, :ebook) == "Digital"
      assert Vocabulary.value(model, "Reserve book", :format, :paperback) == "Paperback"
    end

    test "name only the command's fields, and only an enum's values" do
      message = problems(lend(~s|, labels: [due_on: "Due"]|))
      assert message =~ "Datumo.Lending.LendBook: `labels:` names :due_on, not a field"

      message =
        problems(
          String.replace(
            @reserve,
            "ReserveBook\n",
            ~s|ReserveBook, values: [book_id: [x: "X"], format: [kindle: "Kindle"]]\n|
          )
        )

      assert message =~ "`values:` :book_id isn't an enum field (Ecto.Enum)"
      assert message =~ "`values:` :format has no value :kindle"
    end

    test "the vocabulary's words are checked" do
      message =
        problems(lend(), """
        vocabulary do
          label :book_id, "Book"
          label :book_id, "Title"
          label :member_id, :member
          message :late, "Late"
          message :late, "Too late"
        end
        """)

      assert message =~ "vocabulary: label :book_id is said twice"
      assert message =~ "vocabulary: label :member_id is words (a string), not :member"
      assert message =~ "vocabulary: message :late is said twice"
    end
  end

  describe "messages" do
    test "the slice's refusals, then the vocabulary, then Datumo's, then the reason made readable" do
      model =
        compile(lend("", ~s|refusals book_already_lent: "Someone has it."|), @vocabulary)

      assert Vocabulary.message(model, "Lend book", :book_already_lent) == "Someone has it."
      assert Vocabulary.message(model, "Lend book", :book_not_found) == "We don't have that book."

      assert Vocabulary.message(model, "Lend book", :store_unavailable) ==
               "Try again in a moment."

      assert Vocabulary.message(model, "Lend book", :forbidden) ==
               "You aren't allowed to do this."

      assert Vocabulary.message(model, nil, :something_else) == "Something else"

      assert Vocabulary.message?(model, "Lend book", :book_already_lent)
      refute Vocabulary.message?(model, "Lend book", :forbidden)
    end

    test "a slice's refusals name only reasons its scenarios expect" do
      message = problems(lend("", ~s|refusals book_lost: "Lost."|))

      assert message =~
               "Lending / Lend book: `refusals` names :book_lost, which no scenario of the slice " <>
                 "expects (they expect :book_not_found, :book_already_lent)"
    end

    test "a slice's refusals need its scenarios; a view has none" do
      no_scenarios =
        String.replace(
          lend("", ~s|refusals book_lost: "Lost."|),
          "scenarios Datumo.ModelVocabularyTest.LendScenarios",
          ""
        )

      assert problems(no_scenarios) =~ "`refusals` needs the slice's scenarios"

      assert problems("""
             state_view "Loans" do
               read_model Datumo.Lending.Loans
               reads [Datumo.Lending.BookLent]
               refusals nope: "No."
             end
             """) =~ "a state view has no `refusals`"
    end
  end

  describe "as JSON" do
    test "the vocabulary, an element's words and a slice's refusals go there and back" do
      model =
        compile(
          lend(~s|, labels: [book_id: "Copy"]|, ~s|refusals book_already_lent: "Out."|),
          @vocabulary
        ).__datumo_model__()

      map = Model.to_map(model)

      assert map["vocabulary"]["labels"]["book_id"] == "Book"

      assert map["vocabulary"]["values"] == %{
               "format" => %{"paperback" => "Paperback", "ebook" => "E-book"}
             }

      assert map["vocabulary"]["messages"]["book_not_found"] == "We don't have that book."

      [%{"slices" => [slice]}] = map["chapters"]
      assert slice["refusals"] == %{"book_already_lent" => "Out."}
      assert slice["command"]["labels"] == %{"book_id" => "Copy"}

      back = map |> Jason.encode!() |> Jason.decode!() |> Model.from_map()
      assert Model.to_map(back) == map
    end

    test "a model without words writes none" do
      map = Model.to_map(compile(lend()).__datumo_model__())
      refute Map.has_key?(map, "vocabulary")
    end
  end

  describe "the :refusal_messages rule" do
    defp offences(model), do: Datumo.Rules.RefusalMessages.check(%Datumo.Rules{model: model})

    test "passes until the model declares a vocabulary" do
      assert offences(compile(lend())) == []
    end

    test "then holds every refusal a scenario expects to its words" do
      assert [{"Lend book", message}] = offences(compile(lend(), @vocabulary))
      assert message =~ "Lending / Lend book: :book_already_lent has no words"

      assert offences(compile(lend("", ~s|refusals book_already_lent: "Out."|), @vocabulary)) ==
               []
    end
  end

  describe "a pack's words" do
    test "are the pack's defaults; the app's vocabulary says them in its language" do
      app =
        compile("", """
        pack Datumo.ModelVocabularyTest.Pack, version: 1

        vocabulary do
          label :note, "Nota"
          message :already_requested, "Ya se pidió."
        end
        """)

      slice = "datumo.testpack/Request thing"
      assert Vocabulary.label(app, slice, :note) == "Nota"
      assert Vocabulary.label(app, slice, :subject_id) == "Subject"
      assert Vocabulary.message(app, slice, :already_requested) == "Ya se pidió."

      alone = compile("", "pack Datumo.ModelVocabularyTest.Pack, version: 1")
      assert Vocabulary.message(alone, slice, :already_requested) == "It was asked for already."
      assert Vocabulary.message?(alone, slice, :already_requested)
    end
  end

  describe "mix datumo.gen.words's edits" do
    alias Datumo.Gen.Edit

    @source """
    defmodule Shop.Model do
      use Datumo.Model, name: "Shop"

      # The lending chapter.
      chapter "Lending" do
        state_change "Lend book" do
          command Slices.LendBook.LendBook
          decider Slices.LendBook.Decider
        end
      end
    end
    """

    test "a name in any script, as Elixir writes it unquoted" do
      assert Mix.DatumoGen.snake_name?("due_on")
      assert Mix.DatumoGen.snake_name?("direccion_ya_añadida")
      assert Mix.DatumoGen.snake_name?("book_lent?", true)
      refute Mix.DatumoGen.snake_name?("book_lent?")
      refute Mix.DatumoGen.snake_name?("Due")
      refute Mix.DatumoGen.snake_name?("due-on")
      refute Mix.DatumoGen.snake_name?("1st")
      refute Mix.DatumoGen.snake_name?("")

      {:ok, source} =
        Edit.put_vocabulary(@source, ~s|message :direccion_ya_añadida, "Ya tiene dirección."|)

      assert source =~ ~s|message :direccion_ya_añadida, "Ya tiene dirección."|
      assert {:ok, _} = Code.string_to_quoted(source)
    end

    test "a vocabulary block before the first chapter, then words put in it, replaced by name" do
      {:ok, source} = Edit.put_vocabulary(@source, ~s|label :due_on, "Due"|)
      {:ok, source} = Edit.put_vocabulary(source, ~s|message :book_lost, "Lost."|)

      {:ok, source} =
        Edit.put_vocabulary(source, ~s|label :due_on, "Due date", values: [soon: "Soon"]|)

      assert source =~ """
               vocabulary do
                 label :due_on, "Due date", values: [soon: "Soon"]
                 message :book_lost, "Lost."
               end

               # The lending chapter.
               chapter "Lending" do
             """
    end

    test "a slice's refusals: added, then one replaced and another added" do
      {:ok, source} = Edit.put_refusal(@source, "Lend book", :book_lost, "Lost.")
      {:ok, source} = Edit.put_refusal(source, "Lend book", :book_lent, "Out.")
      {:ok, source} = Edit.put_refusal(source, "Lend book", :book_lost, "Gone.")

      assert source =~ ~s|      refusals book_lost: "Gone.", book_lent: "Out."\n    end|
      assert {:error, _} = Edit.put_refusal(@source, "No slice", :x, "X")
    end
  end
end
