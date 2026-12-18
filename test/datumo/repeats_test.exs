defmodule Datumo.RepeatsTest do
  use ExUnit.Case, async: true

  alias Datumo.Model

  defp compile(body) do
    name = "Datumo.RepeatsTest.M#{System.unique_integer([:positive])}"

    [{module, _}] =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "Test"
        alias Datumo.Lending
        #{body}
      end
      """)

    module.__datumo_model__()
  end

  defp problems(body) do
    assert_raise(CompileError, fn -> compile(body) end).description
  end

  @lending """
  chapter "Lending" do
    state_change "Lend" do
      command Lending.LendBook
      decider Lending.Decider
      produces Lending.BookLent
    end

    state_view "Loans" do
      read_model Lending.Loans
      reads [Lending.BookLent]
    end
  end
  """

  defp model do
    compile(
      @lending <>
        """
        chapter "Focus" do
          repeats "Lend", as: "Lend from an action"
          repeats "Loans", as: "Loans after lending"
        end
        """
    )
  end

  test "a repeat is a step, not a slice" do
    m = model()

    assert for({_, s} <- Model.slices(m), do: s.name) == ["Lend", "Loans"]
    assert Model.all_slices(m) |> length() == 2

    assert for({c, s} <- Model.steps(m), do: {c, s.name}) == [
             {"Lending", "Lend"},
             {"Lending", "Loans"},
             {"Focus", "Lend from an action"},
             {"Focus", "Loans after lending"}
           ]

    assert [{"Focus", %{type: :repeat, repeats: "Lend"}}, {"Focus", %{repeats: "Loans"}}] =
             Model.repeats(m)
  end

  test "repeats go through JSON and back, in place" do
    map = Model.to_map(model())
    focus = Enum.find(map["chapters"], &(&1["name"] == "Focus"))

    assert focus["slices"] == [
             %{"name" => "Lend from an action", "type" => "repeat", "repeats" => "Lend"},
             %{"name" => "Loans after lending", "type" => "repeat", "repeats" => "Loans"}
           ]

    back = map |> Jason.encode!() |> Jason.decode!() |> Model.from_map()
    assert Model.to_map(back) == map
    assert Model.diff(model(), back) == []
  end

  test "diff compares repeats: title, original, chapter" do
    code = model()
    map = Model.to_map(code)

    reference =
      update_in(map["chapters"], fn chapters ->
        Enum.map(chapters, fn
          %{"name" => "Focus"} = c ->
            %{
              c
              | "slices" => [
                  %{"name" => "Lend from an action", "type" => "repeat", "repeats" => "Loans"},
                  %{"name" => "Lend again", "type" => "repeat", "repeats" => "Lend"}
                ]
            }

          c ->
            c
        end)
      end)
      |> Model.from_map()

    assert Model.diff(code, reference) == [
             {"Lend again", ~s(Lend again: repeats "Lend" in the reference, not in the model)},
             {"Lend from an action",
              ~s(Lend from an action: repeats "Lend" in the model, "Loans" in the reference)},
             {"Loans after lending",
              ~s(Loans after lending: repeats "Loans" in the model, not in the reference)}
           ]
  end

  test "a repeat names a live slice, under a title of its own" do
    message =
      problems(
        @lending <>
          """
          chapter "Focus" do
            repeats "Lend", as: "Loans"
            repeats "Return", as: "Return from an action"
            repeats "Lend from x", as: "Again"
            repeats "Old", as: "The old one"
          end
          chapter "Gone" do
            state_view "Old" do
              status :retired
            end
          end
          """
      )

    assert message =~ ~s(step "Loans" is declared twice)
    assert message =~ ~s(Focus / Return from an action: there's no slice "Return" to repeat)
    assert message =~ ~s(Focus / The old one: it repeats a retired slice)
  end

  test "a retired chapter (only tombstones) has no repeats" do
    message =
      problems(
        @lending <>
          """
          chapter "Gone" do
            state_view "Old" do
              status :retired
            end

            repeats "Loans", as: "Loans after the old way"
          end
          chapter "Focus" do
            repeats "Lend", as: "Lend from an action"
          end
          """
      )

    assert message =~ "Gone / Loans after the old way: a retired chapter (only tombstones)"
    refute message =~ "Lend from an action"
  end

  test "a repeat of a repeat names the original" do
    message =
      problems(
        @lending <>
          """
          chapter "Focus" do
            repeats "Lend", as: "Lend again"
            repeats "Lend again", as: "And again"
          end
          """
      )

    assert message =~ "Focus / And again: it repeats a repeat; name the original slice"
  end

  test "a repeat has a title and nothing else" do
    assert_raise ArgumentError, ~r/give the step's title, and only it/, fn ->
      compile(@lending <> ~s|chapter "F" do\n repeats "Lend", as: "X", access: :member\nend|)
    end

    assert_raise ArgumentError, ~r/inside a slice/, fn ->
      compile("""
      chapter "F" do
        state_view "Loans" do
          repeats "Lend", as: "X"
        end
      end
      """)
    end
  end
end
