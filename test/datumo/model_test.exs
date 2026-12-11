defmodule Datumo.ModelTest do
  use ExUnit.Case, async: true

  alias Datumo.Model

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

  @tag :tmp_dir
  test "a slice module that fails to compile shows its own error, not the model's",
       %{tmp_dir: dir} do
    n = System.unique_integer([:positive])

    File.write!(Path.join(dir, "decider.ex"), """
    defmodule Datumo.ModelTest.Stuck#{n}.Decider do
      def execute(_command, _state), do: {:ok, [%BookLent{}]}
    end
    """)

    File.write!(Path.join(dir, "model.ex"), """
    defmodule Datumo.ModelTest.Stuck#{n}.Model do
      use Datumo.Model, name: "Stuck"

      chapter "C" do
        state_change "Lend" do
          command Datumo.Lending.LendBook
          decider Datumo.ModelTest.Stuck#{n}.Decider
          produces Datumo.Lending.BookLent
        end
      end
    end
    """)

    {{:error, errors, _warnings}, _io} =
      ExUnit.CaptureIO.with_io(:stderr, fn ->
        Kernel.ParallelCompiler.compile(Path.wildcard(Path.join(dir, "*.ex")),
          return_diagnostics: true
        )
      end)

    messages = Enum.map(errors, & &1.message)
    assert Enum.any?(errors, &(Path.basename(&1.file) == "decider.ex"))
    assert Enum.any?(messages, &(&1 =~ "cannot expand struct BookLent"))
    refute Enum.any?(messages, &(&1 =~ "doesn't exist"))
  end

  test "a processor runs one automation" do
    error =
      assert_raise CompileError, fn ->
        compile("""
        chapter "C" do
          state_view "Loans" do
            read_model Lending.Loans
            reads Lending.BookLent
          end

          automation "One" do
            processor Lending.Reminder, name: "P"
            todo "Loans"
            command Lending.LendBook
            decider Lending.Decider
            produces Lending.BookLent
          end

          automation "Two" do
            processor Lending.Reminder, name: "P"
            todo "Loans"
            command Lending.LendBook
            decider Lending.Decider
            produces Lending.BookLent
          end
        end
        """)
      end

    assert Exception.message(error) =~
             ~s{processor Datumo.Lending.Reminder runs 2 automations ("One", "Two"): a processor runs one automation}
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

  describe "a reference model" do
    # What a translator writes from a modelling tool: names, no modules.
    @reference %{
      "datumo_model" => 1,
      "name" => "Lending",
      "chapters" => [
        %{
          "name" => "Lending",
          "slices" => [
            %{
              "name" => "Lend book",
              "type" => "state_change",
              "command" => %{"name" => "LendBook"},
              "produces" => [%{"name" => "BookLent", "tags" => ["member", "book"]}]
            },
            %{
              "name" => "Loans",
              "type" => "state_view",
              "read_model" => %{"name" => "Loans"},
              "reads" => ["BookReturned", "BookLent"]
            },
            %{
              "name" => "Remind",
              "type" => "automation",
              "processor" => %{"name" => "Reminder sender"},
              "todo" => "Loans",
              "command" => %{"name" => "SendReminder"},
              "produces" => [%{"name" => "BookLent"}]
            }
          ]
        }
      ]
    }

    defp reference(changes \\ & &1), do: @reference |> changes.() |> Model.from_map()

    defp slice_at(i), do: ["chapters", Access.at(0), "slices", Access.at(i)]

    test "diff/2 is empty when the code is what the reference says" do
      assert Model.diff(Valid.__datumo_model__(), reference()) == []
    end

    test "the model in code carries each event's tags, sorted" do
      [{_, lend} | _] = Model.slices(Valid.__datumo_model__())
      assert [%{name: "BookLent", tags: ["book", "member"]}] = lend.produces
    end

    test "diff/2 reports missing, invented and differing slices, and tags" do
      ref =
        reference(fn r ->
          r
          |> update_in(["chapters", Access.at(0), "slices"], fn slices ->
            List.delete_at(slices, 2) ++
              [
                %{
                  "name" => "Return book",
                  "type" => "state_change",
                  "command" => %{"name" => "ReturnBook"}
                }
              ]
          end)
          |> put_in(slice_at(1) ++ ["read_model", "name"], "Open loans")
          |> put_in(slice_at(1) ++ ["reads"], ["BookLent"])
          |> put_in(slice_at(0) ++ ["produces"], [%{"name" => "BookLent", "tags" => ["book"]}])
        end)

      assert Model.diff(Valid.__datumo_model__(), ref) == [
               {"Lend book",
                ~s(Lend book: BookLent: tags ["book", "member"] in the model, ["book"] in the reference)},
               {"Loans",
                ~s(Loans: read model is "Loans" in the model, "Open loans" in the reference)},
               {"Loans",
                ~s(Loans: reads is ["BookLent", "BookReturned"] in the model, ["BookLent"] in the reference)},
               {"Remind", "Remind: in the model, not in the reference"},
               {"Return book", "Return book: in the reference, not in the model"}
             ]
    end

    test "the :reference_model rule reports the diff, and pending slices only shrink" do
      dir = Path.join(System.tmp_dir!(), "datumo_ref_#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)
      file = Path.join(dir, "model.json")
      File.write!(file, Jason.encode!(@reference))

      config = %Datumo.Rules{app: :lending, model: Valid, reference: file}
      rule = Datumo.Rules.ReferenceModel
      assert Datumo.Rules.run(rule, config) == []

      File.write!(
        file,
        Jason.encode!(
          update_in(@reference, ["chapters", Access.at(0), "slices"], &List.delete_at(&1, 2))
        )
      )

      assert Datumo.Rules.run(rule, config) == ["Remind: in the model, not in the reference"]

      pending = %{config | pending: [reference_model: ["Remind"]]}
      assert Datumo.Rules.run(rule, pending) == []

      File.write!(file, Jason.encode!(@reference))

      assert Datumo.Rules.run(rule, pending) == [
               "Remind: pending for :reference_model, but it complies; take it out"
             ]
    end

    test "without a model, a reference or its file, the rule passes" do
      rule = Datumo.Rules.ReferenceModel
      assert rule.check(%Datumo.Rules{app: :lending, reference: "model.json"}) == []
      assert rule.check(%Datumo.Rules{app: :lending, model: Valid}) == []

      assert rule.check(%Datumo.Rules{
               app: :lending,
               model: Valid,
               reference: "/nonexistent.json"
             }) == []
    end
  end

  describe "retired" do
    test "records a deployed event no slice produces any more; views may read it by name" do
      [{module, _}] =
        compile("""
        chapter "C" do
          state_change "Lend book" do
            command Lending.LendBook
            decider Lending.Decider
            produces Lending.BookLent
          end

          state_view "Loans" do
            read_model Lending.Loans
            reads [Lending.BookLent, "BookBorrowed"]
          end
        end

        retired "BookBorrowed", because: :fields
        """)

      model = module.__datumo_model__()

      assert model.retired == [%Model.Retirement{type: "BookBorrowed", because: :fields}]

      assert model |> Model.to_map() |> Jason.encode!() |> Jason.decode!() |> Model.from_map() ==
               model
    end

    test "is checked: a reason, no other option, once, and no slice still producing it" do
      error =
        assert_raise CompileError, fn ->
          compile("""
          chapter "C" do
            state_change "Lend book" do
              command Lending.LendBook
              decider Lending.Decider
              produces Lending.BookLent
            end
          end

          retired "BookLent", because: :fields
          retired "BookBorrowed", because: :whim
          retired "BookTaken", by: "BookHandedOver", because: :tags
          retired "BookTaken", because: :tags
          """)
        end

      message = Exception.message(error)
      assert message =~ ~s|the slice "Lend book" still produces it|
      assert message =~ "`because:` is one of [:fields, :tags, :meaning, :dropped], not :whim"
      assert message =~ ~s|retired "BookTaken": unknown option(s) [:by]|
      assert message =~ ~s|retired "BookTaken" is declared twice|
    end
  end
end
