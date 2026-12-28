defmodule Datumo.ModelDerivedTest do
  # A slice's decider and scenarios by its title, inline scenarios, and the
  # refusal words a scenario `says:` (since 0.7.87).
  use ExUnit.Case, async: true

  alias Datumo.Model

  defp ns, do: "Datumo.ModelDerivedTest.N#{System.unique_integer([:positive])}"

  defp decider(ns) do
    """
    defmodule #{ns}.Slices.LendBook.Decider do
      use Datumo.StateChange
      defdelegate query(cmd), to: Datumo.Lending.Decider
      defdelegate initial_state(), to: Datumo.Lending.Decider
      defdelegate apply_event(state, event), to: Datumo.Lending.Decider
      defdelegate execute(cmd, state), to: Datumo.Lending.Decider
    end
    """
  end

  defp model(ns, slice) do
    """
    defmodule #{ns}.Model do
      use Datumo.Model, name: "Test"

      chapter "Lending" do
        state_change "Lend book" do
          command Datumo.Lending.LendBook
          produces Datumo.Lending.BookLent
          #{slice}
        end
      end

      produced_elsewhere [Datumo.Lending.BookAdded]
    end
    """
  end

  defp built(ns), do: Module.concat(ns, "Model").__datumo_model__()

  defp lend_book(ns),
    do: Enum.find_value(Model.slices(built(ns)), fn {_, s} -> s.name == "Lend book" && s end)

  test "derived_module/3: the model's namespace, Slices, the title, the part" do
    assert Model.derived_module(Courses.Model, "Open course", "Decider") ==
             Courses.Slices.OpenCourse.Decider

    assert Model.derived_module(Namu.Model, "Añadir lote ABRAE", "Scenarios") ==
             Namu.Slices.AnadirLoteABRAE.Scenarios
  end

  test "a slice without `decider` or `scenarios` has them by its title" do
    ns = ns()

    Code.compile_string("""
    #{decider(ns)}

    defmodule #{ns}.Slices.LendBook.Scenarios do
      use Datumo.Model.Scenarios, slice: "Lend book"
      alias Datumo.Lending.LendBook

      scenario "A book never added can't be lent" do
        decide %LendBook{loan_id: "l1", book_id: "b9", member_id: "m1"}
        expect {:error, :book_not_found}
      end
    end

    #{model(ns, "")}
    """)

    slice = lend_book(ns)
    assert slice.decider == Module.concat(ns, "Slices.LendBook.Decider")
    assert slice.scenarios_module == Module.concat(ns, "Slices.LendBook.Scenarios")
    assert [%{name: "A book never added can't be lent"}] = slice.scenarios
  end

  test "no scenarios module by the title: the slice has no scenarios" do
    ns = ns()
    Code.compile_string(decider(ns) <> model(ns, ""))

    slice = lend_book(ns)
    assert slice.scenarios == nil
    assert slice.scenarios_module == nil
  end

  test "no decider by the title: the model says which module it looked for" do
    ns = ns()

    error =
      assert_raise CompileError, fn -> Code.compile_string(model(ns, "")) end

    assert error.description =~ "#{ns}.Slices.LendBook.Decider doesn't exist"
    assert error.description =~ "the decider by the slice's title"
  end

  test "an explicit line still names another module" do
    ns = ns()

    Code.compile_string(model(ns, "decider Datumo.Lending.Decider"))

    assert lend_book(ns).decider == Datumo.Lending.Decider
  end

  test "inline scenarios: the module by the title, the command and events aliased" do
    ns = ns()

    Code.compile_string(
      decider(ns) <>
        model(ns, """
        scenarios do
          scenario "An added book is lent" do
            given [%Datumo.Lending.BookAdded{book_id: "b1", title: "Dune"}]
            decide %LendBook{loan_id: "l1", book_id: "b1", member_id: "m1"}
            expect {:ok, [%BookLent{loan_id: "l1", book_id: "b1"}]}
          end

          scenario "A book never added can't be lent" do
            decide %LendBook{loan_id: "l1", book_id: "b9", member_id: "m1"}
            expect {:error, :book_not_found}, says: "There's no such book."
          end
        end
        """)
    )

    slice = lend_book(ns)
    module = Module.concat(ns, "Slices.LendBook.Scenarios")
    assert slice.scenarios_module == module
    assert %{slice: "Lend book"} = module.__datumo_scenarios__()
    assert length(slice.scenarios) == 2

    model = built(ns)
    assert Datumo.Vocabulary.message(model, slice, :book_not_found) == "There's no such book."
  end

  test "`says:` gives a refusal its words; a reason has one sentence in a slice" do
    ns = ns()

    Code.compile_string(
      decider(ns) <>
        model(ns, """
        scenarios do
          scenario "Never added" do
            decide %LendBook{loan_id: "l1", book_id: "b9", member_id: "m1"}
            expect {:error, :book_not_found}, says: "There's no such book."
          end

          scenario "Never added, another member" do
            decide %LendBook{loan_id: "l2", book_id: "b9", member_id: "m2"}
            expect {:error, :book_not_found}
          end
        end
        """)
    )

    slice = lend_book(ns)
    assert slice.refusals == [book_not_found: "There's no such book."]
    assert Enum.map(slice.scenarios, & &1.says) == ["There's no such book.", nil]

    ns = ns()

    error =
      assert_raise CompileError, fn ->
        Code.compile_string(
          decider(ns) <>
            model(ns, """
            scenarios do
              scenario "One" do
                decide %LendBook{loan_id: "l1", book_id: "b9", member_id: "m1"}
                expect {:error, :book_not_found}, says: "No such book."
              end

              scenario "Two" do
                decide %LendBook{loan_id: "l2", book_id: "b9", member_id: "m2"}
                expect {:error, :book_not_found}, says: "We don't have it."
              end
            end
            """)
        )
      end

    assert error.description =~ "scenarios say :book_not_found in different words"
  end

  test "the refusal check holds once a scenario says words, with no vocabulary" do
    ns = ns()

    Code.compile_string(
      decider(ns) <>
        model(ns, """
        scenarios do
          scenario "Never added" do
            decide %LendBook{loan_id: "l1", book_id: "b9", member_id: "m1"}
            expect {:error, :book_not_found}, says: "There's no such book."
          end

          scenario "Lent already" do
            given [%BookLent{loan_id: "l0", book_id: "b9", member_id: "m0"}]
            decide %LendBook{loan_id: "l1", book_id: "b9", member_id: "m1"}
            expect {:error, :book_already_lent}
          end
        end
        """)
    )

    rules = %Datumo.Rules{model: Module.concat(ns, "Model")}

    assert [{"Lend book", text}] = Datumo.Rules.RefusalMessages.check(rules)
    assert text =~ ":book_already_lent has no words"
    assert text =~ "says:"
  end

  test "`says:` belongs to a refusal" do
    assert_raise CompileError, ~r/`says:` the words for a refusal/, fn ->
      Code.compile_string("""
      defmodule Datumo.ModelDerivedTest.SaysOk do
        use Datumo.Model.Scenarios, slice: "Lend book"

        scenario "x" do
          decide %Datumo.Lending.LendBook{}
          expect {:ok, _}, says: "Lent."
        end
      end
      """)
    end
  end

  test "says and line round-trip through JSON" do
    ns = ns()

    Code.compile_string(
      decider(ns) <>
        model(ns, """
        scenarios do
          scenario "Never added" do
            decide %LendBook{loan_id: "l1", book_id: "b9", member_id: "m1"}
            expect {:error, :book_not_found}, says: "There's no such book."
          end
        end
        """)
    )

    model = built(ns)

    assert model |> Model.to_map() |> Jason.encode!() |> Jason.decode!() |> Model.from_map() ==
             model

    [scenario] = lend_book(ns).scenarios
    assert scenario.says == "There's no such book."
    assert is_integer(scenario.line)
  end

  # Why a step refuses (since 0.7.108): `because:`, beside `says:`.
  test "`because:` says why a step refuses, one wording per reason, through JSON and the diagram" do
    ns = ns()

    Code.compile_string(
      decider(ns) <>
        model(ns, """
        scenarios do
          scenario "Never added" do
            decide %LendBook{loan_id: "l1", book_id: "b9", member_id: "m1"}

            expect {:error, :book_not_found},
              says: "There's no such book.",
              because: "no BookAdded with that book_id"
          end

          scenario "Never added, another member" do
            decide %LendBook{loan_id: "l2", book_id: "b9", member_id: "m2"}
            expect {:error, :book_not_found}, says: "There's no such book."
          end
        end
        """)
    )

    slice = lend_book(ns)

    assert Enum.map(slice.scenarios, & &1.because) == ["no BookAdded with that book_id", nil]
    assert slice.refusals == [book_not_found: "There's no such book."]

    model = built(ns)

    assert model |> Model.to_map() |> Jason.encode!() |> Jason.decode!() |> Model.from_map() ==
             model

    html = model |> Datumo.Model.Diagram.html() |> IO.iodata_to_binary()
    assert html =~ ~s(<span class="because">because no BookAdded with that book_id</span>)

    ns = ns()

    error =
      assert_raise CompileError, fn ->
        Code.compile_string(
          decider(ns) <>
            model(ns, """
            scenarios do
              scenario "One" do
                decide %LendBook{loan_id: "l1", book_id: "b9", member_id: "m1"}
                expect {:error, :book_not_found}, says: "No such book.", because: "never added"
              end

              scenario "Two" do
                decide %LendBook{loan_id: "l2", book_id: "b9", member_id: "m2"}
                expect {:error, :book_not_found}, says: "No such book.", because: "removed"
              end
            end
            """)
        )
      end

    assert error.description =~ "scenarios give :book_not_found different `because:`"
  end

  test "`because:` comes with `says:`, and nothing else is an option" do
    for opts <- [
          ~s(because: "never added"),
          ~s(says: "No.", why: "x"),
          ~s(says: "No.", because: "")
        ] do
      assert_raise CompileError,
                   ~r/the options are `says: "…"` and an optional `because: "…"`/,
                   fn ->
                     Code.compile_string("""
                     defmodule Datumo.ModelDerivedTest.Because#{System.unique_integer([:positive])} do
                       use Datumo.Model.Scenarios, slice: "Lend book"

                       scenario "x" do
                         decide %Datumo.Lending.LendBook{}
                         expect {:error, :book_not_found}, #{opts}
                       end
                     end
                     """)
                   end
    end
  end
end
