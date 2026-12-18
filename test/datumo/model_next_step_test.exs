defmodule Datumo.ModelNextStepTest.Shelf do
  @behaviour Datumo.StateView

  @impl true
  def query(_args), do: Datumo.Query.types(["BookAdded"])
  @impl true
  def initial_state, do: []
  # A book titled "Lent" is out: its next step is to return it.
  @impl true
  def apply_event(rows, %{"event_data" => d}) do
    step = if d["title"] == "Lent", do: "Return book", else: "Lend book"
    rows ++ [%{book_id: d["book_id"], next_step: step}]
  end
end

defmodule Datumo.ModelNextStepTest do
  use ExUnit.Case, async: true

  alias Datumo.Model

  defmodule ShelfScenarios do
    use Datumo.Model.Scenarios, slice: "Shelf"

    scenario "A book in leads to lending it, one out to its return" do
      given [
        %Datumo.Lending.BookAdded{book_id: "b1", title: "Dune"},
        %Datumo.Lending.BookAdded{book_id: "b2", title: "Lent"}
      ]

      read nil

      expect [
        %{book_id: "b1", next_step: "Lend book"},
        %{book_id: "b2", next_step: "Return book"}
      ]
    end
  end

  defp compile(opts) do
    name = "Datumo.ModelNextStepTest.M#{System.unique_integer([:positive])}"

    [{module, _}] =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "Test"

        produced_elsewhere Datumo.Lending.BookAdded

        chapter "Books" do
          state_view "Shelf" do
            read_model Datumo.ModelNextStepTest.Shelf#{opts}
            reads [Datumo.Lending.BookAdded]
            scenarios Datumo.ModelNextStepTest.ShelfScenarios
          end
        end
      end
      """)

    module
  end

  @shape ~s|, returns: :list, fields: [book_id: :string, next_step: :string]|

  defp slice(module), do: module.__datumo_model__() |> Model.slices() |> hd() |> elem(1)

  test "declared, kept on the read model and to JSON and back" do
    model = compile(@shape <> ", next_step: :next_step")
    assert slice(model).read_model.next_step == :next_step

    map = Model.to_map(model.__datumo_model__())
    [%{"slices" => [s]}] = map["chapters"]
    assert s["read_model"]["next_step"] == "next_step"
    assert map |> Jason.encode!() |> Jason.decode!() |> Model.from_map() |> Model.to_map() == map
  end

  test "checked: one of the fields, a string" do
    for {opts, says} <- [
          {@shape <> ", next_step: :step",
           "`next_step: :step` is one of its `fields:`, of type :string"},
          {", returns: :list, fields: [book_id: :string, next_step: :integer], next_step: :next_step",
           "of type :string"},
          {@shape <> ", next_step: \"next_step\"", "`next_step:` is a field's name"},
          {", next_step: :next_step", "and it has none"}
        ] do
      message = assert_raise(CompileError, fn -> compile(opts) end).description
      assert message =~ says
    end
  end

  test "the view's next steps: the slices its scenarios name, in order" do
    model = compile(@shape <> ", next_step: :next_step")
    assert Model.next_steps(model, "Shelf") == ["Lend book", "Return book"]
    assert model.next_steps("Shelf") == ["Lend book", "Return book"]
    assert model.next_steps("Nothing") == []
    assert compile(@shape).next_steps("Shelf") == []
  end

  test "a scenario whose next step names no slice of the model fails" do
    model = compile(@shape <> ", next_step: :next_step")
    s = slice(model)
    name = hd(s.scenarios).name

    assert {:ok, _} = Datumo.Model.Test.check(model, s, name, steps: ["Lend book", "Return book"])

    assert {:error, message} = Datumo.Model.Test.check(model, s, name, steps: ["Lend book"])
    assert message =~ ~s|next_step is "Return book", which isn't a slice of the model|
  end
end
