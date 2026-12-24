# An event, a command and a decider for `Datumo.ExampleValuesTest`: the
# value rules (`Datumo.Rules.ExampleTypes`, `Datumo.Rules.ExampleEmails`).
defmodule Datumo.ExampleValuesTest.CourseOpened do
  @derive {Datumo.Event, type: "ExampleCourseOpened", tags: [:course_id]}
  defstruct [:course_id, :capacity, :opened_at, :extra, :contact]
end

defmodule Datumo.ExampleValuesTest.OpenCourse do
  use Datumo.Command

  embedded_schema do
    field(:course_id, :string)
    field(:capacity, :integer)
    field(:price, :decimal)
    field(:contact, :string)
  end
end

defmodule Datumo.ExampleValuesTest.Decider do
  use Datumo.StateChange

  @impl true
  def query(_cmd), do: Datumo.Query.types(["ExampleCourseOpened"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(state, _event), do: state
  @impl true
  def execute(_cmd, _state), do: {:ok, []}
end
