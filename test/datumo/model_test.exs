defmodule Datumo.ModelTest do
  use ExUnit.Case, async: true

  alias Datumo.Model
  alias Datumo.Model.Board

  defmodule Valid do
    use Datumo.Model, name: "Lending"

    alias Datumo.Lending

    chapter "Lending" do
      state_change "Lend book" do
        command(Lending.LendBook)
        decider(Lending.Decider)
        produces(Lending.BookLent)
      end

      state_view "Loans" do
        read_model(Lending.Loans)
        reads([Lending.BookLent, Datumo.Modelled.BookReturned])
      end

      automation "Remind" do
        processor(Lending.Reminder, name: "Reminder sender")
        todo("Loans")
        command(Lending.LendBook, name: "SendReminder")
        decider(Lending.Decider)
        produces(Lending.BookLent)
      end
    end

    produced_elsewhere(Datumo.Modelled.BookReturned)
  end

  defp compile(body) do
    name = "Datumo.ModelTest.M#{System.unique_integer([:positive])}"

    Code.compile_string("""
    defmodule #{name} do
      use Datumo.Model, name: "Test"
      alias Datumo.Lending
      #{body}
    end
    """)
  end

  test "a model compiles into data with the board's names" do
    model = Valid.__datumo_model__()

    assert [%Model.Chapter{name: "Lending", slices: [lend, loans, remind]}] = model.chapters

    assert lend.type == :state_change
    assert lend.command == %Model.Element{name: "LendBook", module: Datumo.Lending.LendBook}
    assert lend.decider == Datumo.Lending.Decider
    assert [%Model.Element{name: "BookLent"}] = lend.produces

    assert loans.read_model == %Model.Element{name: "Loans", module: Datumo.Lending.Loans}
    assert loans.reads == ["BookLent", "BookReturned"]

    assert remind.processor.name == "Reminder sender"
    assert remind.command.name == "SendReminder"
    assert remind.todo == "Loans"
    assert model.produced_elsewhere == ["BookReturned"]
  end

  test "every broken check is reported at once, with its chapter and slice" do
    error =
      assert_raise CompileError, fn ->
        compile("""
        chapter "C" do
          state_change "Lend" do
            command Lending.Nope
            decider Lending.Loans
            produces Lending.LendBook
          end

          state_view "View" do
            read_model Lending.Decider
            reads [Datumo.Modelled.BookReturned]
          end

          state_view "Empty" do
            read_model Lending.Loans
          end

          automation "Auto" do
            processor Lending.Reminder, name: "P"
            todo "Not a view"
            command Lending.LendBook
            decider Lending.Decider
            produces Lending.BookLent
          end

          state_view "Empty" do
            read_model Lending.Loans
            reads Lending.BookLent
          end
        end
        """)
      end

    message = Exception.message(error)
    assert message =~ "C / Lend: Datumo.Lending.Nope doesn't exist"
    assert message =~ "C / Lend: Datumo.Lending.Loans doesn't implement Datumo.StateChange"
    assert message =~ "C / Lend: Datumo.Lending.LendBook isn't an event"
    assert message =~ "C / View: Datumo.Lending.Decider doesn't implement Datumo.StateView"
    assert message =~ "C / View: reads BookReturned, which no slice of the model produces"
    assert message =~ "C / Empty: a state view needs `reads`"
    assert message =~ "C / Auto: its todo \"Not a view\" isn't a state view of the model"
    assert message =~ ~s(slice "Empty" is declared twice)
  end

  test "a part a slice kind doesn't have is refused" do
    error =
      assert_raise CompileError, fn ->
        compile("""
        chapter "C" do
          state_view "V" do
            read_model Lending.Loans
            reads Lending.BookLent
            decider Lending.Decider
          end

          state_change "S" do
            command Lending.LendBook
            decider Lending.Decider
            produces Lending.BookLent
          end
        end
        """)
      end

    assert Exception.message(error) =~ "C / V: a state view has no `decider`"
  end

  describe "an automation the system starts" do
    @seeder """
    chapter "Seeding" do
      automation "Seed" do
        processor Lending.Reminder, name: "Seeder"
        TODO
        command Lending.LendBook
        decider Lending.Decider
        produces Lending.BookLent
      end
    end
    """

    test "says `todo :none`, and round-trips through JSON as false" do
      [{module, _}] = compile(String.replace(@seeder, "TODO", "todo :none"))
      model = module.__datumo_model__()
      [{_, seed}] = Model.slices(model)
      assert seed.todo == :none

      json = model |> Model.to_map() |> Jason.encode!() |> Jason.decode!()
      assert get_in(json, ["chapters", Access.at(0), "slices", Access.at(0), "todo"]) == false
      assert Model.from_map(json) == model
    end

    test "leaving `todo` out is still an error" do
      error = assert_raise CompileError, fn -> compile(String.replace(@seeder, "TODO", "")) end
      assert Exception.message(error) =~ "Seeding / Seed: an automation needs `todo`"
    end
  end

  test "to_map and from_map round-trip, and from_map refuses unknown keys" do
    model = Valid.__datumo_model__()
    json = model |> Model.to_map() |> Jason.encode!() |> Jason.decode!()

    assert Model.from_map(json) == model

    bad = put_in(json, ["chapters", Access.at(0), "slices", Access.at(0), "colour"], "red")
    assert_raise ArgumentError, ~r/unknown key/, fn -> Model.from_map(bad) end
    assert_raise ArgumentError, ~r/not a Datumo model/, fn -> Model.from_map(%{"name" => "x"}) end
  end

  describe "the board" do
    setup do
      dir = Path.join(System.tmp_dir!(), "datumo_board_#{System.unique_integer([:positive])}")
      on_exit(fn -> File.rm_rf!(dir) end)

      slice(dir, "lend", %{
        "title" => "Lend book",
        "sliceType" => "STATE_CHANGE",
        "chapter" => "Lending",
        "commands" => [%{"title" => "LendBook"}],
        "events" => [
          %{"title" => "BookAdded", "dependencies" => []},
          %{"title" => "BookLent", "dependencies" => [dep("INBOUND", "LendBook", "COMMAND")]}
        ]
      })

      slice(dir, "loans", %{
        "title" => "Loans",
        "sliceType" => "STATE_VIEW",
        "chapter" => "Lending",
        "readmodels" => [
          %{
            "title" => "Loans",
            "dependencies" => [
              dep("INBOUND", "BookReturned", "EVENT"),
              dep("INBOUND", "BookLent", "EVENT"),
              dep("OUTBOUND", "Loans", "HTML_SCREEN")
            ]
          }
        ]
      })

      slice(dir, "remind", %{
        "title" => "Remind",
        "sliceType" => "AUTOMATION",
        "chapter" => "Lending",
        "processors" => [
          %{
            "title" => "Reminder sender",
            "dependencies" => [dep("INBOUND", "Loans", "READMODEL")]
          }
        ],
        "commands" => [%{"title" => "SendReminder"}],
        "events" => [
          %{"title" => "BookLent", "dependencies" => [dep("INBOUND", "SendReminder", "COMMAND")]}
        ]
      })

      %{dir: dir}
    end

    test "read/1 takes produced events, read events and the to-do list from the dependencies", %{
      dir: dir
    } do
      board = Board.read(dir)
      [{"Lending", lend}, {"Lending", loans}, {"Lending", remind}] = Model.slices(board)

      assert lend.command.name == "LendBook"
      assert Enum.map(lend.produces, & &1.name) == ["BookLent"]
      assert loans.reads == ["BookLent", "BookReturned"]
      assert remind.todo == "Loans"
      assert remind.processor.name == "Reminder sender"
    end

    test "diff/2 is empty when the code draws what the board does", %{dir: dir} do
      assert Board.diff(Valid.__datumo_model__(), Board.read(dir)) == []
    end

    test "diff/2 reports missing, invented and differing slices", %{dir: dir} do
      slice(dir, "return", %{
        "title" => "Return book",
        "sliceType" => "STATE_CHANGE",
        "chapter" => "Lending"
      })

      File.write!(
        Path.join([dir, "loans", "slice.json"]),
        Jason.encode!(%{
          "title" => "Loans",
          "sliceType" => "STATE_VIEW",
          "readmodels" => [
            %{"title" => "Open loans", "dependencies" => [dep("INBOUND", "BookLent", "EVENT")]}
          ]
        })
      )

      assert Board.diff(Valid.__datumo_model__(), Board.read(dir)) == [
               {"Loans",
                ~s(Loans: read model is "Loans" in the model, "Open loans" on the board)},
               {"Loans",
                ~s(Loans: reads is ["BookLent", "BookReturned"] in the model, ["BookLent"] on the board)},
               {"Return book", "Return book: on the board, not in the model"}
             ]
    end

    test "diff/2 expects only the slices the board has as Done", %{dir: dir} do
      slice(dir, "planned", %{
        "title" => "Return book",
        "sliceType" => "STATE_CHANGE",
        "status" => "Created",
        "chapter" => "Lending"
      })

      slice(dir, "retired", %{
        "title" => "Old view",
        "sliceType" => "STATE_VIEW",
        "status" => "Informational",
        "chapter" => "Retired"
      })

      slice(dir, "loans_draft", %{
        "title" => "Loans",
        "sliceType" => "STATE_VIEW",
        "status" => "Created",
        "chapter" => "Older"
      })

      assert Board.diff(Valid.__datumo_model__(), Board.read(dir)) == []

      File.write!(
        Path.join([dir, "remind", "slice.json"]),
        Jason.encode!(%{"title" => "Remind", "sliceType" => "AUTOMATION", "status" => "Created"})
      )

      assert Board.diff(Valid.__datumo_model__(), Board.read(dir)) == [
               {"Remind", "Remind: in the model, but the board has it as Created, not Done"}
             ]
    end

    test "the :board_model rule reports the diff, and pending slices only shrink", %{dir: dir} do
      config = %Datumo.Rules{app: :lending, namespace: "Datumo.Lending", board: dir, model: Valid}
      rule = Datumo.Rules.BoardModel

      assert Datumo.Rules.run(rule, config) == []

      slice(dir, "return", %{
        "title" => "Return book",
        "sliceType" => "STATE_CHANGE",
        "chapter" => "Lending"
      })

      assert Datumo.Rules.run(rule, config) == ["Return book: on the board, not in the model"]

      assert Datumo.Rules.run(rule, %{config | pending: [board_model: ["Return book"]]}) == []

      File.rm_rf!(Path.join(dir, "return"))

      assert Datumo.Rules.run(rule, %{config | pending: [board_model: ["Return book"]]}) == [
               "Return book: pending for :board_model, but it complies; take it out"
             ]
    end

    test "without a model, the rule passes", %{dir: dir} do
      assert Datumo.Rules.BoardModel.check(%Datumo.Rules{app: :lending, board: dir}) == []
    end
  end

  defp slice(dir, folder, json) do
    File.mkdir_p!(Path.join(dir, folder))
    File.write!(Path.join([dir, folder, "slice.json"]), Jason.encode!(json))
  end

  defp dep(type, title, element),
    do: %{"type" => type, "title" => title, "elementType" => element}
end
