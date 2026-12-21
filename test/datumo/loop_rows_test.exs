defmodule Datumo.LoopRowsTest.Identity do
  @behaviour Datumo.Identity
  @impl true
  def allowed?(%{roles: roles}, access), do: access in roles
  def allowed?(_actor, _access), do: false
  @impl true
  def audit(_actor), do: %{}
  @impl true
  def identify(_conn), do: nil
end

defmodule Datumo.LoopRowsTest.Model do
  use Datumo.Model, name: "Loop rows", identity: Datumo.LoopRowsTest.Identity

  alias Datumo.Jobs

  chapter "Jobs" do
    state_change "Request job" do
      command Jobs.RequestJob
      decider Jobs.RequestDecider
      produces Jobs.JobRequested
      access :member
    end

    # Its rows offer both actions; it shows only what "Request job" did.
    state_view "Open jobs" do
      read_model Jobs.JobsToDo, returns: :list, fields: [job_id: :string]
      reads [Jobs.JobRequested]
      access :member
    end

    state_change "Mark done" do
      command Jobs.MarkDone
      decider Jobs.DoneDecider
      produces Jobs.JobDone
      access :member
    end

    # Shows both: every row comes back to a view that shows the change.
    state_view "All jobs" do
      read_model Jobs.JobsToDo, returns: :list, fields: [job_id: :string]
      reads [Jobs.JobRequested, Jobs.JobDone]
      access :member
    end

    # No fields in the model: no row actions to check.
    state_view "Done jobs" do
      read_model Jobs.JobsToDo
      reads [Jobs.JobDone]
      access :member
    end
  end
end

defmodule Datumo.LoopRowsTest do
  use ExUnit.Case, async: true

  alias Datumo.Loop
  alias Datumo.LoopRowsTest.Model

  test "a view's rows lead to the state changes whose ids they have" do
    assert Loop.row_actions(Model, "Open jobs", [:job_id], %{roles: [:member]}) == [
             %{title: "Request job", fields: [:job_id], step: nil},
             %{title: "Mark done", fields: [:job_id], step: nil}
           ]

    assert Loop.row_actions(Model, "Open jobs", [:job_id], %{roles: []}) == []
    assert Loop.row_actions(Model, "Open jobs", [:other], :system) == []
  end

  test "an unknown view raises" do
    assert_raise ArgumentError, ~r/no state view "Mark done"/, fn ->
      Loop.row_actions(Model, "Mark done", [], :system)
    end
  end

  test "blind rows: a view whose rows offer an action it doesn't show the result of" do
    assert [{"Jobs", %{name: "Open jobs"}, "Mark done"}] =
             Loop.blind_rows(Model.__datumo_model__(), Model)
  end

  test "the :loop rule reports them, with the blind actions" do
    assert [{"Open jobs", message}] = Datumo.Rules.Loop.check(%Datumo.Rules{model: Model})
    assert message =~ ~s|its rows offer "Mark done" and come back here|
  end
end
