defmodule Datumo.ModelShapeTest.Catalogue do
  @behaviour Datumo.StateView

  @impl true
  def query(_args), do: Datumo.Query.types(["BookAdded"])
  @impl true
  def initial_state, do: []
  @impl true
  def apply_event(rows, %{"event_data" => d}),
    do: rows ++ [%{:book_id => d["book_id"], "title" => d["title"], :added_on => "2026-12-01"}]
end

defmodule Datumo.ModelShapeTest do
  use ExUnit.Case, async: true

  alias Datumo.Model
  alias Datumo.Model.{Element, Shape}

  defmodule CatalogueScenarios do
    use Datumo.Model.Scenarios, slice: "Catalogue"

    scenario "Every book added, a row" do
      given [%Datumo.Lending.BookAdded{book_id: "b1", title: "Dune"}]
      read nil
      expect [%{book_id: "b1"}]
    end
  end

  defp compile(opts, extra \\ "") do
    name = "Datumo.ModelShapeTest.M#{System.unique_integer([:positive])}"

    [{module, _}] =
      Code.compile_string("""
      defmodule #{name} do
        use Datumo.Model, name: "Test"

        produced_elsewhere Datumo.Lending.BookAdded

        chapter "Books" do
          state_view "Catalogue" do
            read_model Datumo.ModelShapeTest.Catalogue#{opts}
            reads [Datumo.Lending.BookAdded]
            scenarios Datumo.ModelShapeTest.CatalogueScenarios
            #{extra}
          end
        end
      end
      """)

    module
  end

  defp slice(module), do: module.__datumo_model__() |> Model.slices() |> hd() |> elem(1)

  defp problems(opts),
    do: assert_raise(CompileError, fn -> compile(opts) end).description

  @shape ~s|, returns: :list, fields: [book_id: :string, title: :string, added_on: :date], args: [member_id: :string]|

  describe "declared" do
    test "kept on the read model, and to JSON and back" do
      model = compile(@shape <> ~s|, labels: [added_on: "Added"]|)
      rm = slice(model).read_model

      assert rm.returns == :list
      assert rm.fields == [book_id: :string, title: :string, added_on: :date]
      assert rm.args == [member_id: :string]
      assert rm.labels == [added_on: "Added"]

      map = Model.to_map(model.__datumo_model__())
      assert map["datumo_model"] == 2
      [%{"slices" => [s]}] = map["chapters"]
      assert s["read_model"]["returns"] == "list"
      assert s["read_model"]["args"] == [%{"name" => "member_id", "type" => "string"}]

      back = map |> Jason.encode!() |> Jason.decode!() |> Model.from_map()
      assert Model.to_map(back) == map
    end

    test "checked: returns, fields without returns, args, labels against the fields" do
      assert problems(", returns: :many") =~ "`returns:` is :list or :one, not :many"
      assert problems(", fields: [a: :string]") =~ "it needs `returns: :list` or `:one`"
      assert problems(", returns: :one, args: [a: :text]") =~ "`args:` a has the type :text"

      assert problems(~s|, returns: :one, fields: [a: :string], labels: [b: "B"]|) =~
               "`labels:` names :b, not a field"
    end
  end

  describe "the scenarios check it" do
    test "a view that fits passes" do
      m = compile(@shape)
      [scenario] = slice(m).scenarios
      assert {:ok, [_]} = Datumo.Model.Test.check(m, slice(m), scenario.name)
    end

    test "one that doesn't fails, saying how" do
      m = compile(", returns: :list, fields: [book_id: :integer]")
      assert {:error, message} = Datumo.Model.Test.check(m, slice(m), "Every book added, a row")
      assert message =~ "the view doesn't fit the read model's shape"
      assert message =~ ~s|row 1: book_id is "b1", not :integer|

      m = compile(", returns: :list, fields: [isbn: :string, pages: :integer]")
      assert {:error, message} = Datumo.Model.Test.check(m, slice(m), "Every book added, a row")
      assert message =~ "row 1 has none of the fields isbn, pages"

      m = compile(", returns: :one, fields: [book_id: :string]")
      assert {:error, message} = Datumo.Model.Test.check(m, slice(m), "Every book added, a row")
      assert message =~ "returns: :one is a map or nil"
    end
  end

  describe "rows of more than one kind" do
    test "a field a row doesn't have is nil" do
      list = %Element{returns: :list, fields: [usuario_id: :string, invitacion_id: :string]}
      assert Shape.problems(list, [%{usuario_id: "u1"}, %{"invitacion_id" => "i1"}]) == []
      assert Shape.problems(list, [%{usuario_id: 1}]) == ["row 1: usuario_id is 1, not :string"]

      assert Shape.problems(list, [%{otro: "x"}]) == [
               "row 1 has none of the fields usuario_id, invitacion_id"
             ]
    end
  end

  describe "Shape.problems/2" do
    @one %Element{
      returns: :one,
      fields: [n: :integer, on: :utc_datetime, tags: {:array, :string}]
    }

    test "nil, string keys, ISO strings and nil values fit" do
      assert Shape.problems(@one, nil) == []
      assert Shape.problems(@one, %{"n" => 1, "on" => "2026-12-01T10:00:00Z", tags: nil}) == []
      assert Shape.problems(%Element{returns: nil}, :anything) == []
    end

    test "a value of another type" do
      assert Shape.problems(@one, %{n: "1", on: "yesterday", tags: [1]}) == [
               ~s|the view: n is "1", not :integer|,
               ~s|the view: on is "yesterday", not :utc_datetime|,
               ~s|the view: tags is [1], not {:array, :string}|
             ]
    end
  end

  describe "the transports" do
    test "OpenAPI and MCP describe the view's answer and arguments" do
      s = slice(compile(@shape))

      assert %{"type" => "array", "items" => %{"properties" => props}} =
               Datumo.Transport.view_schema(s)

      assert props["added_on"] == %{"type" => "string", "format" => "date"}

      assert Datumo.Transport.args_schema(s) == %{
               "type" => "object",
               "properties" => %{"member_id" => %{"type" => "string"}}
             }

      assert Datumo.Transport.view_schema(slice(compile(""))) == %{}
      assert Datumo.Transport.args_schema(slice(compile(""))) == nil
    end
  end

  describe "the generators" do
    test "gen.state_view writes the shape; gen.shape replaces it, other options kept" do
      {:ok, shape} = Datumo.Gen.parse_shape("list", "book_id:string title:string", nil)

      assert shape == %{
               returns: :list,
               fields: [book_id: :string, title: :string],
               args: nil,
               next_step: nil
             }

      {:ok, stepped} = Datumo.Gen.parse_shape("list", "book_id:string step:string", nil, "step")
      assert stepped.next_step == :step
      assert Datumo.Gen.shape_opts(stepped) =~ ", next_step: :step"
      assert {:error, _} = Datumo.Gen.parse_shape("list", "book_id:string", nil, "step")
      assert {:error, _} = Datumo.Gen.parse_shape(nil, "a:string", nil)
      assert {:error, _} = Datumo.Gen.parse_shape("one", "a:string:tag", nil)

      source = """
      defmodule Shop.Model do
        use Datumo.Model, name: "Shop"

        chapter "Books" do
          state_view "Catalogue" do
            read_model Slices.Catalogue.ReadModel, name: "Books", returns: :one, fields: [a: :string]
            reads [BookAdded]
          end
        end
      end
      """

      {:ok, source} =
        Datumo.Gen.Edit.set_read_model_shape(
          source,
          "Catalogue",
          String.trim_leading(Datumo.Gen.shape_opts(shape), ", ")
        )

      assert source =~
               ~s|read_model Slices.Catalogue.ReadModel,\n        name: "Books",\n        returns: :list,\n        fields: [book_id: :string, title: :string]|
    end
  end
end
