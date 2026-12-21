defmodule Datumo.AvailableTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Datumo.AvailableTest.{CourseOpened, Model}

  @ana %{role: :student, id: "ana"}
  @tea %{role: :teacher, id: "tea"}

  setup do
    {:ok, store} = Datumo.Store.Memory.start_link()
    Process.put(:available_store, store)
    {:ok, store: store}
  end

  defp open(store, course) do
    event = Datumo.Event.to_event(%CourseOpened{course_id: course})
    {:ok, _} = Datumo.Store.append(store, [event], {:none, 0})
  end

  defp written(store),
    do: Datumo.Store.read(store, Datumo.Query.types(["StudentEnrolled", "StudentLeft"]))

  describe "try" do
    test "says what the decider would, and writes nothing", %{store: store} do
      open(store, "c1")

      assert Model.try("Enrol", %{"course_id" => "c1"}, @ana) == :available
      assert Model.try("Enrol", %{"course_id" => "c2"}, @ana) == {:refused, :course_not_open}
      assert Model.try("Leave all courses", %{}, @ana) == {:refused, :not_enrolled}
      assert written(store) == []

      {:ok, _} = Model.execute("Enrol", %{"course_id" => "c1"}, @ana)
      assert Model.try("Enrol", %{"course_id" => "c1"}, @ana) == {:refused, :already_enrolled}
      assert Model.try("Leave all courses", %{}, @ana) == :available
    end

    test "accepting with nothing to write is nothing to do", %{store: store} do
      open(store, "c1")
      assert Model.try("Open course", %{"course_id" => "c1"}, @tea) == :nothing_to_do
      assert Model.try("Open course", %{"course_id" => "c2"}, @tea) == :available
    end

    test "with fields still empty, only an acceptance is sure; the rest is unknown" do
      assert Model.try("Enrol", %{}, @ana) == :unknown
      assert Model.try("Open course", %{}, @tea) == :available
    end

    test "a decider that raises is unknown, and logged" do
      log =
        capture_log(fn ->
          assert Model.try("Leave all courses", %{}, %{role: :student, id: "crash"}) == :unknown
        end)

      assert log =~ ~s("Leave all courses": the decider raised trying it)
    end

    test "a command that can't be built for the actor is unknown, and logged" do
      log =
        capture_log(fn ->
          assert Model.try("Leave all courses", %{}, %{role: :student}) == :unknown
        end)

      assert log =~ ~s("Leave all courses": its command can't be built for this actor)
    end

    test "the entry point's errors are as execute's" do
      assert Model.try("Enrol", %{"course_id" => "c1"}, @tea) == {:error, :forbidden}
      assert Model.try("Nope", %{}, @ana) == {:error, :unknown_slice}

      assert {:error, %Ecto.Changeset{}} =
               Model.try("Enrol", %{"course_id" => %{"not" => "a string"}}, @ana)
    end
  end

  describe "available" do
    test "every state change the actor may call, in model.ex order, with its status",
         %{store: store} do
      open(store, "c1")

      assert Model.available(@ana) == [
               %{title: "Enrol", status: :unknown, reason: nil, says: nil},
               %{
                 title: "Leave all courses",
                 status: :refused,
                 reason: :not_enrolled,
                 says: "You aren't in any course."
               }
             ]

      assert [%{title: "Open course", status: :available}] = Model.available(@tea)
      assert Model.available(%{role: :visitor}) == []
    end

    test "a refusal without words has no says" do
      assert [%{title: "Enrol", status: :refused, reason: :course_not_open, says: nil}] =
               Model.available(@ana, values: %{course_id: "c9"}, only: ["Enrol"])
    end

    test "a row's values: what makes sense for this row", %{store: store} do
      open(store, "c1")
      {:ok, _} = Model.execute("Enrol", %{"course_id" => "c1"}, @ana)

      assert [%{status: :refused, reason: :already_enrolled}, %{status: :available}] =
               Model.available(@ana, values: %{"course_id" => "c1"})

      assert [%{title: "Enrol", status: :available}] =
               Model.available(%{role: :student, id: "bea"},
                 values: %{course_id: "c1"},
                 only: ["Enrol"]
               )
    end
  end

  describe "the switch" do
    test "off unless the app turns it on; a module outside any app gets the defaults" do
      assert Datumo.Available.config(Model) == [
               enabled: false,
               actors: :all,
               show_refused: false,
               row_cap: 20
             ]

      refute Datumo.Available.on?(Model, @ana)
    end

    test "on for the actors the app names" do
      on = [enabled: true, actors: [:student]]

      assert Datumo.Available.on?(Model, @ana, on)
      refute Datumo.Available.on?(Model, @tea, on)
      refute Datumo.Available.on?(Model, :system, on)
      assert Datumo.Available.on?(Model, @tea, enabled: true, actors: :all)
    end
  end
end
