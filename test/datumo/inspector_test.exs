defmodule Datumo.InspectorTest.Job do
  # a view keyed by one id, its args from query params
  @behaviour Datumo.StateView
  def query(id), do: Datumo.Query.types("JobRequested") |> Datumo.Query.tags("job:#{id}")
  def initial_state, do: nil
  def apply_event(_, %{"event_data" => d}), do: d
  def args(params), do: params["job_id"]
end

defmodule Datumo.InspectorTest.Model do
  use Datumo.Model, name: "Inspect", store: {:persistent_term, :get, [{Datumo.Jobs, :store}, nil]}

  chapter "Jobs" do
    state_change "Request job" do
      command Datumo.Jobs.RequestJob
      decider Datumo.Jobs.RequestDecider
      produces Datumo.Jobs.JobRequested
    end

    state_view "Job" do
      read_model Datumo.InspectorTest.Job
      reads [Datumo.Jobs.JobRequested]
    end
  end
end

defmodule Datumo.InspectorTest do
  # What a running app holds, on the jobs app (test/support/jobs.ex) over the
  # memory store; Datumo.Store.Fact's counting is tested on FACT below.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Datumo.Inspector
  alias Datumo.Jobs

  setup do
    :persistent_term.put({Jobs.Worker, :test}, self())
    :persistent_term.put({Jobs.Worker, :sleep}, 0)
    {:ok, store} = Datumo.Store.Memory.start_link()
    :persistent_term.put({Datumo.Jobs, :store}, store)

    on_exit(fn ->
      :persistent_term.erase({Jobs.Worker, :test})
      :persistent_term.erase({Jobs.Worker, :sleep})
      :persistent_term.erase({Datumo.Jobs, :store})
    end)

    %{store: store}
  end

  defp request(store, id, fail \\ false) do
    {:ok, cmd} = Jobs.RequestJob.new(%{job_id: id, fail: fail})
    {:ok, _} = Datumo.Decide.execute(store, Jobs.RequestDecider, cmd)
  end

  test "counts the events of each type the model names; says which automations run", %{
    store: store
  } do
    request(store, "j1")
    request(store, "j2")

    snap = Inspector.snapshot(Jobs.Model)

    assert snap["version"] == Inspector.version()
    assert snap["node"] == Atom.to_string(node())
    assert snap["events"] == %{"JobRequested" => 2, "JobDone" => 0}

    # not running here: nothing to ask, and the inspector reads no to-do view itself
    assert snap["automations"] == %{
             "Do job" => %{"running" => false, "managed" => true},
             "Do job by hand" => %{"running" => false, "managed" => false}
           }

    # plain data: an IDE of another version reads it as JSON
    assert snap == snap |> Jason.encode!() |> Jason.decode!()
  end

  test "a running processor: its last pass and its parked rows", %{store: store} do
    capture_log(fn ->
      start_supervised!(
        {Datumo.App,
         model: Jobs.Model, store: store, config: %{"Do job" => [sweep: 20, max_attempts: 1]}}
      )

      request(store, "bad", true)
      assert_receive {:worked, "bad"}, 1_000
      Process.sleep(50)
    end)

    assert %{
             "running" => true,
             "todo" => 1,
             "in_flight" => 0,
             "waiting" => 0,
             "parked" => [parked]
           } =
             Inspector.snapshot(Jobs.Model)["automations"]["Do job"]

    assert parked == %{"key" => ~s("bad"), "reason" => ":boom", "attempts" => 1}
  end

  test "a processor stuck in a long pass is reported busy, not waited for" do
    # what a pass whose todo_args/0 takes long looks like from outside
    stuck = spawn(fn -> Process.sleep(:infinity) end)
    Process.register(stuck, Jobs.Worker)
    on_exit(fn -> Process.exit(stuck, :kill) end)

    {us, snap} = :timer.tc(fn -> Inspector.snapshot(Jobs.Model) end)

    assert snap["automations"]["Do job"] == %{
             "running" => true,
             "managed" => true,
             "busy" => true
           }

    assert us < 2_000_000
  end

  test "the last events of a type, newest first; only types the model names", %{store: store} do
    for id <- ~w(j1 j2 j3), do: request(store, id)

    assert [%{"event_data" => %{"job_id" => "j3"}}, %{"event_data" => %{"job_id" => "j2"}}] =
             Inspector.events(Jobs.Model, "JobRequested", 2)

    assert Inspector.events(Jobs.Model, "Secret", 2) == {:error, :unknown_type}
  end

  test "reads a view now, printed, with the arguments given", %{store: store} do
    request(store, "j1")

    assert %{"view" => "Jobs to do", "args" => "nil", "ms" => ms, "result" => result} =
             Inspector.view(Jobs.Model, "Jobs to do", "")

    assert is_integer(ms)
    assert result =~ ~s(job_id: "j1")

    assert Inspector.view(Jobs.Model, "Nope", "") == {:error, "the model has no view Nope"}

    # a read model with args/1 takes query params, as its web route
    assert %{"args" => ~s("j1")} = Inspector.view(Datumo.InspectorTest.Model, "Job", "job_id=j1")

    assert {:error, "this view reads its arguments as query params" <> _} =
             Inspector.view(Datumo.InspectorTest.Model, "Job", "j1")

    # without args/1, key=value is what the web hands it: string keys and values
    assert %{"args" => ~s(%{"zz_never_an_atom_zz" => "1"})} =
             Inspector.view(Jobs.Model, "Jobs to do", "zz_never_an_atom_zz=1")
  end

  test "a part that can't be read says why; the rest still comes" do
    :persistent_term.put({Datumo.Jobs, :store}, {Datumo.Store.Memory, :not_a_pid})

    snap = Inspector.snapshot(Jobs.Model)
    assert %{"error" => _} = snap["events"]["JobRequested"]
    assert %{"running" => false} = snap["automations"]["Do job"]
  end

  test "on FACT, counts by the type index, each event once even if indexed twice" do
    name = "datumo_inspect_#{System.unique_integer([:positive])}"
    path = Path.join(System.tmp_dir!(), name)
    Mix.Task.rerun("fact.create", ["--path", path, "--name", name, "--quiet"])
    on_exit(fn -> File.rm_rf!(path) end)

    {:ok, db} = Fact.open(path)

    for id <- ~w(j1 j2 j3),
        do: {:ok, _} = Fact.append(db, %{type: "JobRequested", data: %{job_id: id}, tags: []})

    :ok = Fact.Database.await_indexed(db, 4, 5_000)
    :ok = Fact.close(db)
    File.write!(Path.join([path, "indices", "event_type", ".checkpoint"]), "")
    {:ok, db} = Fact.open(path)
    :ok = Fact.Database.await_indexed(db, 4, 5_000)
    :persistent_term.put({Datumo.Jobs, :store}, db)

    assert Inspector.snapshot(Jobs.Model)["events"] == %{"JobRequested" => 3, "JobDone" => 0}

    assert ["j3", "j2"] =
             Jobs.Model
             |> Inspector.events("JobRequested", 2)
             |> Enum.map(& &1["event_data"]["job_id"])

    :ok = Fact.close(db)
  end
end
