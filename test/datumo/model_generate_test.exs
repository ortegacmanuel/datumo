defmodule Datumo.Model.GenerateTest do
  use ExUnit.Case, async: true

  alias Datumo.Model
  alias Datumo.Model.{Board, Generate}
  alias Datumo.Gen.Slices

  @events %{
    "Lent" => [Slices.LendBook.Lent],
    "Returned" => [Slices.ReturnBook.Returned],
    "Reminded" => [Slices.SendReminder.Reminded],
    "Stopped" => [Slices.StopReminders.Stopped]
  }

  setup do
    dir = Path.join(System.tmp_dir!(), "datumo_gen_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(dir) end)

    slice(dir, "lend", %{
      "title" => "Lend book",
      "status" => "Done",
      "sliceType" => "STATE_CHANGE",
      "chapter" => "Lending",
      "commands" => [%{"title" => "LendBook"}],
      "events" => [
        %{"title" => "Lent", "dependencies" => [dep("INBOUND", "LendBook", "COMMAND")]}
      ]
    })

    # Done on the board, but no code: skipped, and its event is produced elsewhere.
    slice(dir, "return", %{
      "title" => "Return book",
      "status" => "Done",
      "sliceType" => "STATE_CHANGE",
      "chapter" => "Lending",
      "commands" => [%{"title" => "ReturnBook"}],
      "events" => [
        %{"title" => "Returned", "dependencies" => [dep("INBOUND", "ReturnBook", "COMMAND")]}
      ]
    })

    slice(dir, "loans", %{
      "title" => "Member's loans",
      "status" => "Done",
      "sliceType" => "STATE_VIEW",
      "chapter" => "Lending",
      "readmodels" => [
        %{
          "id" => "rm-loans",
          "title" => "Loans of a member",
          "dependencies" => [dep("INBOUND", "Lent", "EVENT"), dep("INBOUND", "Returned", "EVENT")]
        }
      ]
    })

    slice(dir, "remind", %{
      "title" => "Send reminder",
      "status" => "Done",
      "sliceType" => "AUTOMATION",
      "chapter" => "Reminders",
      "processors" => [
        %{
          "title" => "Reminder sender",
          "dependencies" => [dep("INBOUND", "Loans of a member", "READMODEL")]
        }
      ],
      "commands" => [%{"title" => "SendReminder"}],
      "events" => [
        %{"title" => "Reminded", "dependencies" => [dep("INBOUND", "SendReminder", "COMMAND")]}
      ]
    })

    # Planned, not built: not expected at all.
    slice(dir, "planned", %{
      "title" => "Renew loan",
      "status" => "Created",
      "sliceType" => "STATE_CHANGE",
      "chapter" => "Lending"
    })

    %{dir: dir}
  end

  test "folder/1 is the kit's: no accents, lowercase, underscores" do
    assert Generate.folder("Member's loans") == "member_s_loans"

    assert Generate.folder("Añadir la dirección del comprador") ==
             "anadir_la_direccion_del_comprador"

    assert Generate.folder("TODO · Consultar las bases europeas") ==
             "todo_consultar_las_bases_europeas"

    assert Generate.folder("Lo que pide la parcela · durante la recopilación") ==
             "lo_que_pide_la_parcela_durante_la_recopilacion"
  end

  test "segment/1 keeps a module name and joins words into one" do
    assert Generate.segment("LendBook") == "LendBook"
    assert Generate.segment("Abrir Lote") == "AbrirLote"
    assert Generate.segment("Registrar Validación del EORI") == "RegistrarValidacionDelEori"
  end

  test "built slices whose code is found go in; the rest are skipped with why", %{dir: dir} do
    generated = Generate.run(Board.read(dir), namespace: "Datumo.Gen", events: @events)

    assert [{"Lending", [lend, loans]}, {"Reminders", [remind]}] = generated.chapters

    assert lend.command == {:element, Slices.LendBook.LendBook, []}
    assert lend.decider == Slices.LendBook.Decider
    assert lend.produces == [Slices.LendBook.Lent]

    assert loans.read_model ==
             {:element, Slices.MemberSLoans.ReadModel, [name: "Loans of a member"]}

    assert loans.reads == [Slices.LendBook.Lent, Slices.ReturnBook.Returned]

    assert remind.processor ==
             {:element, Slices.SendReminder.Processor, [name: "Reminder sender"]}

    assert remind.todo == "Loans of a member"

    assert generated.produced_elsewhere == [Slices.ReturnBook.Returned]

    assert generated.skipped == [
             {"Return book", "Datumo.Gen.Slices.ReturnBook.ReturnBook doesn't exist"}
           ]
  end

  test "an automation whose to-do view is skipped is skipped too", %{dir: dir} do
    File.rm_rf!(Path.join(dir, "loans"))

    slice(dir, "loans", %{
      "title" => "Loans of a member",
      "status" => "Done",
      "sliceType" => "STATE_VIEW",
      "chapter" => "Lending",
      "readmodels" => [
        %{"title" => "Loans of a member", "dependencies" => [dep("INBOUND", "Lent", "EVENT")]}
      ]
    })

    generated = Generate.run(Board.read(dir), namespace: "Datumo.Gen", events: @events)

    assert {"Loans of a member", "Datumo.Gen.Slices.LoansOfAMember.ReadModel doesn't exist"} in generated.skipped

    assert {"Send reminder", ~s(its to-do list "Loans of a member" isn't in the model)} in generated.skipped
  end

  test "the source compiles, and differs from the board only by the skipped slices", %{dir: dir} do
    board = Board.read(dir)
    generated = Generate.run(board, namespace: "Datumo.Gen", events: @events, name: "Lending")
    module = Module.concat(Datumo.Gen, "Model#{System.unique_integer([:positive])}")
    source = Generate.source(generated, module, "Datumo.Gen")

    assert source =~ ~s(state_change "Lend book" do\n      command Slices.LendBook.LendBook\n)
    assert source =~ ~s(read_model Slices.MemberSLoans.ReadModel, name: "Loans of a member")
    assert source =~ "produced_elsewhere [Slices.ReturnBook.Returned]"

    Code.compile_string(source)
    model = module.__datumo_model__()

    assert model.name == "Lending"

    assert Board.diff(model, board) == [
             {"Return book", "Return book: on the board, not in the model"}
           ]

    assert length(Model.slices(model)) == 3
  end

  test "an automation uses the process of the processor with its title", %{dir: dir} do
    slice(dir, "stop", %{
      "title" => "Stop reminders",
      "status" => "Done",
      "sliceType" => "AUTOMATION",
      "chapter" => "Reminders",
      "processors" => [
        %{
          "title" => "Reminder sender",
          "dependencies" => [dep("INBOUND", "Loans of a member", "READMODEL")]
        }
      ],
      "commands" => [%{"title" => "StopReminders"}],
      "events" => [
        %{"title" => "Stopped", "dependencies" => [dep("INBOUND", "StopReminders", "COMMAND")]}
      ]
    })

    generated = Generate.run(Board.read(dir), namespace: "Datumo.Gen", events: @events)
    {_, [_send, stop]} = List.keyfind(generated.chapters, "Reminders", 0)

    assert stop.processor ==
             {:element, Slices.SendReminder.Processor, [name: "Reminder sender"]}

    assert stop.command == {:element, Slices.StopReminders.StopReminders, []}
  end

  test "an automation with no to-do list on the board is started by the system", %{dir: dir} do
    json = Path.join([dir, "remind", "slice.json"])

    File.write!(
      json,
      json
      |> File.read!()
      |> Jason.decode!()
      |> put_in(["processors", Access.at(0), "dependencies"], [])
      |> Jason.encode!()
    )

    board = Board.read(dir)
    generated = Generate.run(board, namespace: "Datumo.Gen", events: @events)
    {_, [remind]} = List.keyfind(generated.chapters, "Reminders", 0)
    assert remind.todo == :none

    module = Module.concat(Datumo.Gen, "Seeded#{System.unique_integer([:positive])}")
    source = Generate.source(generated, module, "Datumo.Gen")
    assert source =~ "todo :none"
    Code.compile_string(source)

    refute Enum.any?(Board.diff(module.__datumo_model__(), board), fn {name, _} ->
             name == "Send reminder"
           end)
  end

  describe "copies and events with no struct" do
    test "a slice drawn with a copy of another slice's read model uses that slice's code", %{
      dir: dir
    } do
      # The copy carries its original's id and no events of its own.
      slice(dir, "loans_again", %{
        "title" => "Loans on the reminder screen",
        "status" => "Done",
        "sliceType" => "STATE_VIEW",
        "chapter" => "Reminders",
        "readmodels" => [
          %{
            "id" => "rm-loans",
            "title" => "Loans of a member",
            "elementCopy" => true,
            "dependencies" => []
          }
        ]
      })

      board = Board.read(dir)

      [{_, copy}] =
        for {c, s} <- Model.slices(board), s.name == "Loans on the reminder screen", do: {c, s}

      assert copy.read_model.copy_of == "Member's loans"
      assert copy.reads == ["Lent", "Returned"]

      generated = Generate.run(board, namespace: "Datumo.Gen", events: @events)
      {_, slices} = List.keyfind(generated.chapters, "Reminders", 0)
      again = Enum.find(slices, &(&1.name == "Loans on the reminder screen"))

      assert {:element, Slices.MemberSLoans.ReadModel, [name: "Loans of a member"]} =
               again.read_model
    end

    test "a view reads a type with no struct when its code names it", %{dir: dir} do
      add_read(dir, "Archived")
      generated = Generate.run(Board.read(dir), namespace: "Datumo.Gen", events: @events)

      {_, [_lend, loans]} = List.keyfind(generated.chapters, "Lending", 0)
      assert "Archived" in loans.reads
      assert "Archived" in generated.produced_elsewhere

      module = Module.concat(Datumo.Gen, "Hist#{System.unique_integer([:positive])}")
      Code.compile_string(Generate.source(generated, module, "Datumo.Gen"))
      assert "Archived" in module.__datumo_model__().produced_elsewhere
    end

    test "a type with no struct the code doesn't name is a disagreement: skipped", %{dir: dir} do
      add_read(dir, "Reserved")
      generated = Generate.run(Board.read(dir), namespace: "Datumo.Gen", events: @events)

      assert {"Member's loans",
              "reads Reserved on the board: no struct has that type and " <>
                "Datumo.Gen.Slices.MemberSLoans.ReadModel doesn't name it"} in generated.skipped
    end

    test "the model refuses a type string not declared in produced_elsewhere" do
      error =
        assert_raise CompileError, fn ->
          Code.compile_string("""
          defmodule Datumo.Gen.Undeclared#{System.unique_integer([:positive])} do
            use Datumo.Model, name: "T"

            chapter "C" do
              state_view "V" do
                read_model Datumo.Gen.Slices.MemberSLoans.ReadModel
                reads ["Archived"]
              end
            end
          end
          """)
        end

      assert Exception.message(error) =~
               ~s(C / V: reads the type "Archived", which has no struct; declare it in `produced_elsewhere`)
    end
  end

  test "a board with nothing built gives an empty model that compiles without warnings" do
    generated = Generate.run(%Model{}, namespace: "Datumo.Gen", events: @events)
    module = Module.concat(Datumo.Gen, "Empty#{System.unique_integer([:positive])}")
    source = Generate.source(generated, module, "Datumo.Gen")

    refute source =~ "alias"

    {_, diagnostics} = Code.with_diagnostics(fn -> Code.compile_string(source) end)
    assert diagnostics == []
    assert module.__datumo_model__().chapters == []
  end

  defp add_read(dir, type) do
    path = Path.join([dir, "loans", "slice.json"])
    json = path |> File.read!() |> Jason.decode!()

    json =
      update_in(
        json,
        ["readmodels", Access.at(0), "dependencies"],
        &(&1 ++ [dep("INBOUND", type, "EVENT")])
      )

    File.write!(path, Jason.encode!(json))
  end

  defp slice(dir, folder, json) do
    File.mkdir_p!(Path.join(dir, folder))
    File.write!(Path.join([dir, folder, "slice.json"]), Jason.encode!(json))
  end

  defp dep(type, title, element),
    do: %{"type" => type, "title" => title, "elementType" => element}
end
