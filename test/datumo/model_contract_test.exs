defmodule Datumo.ModelContractTest do
  use ExUnit.Case, async: true

  alias Datumo.Model

  defp compile(body) do
    name = "Datumo.ModelContractTest.M#{System.unique_integer([:positive])}"

    [{module, _}] =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "Test"
        alias Datumo.Lending

        chapter "Lending" do
          #{body}
        end
      end
      """)

    module.__datumo_model__()
  end

  defp problems(body) do
    assert_raise(CompileError, fn -> compile(body) end).description
  end

  @added ~s|event Lending.BookAdded, fields: [book_id: :string, title: :string], tags: [:book_id]|

  @lend """
  state_change "Lend book" do
    command Lending.LendBook
    decider Lending.Decider
    event Lending.BookLent
  end
  """

  describe "an event in a chapter" do
    test "is in the contract, with its fields and tags, and no slice produces it" do
      model = compile(@added <> "\n" <> @lend)

      assert [{"Lending", event}] = Model.contract_events(model)
      assert event.name == "BookAdded"
      assert event.module == Datumo.Lending.BookAdded
      assert event.fields == [book_id: :string, title: :string]
      assert event.tags == ["book"]
      assert [{_, %{name: "Lend book"}}] = Model.slices(model)
    end

    test "can be a type only, brainstormed before its producer is known" do
      model =
        compile(~s|event "BookReserved", fields: [book_id: :string], tags: [:book_id]|)

      assert [{"Lending", %{name: "BookReserved", module: nil, tags: ["book"]} = e}] =
               Model.contract_events(model)

      assert e.fields == [book_id: :string]
    end

    test "is available: a view reads it, by struct or by type" do
      model =
        compile("""
        #{@added}
        event "BookReserved"

        state_view "Loans" do
          read_model Lending.Loans
          reads [Lending.BookAdded, "BookReserved"]
        end
        """)

      assert [{_, %{reads: ["BookAdded", "BookReserved"]}}] = Model.slices(model)
    end

    test "without it, reading the event isn't" do
      assert problems("""
             state_view "Loans" do
               read_model Lending.Loans
               reads [Lending.BookAdded]
             end
             """) =~ "reads BookAdded, which no slice of the model produces"
    end

    test "is checked against its struct" do
      assert problems(~s|event Lending.BookAdded, fields: [book_id: :string]|) =~
               "only in the code: title"

      assert problems(~s|event Lending.BookAdded, tags: [:title]|) =~
               "the tags of Datumo.Lending.BookAdded differ"
    end

    test "is said once, and not also by a slice that produces it" do
      assert problems(@added <> "\n" <> @added) =~ "BookAdded is in the contract twice"

      assert problems("""
             event Lending.BookLent
             #{@lend}
             """) =~ "\"Lend book\" produces it: take it out of the chapter"
    end

    test "isn't also produced elsewhere" do
      name = "Datumo.ModelContractTest.E#{System.unique_integer([:positive])}"

      error =
        assert_raise CompileError, fn ->
          Code.compile_string("""
          defmodule #{name} do
            use Datumo.Model, name: "Test"
            produced_elsewhere ["BookReserved"]

            chapter "Lending" do
              event "BookReserved"
            end
          end
          """)
        end

      assert error.description =~ "it's also `produced_elsewhere` or `retired`"
    end

    test "outside a chapter is an error" do
      assert_raise ArgumentError, ~r/outside a chapter/, fn ->
        Code.compile_string("""
        defmodule Datumo.ModelContractTest.Outside do
          use Datumo.Model, name: "Test"
          event "BookReserved"
        end
        """)
      end
    end
  end

  describe "JSON" do
    test "carries a chapter's events, and back" do
      model = compile(@added <> "\n" <> ~s|event "BookReserved"|)
      map = Model.to_map(model)

      assert [%{"events" => [added, reserved]}] = map["chapters"]
      assert added["name"] == "BookAdded"
      assert added["module"] == "Datumo.Lending.BookAdded"
      assert reserved == %{"name" => "BookReserved"}
      assert map["datumo_model"] == 2

      contract = fn m ->
        for {c, e} <- Model.contract_events(m), do: {c, e.name, e.module, e.fields, e.tags}
      end

      assert contract.(Model.from_map(map)) == contract.(model)
    end

    test "a chapter without events is written as before" do
      assert [chapter] = Model.to_map(compile(@lend))["chapters"]
      refute Map.has_key?(chapter, "events")
    end
  end

  describe "diff" do
    test "compares an event of the contract with the reference's" do
      model = compile(@added <> "\n" <> @lend)

      reference =
        Model.from_map(%{
          "datumo_model" => 2,
          "name" => "Test",
          "chapters" => [
            %{
              "name" => "Lending",
              "slices" => [
                %{
                  "name" => "Lend book",
                  "type" => "state_change",
                  "command" => %{"name" => "LendBook"},
                  "produces" => [%{"name" => "BookLent"}]
                },
                %{
                  "name" => "Add book",
                  "type" => "state_change",
                  "command" => %{"name" => "AddBook"},
                  "produces" => [
                    %{
                      "name" => "BookAdded",
                      "tags" => ["book"],
                      "fields" => [%{"name" => "book_id", "type" => "string"}]
                    }
                  ]
                }
              ]
            }
          ]
        })

      assert {"Add book", "Add book: in the reference, not in the model"} in Model.diff(
               model,
               reference
             )

      assert {"(contract)",
              "BookAdded: fields [book_id: :string, title: :string] in the model, [book_id: :string] in the reference"} in Model.diff(
               model,
               reference
             )
    end
  end
end
