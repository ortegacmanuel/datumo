# A tiny app with one automation, for `Datumo.Processor` and `Datumo.App`:
# requested jobs wait in a to-do view until the worker marks them done.
defmodule Datumo.Jobs.JobRequested do
  @derive {Datumo.Event, type: "JobRequested", tags: [:job_id]}
  defstruct [:job_id, :fail]
end

defmodule Datumo.Jobs.JobDone do
  @derive {Datumo.Event, type: "JobDone", tags: [:job_id]}
  defstruct [:job_id]
end

defmodule Datumo.Jobs.RequestJob do
  use Datumo.Command

  embedded_schema do
    field(:job_id, :string)
    field(:fail, :boolean, default: false)
  end
end

defmodule Datumo.Jobs.MarkDone do
  use Datumo.Command

  embedded_schema do
    field(:job_id, :string)
  end
end

defmodule Datumo.Jobs.RequestDecider do
  use Datumo.StateChange

  alias Datumo.Jobs.{JobRequested, RequestJob}

  @impl true
  def query(%RequestJob{job_id: id}), do: Datumo.Query.tags(["job:#{id}"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(state, _), do: state
  @impl true
  def execute(%RequestJob{} = cmd, _),
    do: {:ok, [%JobRequested{job_id: cmd.job_id, fail: cmd.fail}]}
end

defmodule Datumo.Jobs.DoneDecider do
  use Datumo.StateChange

  alias Datumo.Jobs.{JobDone, MarkDone}

  @impl true
  def query(%MarkDone{job_id: id}),
    do: Datumo.Query.types(["JobDone"]) |> Datumo.Query.tags(["job:#{id}"])

  @impl true
  def initial_state, do: :open
  @impl true
  def apply_event(_, %{"event_type" => "JobDone"}), do: :done
  @impl true
  def execute(_cmd, :done), do: {:error, :already_done}
  def execute(%MarkDone{job_id: id}, :open), do: {:ok, [%JobDone{job_id: id}]}
end

defmodule Datumo.Jobs.JobsToDo do
  @behaviour Datumo.StateView

  @impl true
  def query(_args), do: Datumo.Query.types(["JobRequested", "JobDone"])
  @impl true
  def initial_state, do: []
  @impl true
  def apply_event(jobs, %{"event_type" => "JobRequested", "event_data" => d}),
    do: jobs ++ [%{job_id: d["job_id"], fail: d["fail"]}]

  def apply_event(jobs, %{"event_type" => "JobDone", "event_data" => d}),
    do: Enum.reject(jobs, &(&1.job_id == d["job_id"]))
end

defmodule Datumo.Jobs.Worker do
  # Tells the test process (`:persistent_term`, {Datumo.Jobs.Worker, :test})
  # about every row it works; `fail: true` rows fail.
  use Datumo.Processor, max_in_flight: 2

  @impl true
  def key(job), do: job.job_id

  @impl true
  def work(job) do
    case :persistent_term.get({__MODULE__, :test}, nil) do
      nil -> :ok
      pid -> send(pid, {:worked, job.job_id})
    end

    Process.sleep(:persistent_term.get({__MODULE__, :sleep}, 0))

    if job.fail,
      do: {:error, :boom},
      else: Datumo.Jobs.MarkDone.new(%{job_id: job.job_id})
  end
end

defmodule Datumo.Jobs.HandWritten do
  def start_link(_opts), do: :ignore
end

defmodule Datumo.Jobs.Model do
  # The store is the one a test puts in :persistent_term (Datumo.InspectorTest).
  use Datumo.Model, name: "Jobs", store: {:persistent_term, :get, [{Datumo.Jobs, :store}, nil]}

  alias Datumo.Jobs

  chapter "Jobs" do
    state_change "Request job" do
      command Jobs.RequestJob
      decider Jobs.RequestDecider
      produces Jobs.JobRequested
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

    automation "Do job by hand" do
      processor Jobs.HandWritten, name: "Hand"
      todo "Jobs to do"
      command Jobs.MarkDone
      decider Jobs.DoneDecider
      produces Jobs.JobDone
    end
  end
end

defmodule Datumo.Jobs.Batcher do
  # `pass/0` and `work/2`: counts its passes in `:persistent_term`
  # ({Datumo.Jobs.Batcher, :passes}) and tells the test process which pass
  # value every row got.
  use Datumo.Processor, max_in_flight: 10

  @impl true
  def key(job), do: job.job_id

  @impl true
  def pass do
    n = :persistent_term.get({__MODULE__, :passes}, 0) + 1
    :persistent_term.put({__MODULE__, :passes}, n)
    {:pass, n}
  end

  @impl true
  def work(job, shared) do
    case :persistent_term.get({Datumo.Jobs.Worker, :test}, nil) do
      nil -> :ok
      pid -> send(pid, {:worked, job.job_id, shared})
    end

    Datumo.Jobs.MarkDone.new(%{job_id: job.job_id})
  end
end

defmodule Datumo.Jobs.BatchModel do
  use Datumo.Model, name: "Jobs in batches"

  alias Datumo.Jobs

  chapter "Jobs" do
    state_change "Request job" do
      command Jobs.RequestJob
      decider Jobs.RequestDecider
      produces Jobs.JobRequested
    end

    state_view "Jobs to do" do
      read_model Jobs.JobsToDo
      reads [Jobs.JobRequested, Jobs.JobDone]
    end

    automation "Do jobs in batches" do
      processor Jobs.Batcher, name: "Batcher"
      todo "Jobs to do"
      command Jobs.MarkDone
      decider Jobs.DoneDecider
      produces Jobs.JobDone
    end
  end
end
