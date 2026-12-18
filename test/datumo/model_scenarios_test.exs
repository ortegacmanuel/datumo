defmodule Datumo.ModelScenariosTest.AlwaysLent do
  use Datumo.StateChange

  @impl true
  def query(_cmd), do: Datumo.Query.types(["BookLent"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(state, _event), do: state
  @impl true
  def execute(_cmd, _state), do: {:error, :book_already_lent}
end

defmodule Datumo.ModelScenariosTest do
  use ExUnit.Case, async: true

  alias Datumo.Model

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
      given [
        %BookAdded{book_id: "b1", title: "Dune"},
        %{type: "BookLent", data: %{loan_id: "l1", book_id: "b1"}, tags: ["book:b1"]}
      ]

      decide %LendBook{loan_id: "l2", book_id: "b1", member_id: "m2"}
      expect {:error, :book_already_lent}
    end
  end

  defmodule LoansScenarios do
    use Datumo.Model.Scenarios, slice: "Loans"

    scenario "No loans, an empty view" do
      read nil
      expect %{}
    end
  end

  defmodule Lending do
    use Datumo.Model, name: "Lending"

    chapter "Lending" do
      state_change "Lend book" do
        command Datumo.Lending.LendBook
        decider Datumo.Lending.Decider
        produces Datumo.Lending.BookLent
        scenarios Datumo.ModelScenariosTest.LendScenarios
      end

      state_view "Loans" do
        read_model Datumo.Lending.Loans
        reads [Datumo.Lending.BookLent, Datumo.Modelled.BookReturned]
        scenarios Datumo.ModelScenariosTest.LoansScenarios
      end
    end

    produced_elsewhere [Datumo.Modelled.BookReturned, Datumo.Lending.BookAdded]
  end

  # The scenarios run as tests here too: this module is a test case of its own.
  defmodule LendingTest do
    use Datumo.Model.Test, model: Datumo.ModelScenariosTest.Lending
  end

  defp compile(scenarios, slice) do
    n = System.unique_integer([:positive])

    Code.compile_string("""
    defmodule Datumo.ModelScenariosTest.S#{n} do
      use Datumo.Model.Scenarios, slice: "Lend book"
      alias Datumo.Lending.{BookAdded, BookLent, LendBook}
      #{scenarios}
    end

    defmodule Datumo.ModelScenariosTest.M#{n} do
      use Datumo.Model, name: "Test"

      chapter "Lending" do
        #{slice}
        scenarios Datumo.ModelScenariosTest.S#{n}
      end
      end

      produced_elsewhere [Datumo.Lending.BookAdded]
    end
    """)
  end

  @lend """
  state_change "Lend book" do
    command Datumo.Lending.LendBook
    decider Datumo.Lending.Decider
    produces Datumo.Lending.BookLent
  """

  test "the model knows each scenario: given, when, then, error" do
    [lend, loans] = Model.slices(Lending.__datumo_model__()) |> Enum.map(&elem(&1, 1))

    assert lend.scenarios_module == LendScenarios

    assert [
             %Model.Scenario{
               name: "An added book is lent",
               given: ["BookAdded"],
               when: "LendBook",
               then: ["BookLent"],
               error: nil
             },
             %Model.Scenario{given: [], when: "LendBook", then: nil, error: "book_not_found"},
             %Model.Scenario{given: ["BookAdded", "BookLent"], error: "book_already_lent"}
           ] = lend.scenarios

    assert [%Model.Scenario{name: "No loans, an empty view", given: [], when: nil}] =
             loans.scenarios
  end

  test "a test name stays within an atom's 255 bytes, unique by a hash" do
    long = String.duplicate("a long scenario title ", 20)
    name = Model.Test.test_name("Lend book", long)

    assert byte_size("test Lend book " <> name) <= 255

    accented = Model.Test.test_name("Lend book", String.duplicate("acción ", 60))
    assert byte_size("test Lend book " <> accented) <= 255
    assert name =~ ~r/… \[[0-9a-f]{6}\]$/
    assert Model.Test.test_name("Lend book", long <> "!") != name
    assert Model.Test.test_name("Lend book", "short") == "short"
  end

  test "a scenario that fails says what it expected and what it got" do
    slice = %{
      (Model.slices(Lending.__datumo_model__())
       |> hd()
       |> elem(1))
      | decider: Datumo.ModelScenariosTest.AlwaysLent
    }

    error =
      assert_raise ExUnit.AssertionError, fn ->
        Model.Test.run(Lending, slice, "A book never added can't be lent")
      end

    assert error.message =~ "expect: {:error, :book_not_found}"
    assert error.message =~ "result: {:error, :book_already_lent}"
  end

  test "every broken scenario is reported when the model compiles" do
    import ExUnit.CaptureIO

    # The scenario declared twice also warns, as a repeated clause.
    error =
      assert_raise CompileError, fn ->
        capture_io(:stderr, fn ->
          compile(
            """
            scenario "wrong command" do
              decide %BookAdded{book_id: "b1"}
              expect {:ok, []}
            end

            scenario "unproduced" do
              given [%{type: "BookReserved", data: %{}}]
              decide %LendBook{book_id: "b1"}
              expect {:ok, [%BookAdded{book_id: "b1"}]}
            end

            scenario "reads" do
              read nil
              expect []
            end

            scenario "reads" do
              decide %LendBook{book_id: "b1"}
              expect {:error, _}
            end
            """,
            @lend
          )
        end)
      end

    message = error.description

    assert message =~
             ~s(Lend book: scenario "wrong command": decides %Datumo.Lending.BookAdded{}, not the slice's command Datumo.Lending.LendBook)

    assert message =~
             ~s(scenario "unproduced": expects Datumo.Lending.BookAdded, which the slice doesn't produce)

    assert message =~ ~s(scenario "unproduced" is given BookReserved, which no slice)
    assert message =~ ~s(scenario "reads": a state change's scenario says `decide`)
    assert message =~ ~s(scenario "reads" is declared twice)
  end

  test "scenarios linked to another slice are refused" do
    error =
      assert_raise CompileError, fn ->
        compile(
          ~s(scenario "x" do\n decide %LendBook{}\n expect {:ok, _}\nend),
          String.replace(@lend, ~s("Lend book"), ~s("Lend a book"))
        )
      end

    assert error.description =~ ~s(has the scenarios of "Lend book")
  end

  test "a scenario without `expect` doesn't compile" do
    assert_raise CompileError, ~r/scenario "x" needs `expect`/, fn ->
      Code.compile_string("""
      defmodule Datumo.ModelScenariosTest.NoExpect do
        use Datumo.Model.Scenarios, slice: "Lend book"
        scenario "x" do
          decide %Datumo.Lending.LendBook{}
        end
      end
      """)
    end
  end

  test "scenarios round-trip through JSON, and diff/2 compares them with the reference" do
    model = Lending.__datumo_model__()
    json = model |> Model.to_map() |> Jason.encode!() |> Jason.decode!()
    back = Model.from_map(json)

    assert Model.diff(model, back) == []

    reference =
      update_in(json, ["chapters", Access.at(0), "slices", Access.at(0), "scenarios"], fn [
                                                                                            first,
                                                                                            second
                                                                                            | _
                                                                                          ] ->
        [
          Map.put(first, "then", ["BookLent", "BookAdded"]),
          Map.put(second, "error", "unknown_book"),
          %{"name" => "Only on the board", "given" => []}
        ]
      end)

    assert Model.diff(model, Model.from_map(reference)) == [
             {"Lend book",
              ~s(Lend book: scenario "A book lent can't be lent again": in the model, not in the reference)},
             {"Lend book",
              ~s(Lend book: scenario "A book never added can't be lent": error is "book_not_found" in the model, "unknown_book" in the reference)},
             {"Lend book",
              ~s(Lend book: scenario "An added book is lent": then is ["BookLent"] in the model, ["BookLent", "BookAdded"] in the reference)},
             {"Lend book",
              ~s(Lend book: scenario "Only on the board": in the reference, not in the model)}
           ]

    # A slice without scenarios in the code isn't compared: its tests are still plain tests.
    no_scenarios =
      update_in(model.chapters, fn [c] ->
        [%{c | slices: Enum.map(c.slices, &%{&1 | scenarios: nil, scenarios_module: nil})}]
      end)

    assert Model.diff(no_scenarios, Model.from_map(reference)) == []
  end
end
