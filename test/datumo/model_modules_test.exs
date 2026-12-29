defmodule Datumo.ModelModulesTest do
  # The command and event modules the model derives from its lines, `own(…)`,
  # `one_of`, `validates_input` and `generated(v)` leaves (since 0.7.95).
  use ExUnit.Case, async: true

  alias Datumo.Model

  @moduletag :tmp_dir

  defp ns, do: "Datumo.ModelModulesTest.N#{System.unique_integer([:positive])}"

  defp model(ns, body) do
    """
    defmodule #{ns}.Model do
      use Datumo.Model, name: "Test"

      chapter "Courses" do
        #{body}
      end
    end
    """
  end

  @open_course """
  state_change "Open course" do
    command OpenCourse,
      course_id: generated("c1", :id),
      title: "Elixir 101",
      level: one_of("basic", ["basic", "advanced"]),
      capacity: 2

    event CourseOpened, course_id: tag("c1"), title: "Elixir 101", capacity: 2
  end
  """

  defp decider(ns, title \\ "OpenCourse", body \\ nil) do
    body =
      body ||
        """
          def execute(%OpenCourse{} = cmd, _state),
            do: {:ok, [%CourseOpened{course_id: cmd.course_id, title: cmd.title, capacity: cmd.capacity}]}
        """

    """
    defmodule #{ns}.Slices.#{title}.Decider do
      use Datumo.StateChange
      alias #{ns}.Slices.OpenCourse.{OpenCourse, CourseOpened}

      @impl true
      def query(_cmd), do: :none
      @impl true
      def initial_state, do: nil
      @impl true
      def apply_event(state, _event), do: state
      @impl true
    #{body}
    end
    """
  end

  # The app's files compiled together, as `mix compile` does: the decider
  # waits for the command the model defines.
  defp compile(dir, files) do
    paths =
      for {name, source} <- files do
        path = Path.join(dir, name)
        File.write!(path, source)
        path
      end

    # The protocol is consolidated in tests: an event's implementation warns.
    {result, _io} =
      ExUnit.CaptureIO.with_io(:stderr, fn ->
        Kernel.ParallelCompiler.compile(paths, return_diagnostics: true)
      end)

    result
  end

  defp slice(ns, title) do
    model = Module.concat(ns, "Model").__datumo_model__()
    Enum.find_value(Model.slices(model), fn {_, s} -> s.name == title && s end)
  end

  test "a short name: the model derives the module from the line", %{tmp_dir: dir} do
    ns = ns()

    assert {:ok, _, _} =
             compile(dir, [{"model.ex", model(ns, @open_course)}, {"decider.ex", decider(ns)}])

    command = Module.concat(ns, "Slices.OpenCourse.OpenCourse")
    event = Module.concat(ns, "Slices.OpenCourse.CourseOpened")

    slice = slice(ns, "Open course")
    assert slice.command.module == command
    assert slice.command.origin == :derived

    assert slice.command.fields == [
             course_id: :string,
             title: :string,
             level: :string,
             capacity: :integer
           ]

    assert slice.command.one_of == [level: ["basic", "advanced"]]
    assert [%{module: ^event, origin: :derived, tags: ["course"]}] = slice.produces

    assert command.__datumo_generated__() == [:course_id]
    assert %{course_id: id} = command.generated(:system)
    assert {:ok, _} = Ecto.UUID.cast(id)

    assert {:ok, %{title: "Elixir 101", level: "basic"}} =
             command.new(%{title: "Elixir 101", level: "basic", capacity: 2}, %{course_id: "c1"})

    assert {:error, changeset} =
             command.new(%{title: "x", level: "expert", capacity: 2}, %{course_id: "c1"})

    assert {:level, _} = List.keyfind(changeset.errors, :level, 0)

    assert %{"properties" => %{"level" => %{"enum" => ["basic", "advanced"]}}} =
             Datumo.Transport.command_schema(command)

    assert %{type: "CourseOpened", tags: ["course:c1"]} =
             Module.concat(Datumo.Event, event).to_event(
               struct(event, course_id: "c1", title: "x", capacity: 1)
             )

    # The JSON form keeps the origin and the closed list.
    model = Module.concat(ns, "Model").__datumo_model__()
    back = model |> Model.to_map() |> Jason.encode!() |> Jason.decode!() |> Model.from_map()
    [{_, again}] = for {_, s} = pair <- Model.slices(back), s.name == "Open course", do: pair
    assert again.command.origin == :derived
    assert again.command.one_of == [level: ["basic", "advanced"]]
    assert [%{origin: :derived}] = again.produces
  end

  test "a command line keeps its display name among its values", %{tmp_dir: dir} do
    ns = ns()

    named =
      String.replace(
        @open_course,
        "command OpenCourse,\n",
        "command OpenCourse,\n    name: \"Open a course\",\n"
      )

    assert {:ok, _, _} =
             compile(dir, [{"model.ex", model(ns, named)}, {"decider.ex", decider(ns)}])

    slice = slice(ns, "Open course")
    assert slice.command.name == "Open a course"
    refute Keyword.has_key?(slice.command.fields, :name)
    assert slice.command.story.values[:title] == "Elixir 101"
  end

  test "a command field called name says it with a marker", %{tmp_dir: dir} do
    ns = ns()

    named =
      String.replace(
        @open_course,
        "title: \"Elixir 101\",\n",
        "title: \"Elixir 101\",\n      name: typed(\"Ana\", :string),\n"
      )

    assert {:ok, _, _} =
             compile(dir, [{"model.ex", model(ns, named)}, {"decider.ex", decider(ns)}])

    slice = slice(ns, "Open course")
    assert slice.command.name == "OpenCourse"
    assert slice.command.fields[:name] == :string
    assert slice.command.story.values[:name] == "Ana"
  end

  test "own(…): the module is the app's, checked against the line", %{tmp_dir: dir} do
    ns = ns()

    own = """
    defmodule #{ns}.Slices.OpenCourse.OpenCourse do
      use Datumo.Command
      embedded_schema do
        field :course_id, :string
        field :title, :string
      end
    end
    """

    body = """
    state_change "Open course" do
      command own(OpenCourse), course_id: "c1", title: "Elixir 101", capacity: 2
      event CourseOpened, course_id: tag("c1"), title: "Elixir 101", capacity: 2
    end
    """

    {:error, errors, _} =
      compile(dir, [{"own.ex", own}, {"model.ex", model(ns, body)}, {"decider.ex", decider(ns)}])

    assert Enum.any?(errors, &(&1.message =~ "only in the model: capacity"))
  end

  test "validates_input: the changeset passes through the slice's Input", %{tmp_dir: dir} do
    ns = ns()

    input = """
    defmodule #{ns}.Slices.OpenCourse.Input do
      import Ecto.Changeset
      def validate(changeset), do: validate_number(changeset, :capacity, greater_than: 0)
      def generated(:title, _actor), do: "From the leaf"
    end
    """

    body = """
    state_change "Open course" do
      validates_input Input
      command OpenCourse, course_id: "c1", title: generated("Elixir 101"), capacity: 2
      event CourseOpened, course_id: tag("c1"), title: "Elixir 101", capacity: 2
    end
    """

    assert {:ok, _, _} =
             compile(dir, [
               {"input.ex", input},
               {"model.ex", model(ns, body)},
               {"decider.ex", decider(ns)}
             ])

    command = Module.concat(ns, "Slices.OpenCourse.OpenCourse")
    assert slice(ns, "Open course").input == Module.concat(ns, "Slices.OpenCourse.Input")
    assert command.generated(:system) == %{title: "From the leaf"}
    assert {:error, _} = command.new(%{course_id: "c1", capacity: 0}, %{title: "x"})
    assert {:ok, _} = command.new(%{course_id: "c1", capacity: 1}, %{title: "x"})
  end

  test "validates_input without the Input module: the model says so", %{tmp_dir: dir} do
    ns = ns()

    body = """
    state_change "Open course" do
      validates_input Input
      command OpenCourse, course_id: "c1", title: "Elixir 101", capacity: 2
      event CourseOpened, course_id: tag("c1"), title: "Elixir 101", capacity: 2
    end
    """

    {:error, errors, _} =
      compile(dir, [{"model.ex", model(ns, body)}, {"decider.ex", decider(ns)}])

    assert Enum.any?(errors, &(&1.message =~ "Input.validate/1 doesn't exist"))
  end

  test "a repeat names the original's module by its short name", %{tmp_dir: dir} do
    ns = ns()

    body =
      @open_course <>
        """
        repeats "Open course", as: "Another course" do
          command OpenCourse, course_id: "c2", title: "Phoenix", level: "advanced", capacity: 3
          event CourseOpened, course_id: "c2", title: "Phoenix", capacity: 3
        end
        """

    assert {:ok, _, _} =
             compile(dir, [{"model.ex", model(ns, body)}, {"decider.ex", decider(ns)}])

    model = Module.concat(ns, "Model").__datumo_model__()
    repeat = Enum.find_value(Model.steps(model), fn {_, s} -> s.name == "Another course" && s end)
    assert repeat.command.module == Module.concat(ns, "Slices.OpenCourse.OpenCourse")
  end

  test "a short name on a chapter's contract event is refused" do
    ns = ns()

    assert_raise ArgumentError, ~r/contract event in a chapter takes its full module name/, fn ->
      Code.compile_string(model(ns, ~s|event BookReserved, fields: [book_id: :string]|))
    end
  end

  test "source/4: the module as the model derives it" do
    {:ok, source} =
      Datumo.Model.Derive.source(
        :command,
        Courses.Slices.EnrollStudent.EnrollStudent,
        [course_id: "c1", student_id: {:"$datumo", :generated, "ana", [actor: :account_id]}],
        {Courses.Slices.EnrollStudent.Input, false}
      )

    assert source =~ "defmodule Courses.Slices.EnrollStudent.EnrollStudent do"
    assert source =~ "use Datumo.Command, generated: [:student_id]"
    assert source =~ "field :course_id, :string"
    assert source =~ "Datumo.Command.generated(actor, [student_id: {:actor, :account_id}])"
  end

  test "use Datumo.StateView: query/1 is the union the view's steps read", %{tmp_dir: dir} do
    ns = ns()

    read_model = """
    defmodule #{ns}.Slices.Catalogue.ReadModel do
      use Datumo.StateView
      @impl true
      def initial_state, do: []
      @impl true
      def apply_event(rows, %{"event_data" => d}), do: rows ++ [%{course_id: d["course_id"]}]
    end
    """

    body =
      @open_course <>
        """
        state_view "Catalogue" do
          reads Slices.OpenCourse.CourseOpened
          read_model Slices.Catalogue.ReadModel, rows: [[course_id: "c1"]]
        end
        """

    model =
      String.replace(
        model(ns, body),
        "use Datumo.Model",
        "alias #{ns}.Slices\n  use Datumo.Model"
      )

    assert {:ok, _, _} =
             compile(dir, [
               {"model.ex", model},
               {"decider.ex", decider(ns)},
               {"read_model.ex", read_model}
             ])

    assert %Datumo.Query{types: ["CourseOpened"]} =
             Module.concat(ns, "Slices.Catalogue.ReadModel").query(nil)
  end
end
