# The model Datumo.AvailableTest tries: a small school, where a teacher
# opens courses and a student enrols and leaves.
defmodule Datumo.AvailableTest.CourseOpened do
  @derive {Datumo.Event, type: "CourseOpened", tags: [:course_id]}
  defstruct [:course_id]
end

defmodule Datumo.AvailableTest.StudentEnrolled do
  @derive {Datumo.Event, type: "StudentEnrolled", tags: [:course_id, :student_id]}
  defstruct [:course_id, :student_id]
end

defmodule Datumo.AvailableTest.StudentLeft do
  @derive {Datumo.Event, type: "StudentLeft", tags: [:student_id]}
  defstruct [:student_id]
end

defmodule Datumo.AvailableTest.OpenCourse do
  use Datumo.Command

  embedded_schema do
    field(:course_id, :string)
  end
end

defmodule Datumo.AvailableTest.Enrol do
  use Datumo.Command, generated: [:student_id]

  embedded_schema do
    field(:course_id, :string)
    field(:student_id, :string)
  end

  def generated(%{id: id}), do: %{student_id: id}
  def generated(_), do: %{}
end

defmodule Datumo.AvailableTest.LeaveAll do
  use Datumo.Command, generated: [:student_id]

  embedded_schema do
    field(:student_id, :string)
  end

  # Only for a student with an id: anyone else makes it raise.
  def generated(%{id: id}), do: %{student_id: id}
end

defmodule Datumo.AvailableTest.OpenDecider do
  use Datumo.StateChange

  alias Datumo.AvailableTest.CourseOpened

  @impl true
  def query(cmd),
    do: Datumo.Query.types(["CourseOpened"]) |> Datumo.Query.tags(["course:#{cmd.course_id}"])

  @impl true
  def initial_state, do: false

  @impl true
  def apply_event(_, _), do: true

  # Opening an open course is nothing to do.
  @impl true
  def execute(_cmd, true), do: {:ok, []}
  def execute(cmd, false), do: {:ok, [%CourseOpened{course_id: cmd.course_id}]}
end

defmodule Datumo.AvailableTest.EnrolDecider do
  use Datumo.StateChange

  alias Datumo.AvailableTest.StudentEnrolled

  @impl true
  def query(cmd),
    do:
      Datumo.Query.types(["CourseOpened", "StudentEnrolled"])
      |> Datumo.Query.tags(["course:#{cmd.course_id}"])

  @impl true
  def initial_state, do: %{open: false, students: []}

  @impl true
  def apply_event(s, %{"event_type" => "CourseOpened"}), do: %{s | open: true}

  def apply_event(s, %{"event_type" => "StudentEnrolled", "event_data" => d}),
    do: %{s | students: [d["student_id"] | s.students]}

  @impl true
  def execute(_cmd, %{open: false}), do: {:error, :course_not_open}

  def execute(cmd, s) do
    if cmd.student_id in s.students,
      do: {:error, :already_enrolled},
      else: {:ok, [%StudentEnrolled{course_id: cmd.course_id, student_id: cmd.student_id}]}
  end
end

defmodule Datumo.AvailableTest.LeaveDecider do
  use Datumo.StateChange

  alias Datumo.AvailableTest.StudentLeft

  @impl true
  def query(cmd),
    do:
      Datumo.Query.types(["StudentEnrolled", "StudentLeft"])
      |> Datumo.Query.tags(["student:#{cmd.student_id}"])

  @impl true
  def initial_state, do: 0

  @impl true
  def apply_event(n, %{"event_type" => "StudentEnrolled"}), do: n + 1
  def apply_event(_, %{"event_type" => "StudentLeft"}), do: 0

  @impl true
  def execute(cmd, n) do
    cond do
      cmd.student_id == "crash" -> raise "boom"
      n == 0 -> {:error, :not_enrolled}
      true -> {:ok, [%StudentLeft{student_id: cmd.student_id}]}
    end
  end
end

defmodule Datumo.AvailableTest.Course do
  @behaviour Datumo.StateView

  @impl true
  def query(_args), do: Datumo.Query.types(["CourseOpened"])

  @impl true
  def initial_state, do: []

  @impl true
  def apply_event(ids, %{"event_data" => d}), do: [d["course_id"] | ids]

  @impl true
  def project(ids, %{"course_id" => id}), do: if(id in ids, do: %{"course_id" => id})
  def project(_ids, _args), do: nil
end

defmodule Datumo.AvailableTest.MyCourses do
  @behaviour Datumo.StateView

  @impl true
  def query(_args), do: Datumo.Query.types(["StudentEnrolled"])

  @impl true
  def initial_state, do: []

  @impl true
  def apply_event(rows, %{"event_data" => d}), do: [d | rows]

  @impl true
  def project(rows, %{student_id: id}), do: Enum.filter(rows, &(&1["student_id"] == id))

  @impl true
  def scope(%{id: id}), do: %{student_id: id}
end

defmodule Datumo.AvailableTest.Identity do
  @behaviour Datumo.Identity
  @impl true
  def allowed?(%{role: role}, access), do: access == role
  def allowed?(_actor, _access), do: false
  @impl true
  def audit(%{id: id}), do: %{"id" => id}
  def audit(_), do: %{}
  @impl true
  def identify(conn) do
    case {Plug.Conn.get_req_header(conn, "x-role"), Plug.Conn.get_req_header(conn, "x-id")} do
      {[role], [id]} -> %{role: String.to_existing_atom(role), id: id}
      _ -> nil
    end
  end
end

# The test's store: its own (async tests), or the one a test shares with the
# servers it starts, which run in other processes.
defmodule Datumo.AvailableTest.Store do
  def get, do: Process.get(:available_store) || :persistent_term.get({__MODULE__, :shared}, nil)
end

defmodule Datumo.AvailableTest.Model do
  use Datumo.Model,
    name: "School",
    store: {Datumo.AvailableTest.Store, :get, []},
    identity: Datumo.AvailableTest.Identity

  alias Datumo.AvailableTest, as: T

  vocabulary do
    message :not_enrolled, "You aren't in any course."
  end

  chapter "Courses" do
    state_change "Open course" do
      command T.OpenCourse
      decider T.OpenDecider
      produces T.CourseOpened
      access :teacher
    end

    state_view "Course" do
      read_model T.Course, returns: :one, args: [course_id: :string]
      reads [T.CourseOpened]
      access :teacher
    end

    state_change "Enrol" do
      command T.Enrol
      decider T.EnrolDecider
      produces T.StudentEnrolled
      access :student
    end

    state_view "My courses" do
      read_model T.MyCourses
      reads [T.StudentEnrolled]
      access :student
    end

    state_change "Leave all courses" do
      command T.LeaveAll
      decider T.LeaveDecider
      produces T.StudentLeft
      access :student
    end
  end
end
