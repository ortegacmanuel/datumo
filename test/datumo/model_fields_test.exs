defmodule Datumo.ModelFieldsTest do
  use ExUnit.Case, async: true

  alias Datumo.Model

  defp compile(body) do
    name = "Datumo.ModelFieldsTest.M#{System.unique_integer([:positive])}"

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

  defp lend(command_opts, event_opts \\ "") do
    """
    state_change "Lend book" do
      command Lending.LendBook#{command_opts}
      decider Lending.Decider
      event Lending.BookLent#{event_opts}
    end
    """
  end

  @command ~s|, fields: [loan_id: :string, book_id: :string, member_id: :string]|
  @event ~s|, fields: [loan_id: :string, book_id: :string, member_id: :string], tags: [:book_id, :member_id]|

  defp slice(model), do: model |> Model.slices() |> hd() |> elem(1)

  describe "declared fields" do
    test "are kept on the command and the event, in order, with the event's tags" do
      s = slice(compile(lend(@command, @event)))

      assert s.command.fields == [loan_id: :string, book_id: :string, member_id: :string]
      assert [%{name: "BookLent", tags: ["book", "member"]} = event] = s.produces
      assert event.fields == [loan_id: :string, book_id: :string, member_id: :string]
    end

    test "are optional: none declared is nil, as before" do
      s = slice(compile(lend("")))
      assert s.command.fields == nil
      assert [%{fields: nil}] = s.produces
    end

    test "`event` adds to `produces`" do
      model =
        compile("""
        state_change "Lend book" do
          command Lending.LendBook
          decider Lending.Decider
          produces Lending.BookAdded
          event Lending.BookLent
        end
        """)

      assert Enum.map(slice(model).produces, & &1.name) == ["BookAdded", "BookLent"]
    end
  end

  describe "the code follows the model" do
    test "a command field only in the model, or only in the code" do
      message =
        problems(lend(~s|, fields: [loan_id: :string, book_id: :string, due_on: :date]|))

      assert message =~
               "Lending / Lend book: the fields of Datumo.Lending.LendBook differ from the model's: " <>
                 "only in the model: due_on; only in the code: member_id"
    end

    test "a command field's type" do
      message =
        problems(lend(~s|, fields: [loan_id: :string, book_id: :integer, member_id: :string]|))

      assert message =~ "book_id is :integer in the model, :string in the code"
    end

    test "an event's field names (a struct has no types)" do
      message = problems(lend("", ~s|, fields: [loan_id: :integer, book_id: :string]|))

      assert message =~
               "the fields of Datumo.Lending.BookLent differ from the model's: only in the code: member_id"

      refute message =~ "loan_id is"
    end

    test "an event's tags" do
      message = problems(lend("", ~s|, tags: [:book_id]|))

      assert message =~
               "the tags of Datumo.Lending.BookLent differ from the model's: " <>
                 "[:book_id] in the model, [:book_id, :member_id] in the code"
    end
  end

  describe "what the model says is checked" do
    test "a type that isn't one of the model's" do
      assert problems(lend(~s|, fields: [loan_id: :uuid, book_id: :string, member_id: :string]|)) =~
               "Datumo.Lending.LendBook: field loan_id has the type :uuid"
    end

    test "fields that aren't a keyword list" do
      assert problems(lend(~s|, fields: [:loan_id]|)) =~
               "`fields:` is a keyword list (name: type), not [:loan_id]"
    end

    test "a field declared twice" do
      assert problems(
               lend(
                 ~s|, fields: [loan_id: :string, loan_id: :string, book_id: :string, member_id: :string]|
               )
             ) =~ "field loan_id is declared twice"
    end

    test "a key that's no option of the line is a value (since 0.7.92): a field" do
      assert problems(lend("", ~s|, name: "Book Lent"|)) =~
               "the fields of Datumo.Lending.BookLent differ from the model's: only in the model: name"
    end

    test "tags that aren't fields" do
      assert problems(lend("", ~s|, tags: ["book"]|)) =~ "`tags:` is a list of fields"
    end
  end

  describe "a command's generated and optional fields" do
    test "are [] when the command declares fields and says none" do
      s = slice(compile(lend(@command)))
      assert s.command.generated == []
      assert s.command.optional == []
      assert slice(compile(lend(""))).command.generated == nil
    end

    test "name fields of the command" do
      assert problems(lend(@command <> ", generated: [:nope]")) =~
               "`generated:` names :nope, not a field"

      assert problems(lend(@command <> ", optional: :loan_id")) =~
               "`optional:` is a list of field names"

      assert problems(lend(", generated: [:loan_id]")) =~
               "`generated:` needs the command's `fields:`"
    end

    test "are the code's: `use Datumo.Command, generated: …, optional: …`" do
      message = problems(lend(@command <> ", generated: [:loan_id], optional: [:member_id]"))

      assert message =~
               "the generated fields of Datumo.Lending.LendBook differ from the model's: " <>
                 "[:loan_id] in the model, [] in the code"

      assert message =~ "the optional fields of Datumo.Lending.LendBook differ"
    end

    test "are an event's option nowhere" do
      assert problems(lend("", ~s|, fields: [book_id: :string], generated: [:book_id]|)) =~
               "Datumo.Lending.BookLent: unknown option(s) [:generated]"
    end

    test "are compared with a reference that says them" do
      code = compile(lend(@command))
      reference = Model.from_map(Model.to_map(code))

      reference =
        update_in(reference.chapters, fn [chapter] ->
          [s] = chapter.slices
          [%{chapter | slices: [put_in(s.command.generated, [:loan_id])]}]
        end)

      assert [{"Lend book", message}] = Model.diff(code, reference)
      assert message =~ "LendBook: generated [] in the model, [:loan_id] in the reference"
    end
  end

  describe "JSON" do
    test "a model with fields is version 2 and comes back the same" do
      model = compile(lend(@command, @event))
      map = Model.to_map(model)

      assert map["datumo_model"] == 2
      %{"command" => command} = map["chapters"] |> hd() |> Map.fetch!("slices") |> hd()

      assert command["fields"] == [
               %{"name" => "loan_id", "type" => "string"},
               %{"name" => "book_id", "type" => "string"},
               %{"name" => "member_id", "type" => "string"}
             ]

      back = map |> Jason.encode!() |> Jason.decode!() |> Model.from_map()
      assert slice(back).command.fields == slice(model).command.fields
      assert hd(slice(back).produces).fields == hd(slice(model).produces).fields
    end

    test "array types" do
      map = %{
        "datumo_model" => 2,
        "name" => "Test",
        "chapters" => [
          %{
            "name" => "C",
            "slices" => [
              %{
                "name" => "S",
                "type" => "state_change",
                "command" => %{
                  "name" => "Tag",
                  "fields" => [%{"name" => "labels", "type" => "array:string"}]
                }
              }
            ]
          }
        ]
      }

      model = Model.from_map(map)
      assert slice(model).command.fields == [labels: {:array, :string}]

      assert Model.to_map(model)
             |> get_in(["chapters", Access.at(0), "slices", Access.at(0), "command", "fields"]) ==
               [%{"name" => "labels", "type" => "array:string"}]
    end

    test "a model without fields stays version 1" do
      assert Model.to_map(compile(lend("")))["datumo_model"] == 1
    end

    test "fields in a version 1 model, or an unknown type, are refused" do
      map = Model.to_map(compile(lend(@command)))

      assert_raise ArgumentError, ~r/fields need a version 2 model/, fn ->
        Model.from_map(%{map | "datumo_model" => 1})
      end

      bad =
        update_in(map, ["chapters", Access.at(0), "slices", Access.at(0), "command", "fields"], fn
          [first | rest] -> [%{first | "type" => "uuid"} | rest]
        end)

      assert_raise ArgumentError, ~r/unknown field type "uuid"/, fn -> Model.from_map(bad) end
    end
  end

  describe "diff with a reference" do
    test "fields are compared when both sides declare them" do
      code = compile(lend(@command))
      reference = Model.from_map(Model.to_map(code))

      reference =
        update_in(reference.chapters, fn [chapter] ->
          [s] = chapter.slices
          [%{chapter | slices: [put_in(s.command.fields, loan_id: :string)]}]
        end)

      assert [{"Lend book", message}] = Model.diff(code, reference)
      assert message =~ "Lend book: LendBook: fields"
      assert message =~ "[loan_id: :string] in the reference"
    end

    test "a reference without fields, or a model without them, isn't compared" do
      with_fields = compile(lend(@command))
      without = compile(lend(""))

      assert Model.diff(with_fields, without) == []
      assert Model.diff(without, with_fields) == []
    end
  end
end
