defmodule Datumo.LoopLandingTest.Identity do
  @behaviour Datumo.Identity
  @impl true
  def allowed?(%{roles: roles}, access), do: access in roles
  def allowed?(_actor, _access), do: false
  @impl true
  def audit(_actor), do: %{}
  @impl true
  def identify(_conn), do: nil
end

defmodule Datumo.LoopLandingTest.Model do
  use Datumo.Model, name: "Loop landing", identity: Datumo.LoopLandingTest.Identity

  alias Datumo.Jobs

  # Earlier in the model, another chapter's view also shows a request.
  chapter "Reports" do
    state_view "Requests" do
      read_model Jobs.JobsToDo
      reads [Jobs.JobRequested]
      access :member
    end
  end

  chapter "Jobs" do
    state_change "Request job" do
      command Jobs.RequestJob
      decider Jobs.RequestDecider
      produces Jobs.JobRequested
      access :member
    end

    state_view "Jobs to do" do
      read_model Jobs.JobsToDo
      reads [Jobs.JobRequested, Jobs.JobDone]
    end

    automation "Do job" do
      processor Jobs.Worker, name: "Worker"
      todo "Jobs to do"
      command Jobs.MarkDone
      decider Jobs.DoneDecider
      produces Jobs.JobDone
    end

    state_view "Done jobs" do
      read_model Jobs.JobsToDo
      reads [Jobs.JobDone]
      access :member
    end

    state_view "All jobs" do
      read_model Jobs.JobsToDo
      reads [Jobs.JobDone]
      access :clerk
    end

    # Anyone signed in may join; joining can make them a member.
    state_change "Join" do
      command Jobs.RequestJob
      decider Jobs.RequestDecider
      produces Jobs.JobRequested
      access :signed_in
    end
  end
end

defmodule Datumo.LoopLandingTest.StoryModel do
  use Datumo.Model, name: "Loop story", identity: Datumo.LoopLandingTest.Identity

  alias Datumo.Jobs

  # An overview first in the model; the story tells "My jobs" right after
  # the request, and the overview again after joining.
  chapter "Jobs" do
    state_view "Overview" do
      read_model Jobs.JobsToDo
      reads [Jobs.JobRequested]
      access :member
    end

    state_change "Request job" do
      command Jobs.RequestJob
      decider Jobs.RequestDecider
      produces Jobs.JobRequested
      access :member
    end

    state_view "My jobs" do
      read_model Jobs.JobsToDo
      reads [Jobs.JobRequested]
      access :member
    end

    state_change "Join" do
      command Jobs.RequestJob
      decider Jobs.RequestDecider
      produces Jobs.JobRequested
      access :member
    end

    repeats "Overview", as: "Overview after joining"
  end
end

defmodule Datumo.LoopLandingTest do
  use ExUnit.Case, async: true

  alias Datumo.Loop
  alias Datumo.LoopLandingTest.Model

  @member %{roles: [:member]}
  @clerk %{roles: [:clerk]}
  @values %{"job_id" => "j1"}

  defp landing(title, actor, opts \\ []),
    do: Loop.landing(Model, title, actor, Keyword.put_new(opts, :values, @values))

  test "the landing views: the action's own chapter first, then the model's order" do
    assert Model.__datumo_model__()
           |> Loop.landing_views("Request job")
           |> Enum.map(& &1.name) == ["Done jobs", "All jobs", "Requests"]

    assert Loop.landing_views(Model.__datumo_model__(), "Nope") == []
  end

  test "no origin: the first view the actor may read, with the values" do
    assert landing("Request job", @member) == {:view, "Done jobs", @values}
    assert landing("Request job", @clerk) == {:view, "All jobs", @values}
  end

  test "an origin that shows the change wins" do
    assert landing("Request job", @member, origin: ["Requests"]) == :origin
  end

  test "an origin that doesn't show the change gives way to a view that does" do
    assert landing("Request job", @member, origin: ["Jobs to do"]) ==
             {:view, "Done jobs", @values}
  end

  test "only views the renderer can show count" do
    assert landing("Request job", @member, shows?: &(&1 == "Requests")) ==
             {:view, "Requests", @values}
  end

  test "nothing to show: back where they came from, else the home" do
    nothing = fn _ -> false end
    assert landing("Request job", @member, shows?: nothing, origin: []) == :origin
    assert landing("Request job", @member, shows?: nothing) == :home
  end

  test "an action that can give the caller a role: the view the model says they'll read" do
    assert landing("Join", %{roles: []}) == {:view, "Done jobs", @values}
  end

  test "an unknown state change raises" do
    assert_raise ArgumentError, ~r/no state change "Done jobs"/, fn ->
      landing("Done jobs", @member)
    end
  end

  test "values: the command's params, the events' fields on top, string keys, no nils" do
    events = [%Datumo.Jobs.JobRequested{job_id: "j2", fail: nil}]

    assert Loop.values(events, %{job_id: "j1", note: "x", empty: nil}) ==
             %{"job_id" => "j2", "note" => "x"}

    assert Loop.values([], nil) == %{}
  end

  describe "landing on the story's result frame (0.7.98, :story)" do
    alias Datumo.LoopLandingTest.StoryModel

    test "off by default: the model's order" do
      refute Loop.story?(StoryModel)
      assert {:view, "Overview", _} = Loop.landing(StoryModel, "Request job", @member)
    end

    test "on: the view told right after the step, a repeat as its original" do
      assert {:view, "My jobs", _} =
               Loop.landing(StoryModel, "Request job", @member, story: true)

      assert {:view, "Overview", _} = Loop.landing(StoryModel, "Join", @member, story: true)
    end

    test "result frames stop at the next state change" do
      m = StoryModel.__datumo_model__()
      assert Enum.map(Loop.result_frames(m, "Request job"), & &1.name) == ["My jobs"]
      assert Enum.map(Loop.result_frames(m, "Join"), & &1.name) == ["Overview"]
    end

    test "a frame the renderer can't show falls back to the model's order" do
      assert {:view, "Overview", _} =
               Loop.landing(StoryModel, "Request job", @member,
                 story: true,
                 shows?: &(&1 != "My jobs")
               )
    end
  end
end
