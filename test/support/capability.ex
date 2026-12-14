# A capability for Datumo.CapabilityTest, and an app whose automation calls it.
defmodule Datumo.TestCap do
  @moduledoc false
  use Datumo.Capability,
    name: "datumo.testcap",
    contract: 2,
    config: [
      adapter: {:adapter, short: [loud: Datumo.TestCap.Loud]},
      api_key: :secret,
      from: :string,
      cap: {:integer, 5}
    ],
    env: [TESTCAP_ADAPTER: {:default, "none"}, TESTCAP_KEY: :secret],
    dev: [adapter: Datumo.TestCap.Loud, api_key: "dev", from: "dev@localhost"],
    test: [adapter: Datumo.TestCap.Loud, api_key: "test", from: "test@localhost"],
    prod: [adapter: {:env, "TESTCAP_ADAPTER"}, api_key: {:env, "TESTCAP_KEY"}, from: "x@y"],
    drill: [TESTCAP_ADAPTER: "none"],
    also: [config: [testlib: [client: Datumo.TestCap.Loud]], test: [testlib: [client: false]]]

  @impl true
  def enabled?(config), do: config[:adapter] != :none

  @impl true
  def preflight(config),
    do: if(config[:from] == "bad", do: [{:error, "from is bad"}], else: [{:warning, "just so"}])

  @impl true
  def status(config), do: %{cap: config[:cap]}

  @impl true
  def live?(config), do: config[:from] != "dead"

  @impl true
  def checks(_config, opts), do: [{"reach", if(opts[:fail], do: {:error, "down"}, else: :ok)}]

  def ping(id), do: send(self(), {:pinged, id})
end

defmodule Datumo.TestCap.Loud do
  @moduledoc false
end

defmodule Datumo.CapApp.Pinger do
  @moduledoc false
  use Datumo.Processor

  @impl true
  def key(job), do: job.job_id

  @impl true
  def work(job) do
    Datumo.TestCap.ping(job.job_id)
    Datumo.Jobs.MarkDone.new(%{job_id: job.job_id})
  end
end

defmodule Datumo.CapApp.ImpureDecider do
  @moduledoc false
  use Datumo.StateChange

  @impl true
  def query(_cmd), do: Datumo.Query.types(["JobDone"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(s, _e), do: s
  @impl true
  def execute(%Datumo.Jobs.MarkDone{job_id: id}, _) do
    Datumo.TestCap.ping(id)
    {:ok, [%Datumo.Jobs.JobDone{job_id: id}]}
  end
end

defmodule Datumo.CapApp.Model do
  @moduledoc false
  use Datumo.Model, name: "CapApp", store: {:persistent_term, :get, [{Datumo.Jobs, :store}, nil]}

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

    automation "Ping" do
      processor Datumo.CapApp.Pinger, name: "Pinger"
      todo "Jobs to do"
      command Jobs.MarkDone
      decider Jobs.DoneDecider
      produces Jobs.JobDone
    end
  end
end

defmodule Datumo.CapApp.ImpureModel do
  @moduledoc false
  use Datumo.Model, name: "Impure", store: {:persistent_term, :get, [{Datumo.Jobs, :store}, nil]}

  alias Datumo.Jobs

  chapter "Jobs" do
    state_change "Mark done" do
      command Jobs.MarkDone
      decider Datumo.CapApp.ImpureDecider
      produces Jobs.JobDone
    end
  end
end

# A pack whose version 2 requires the capability, and 3 an older contract.
defmodule Datumo.TestPack.NeedsCap do
  @moduledoc false
  use Datumo.Pack,
    namespace: "datumo.testpack",
    versions: [
      {1, Datumo.TestPack.Model.V1},
      {2, Datumo.TestPack.Model.V2,
       hooks: [allowed?: 1],
       requires: [{Datumo.TestCap, contract: 2}],
       env: [TOKEN_SECRET: :generated_secret]},
      {3, Datumo.TestPack.Model.V2,
       hooks: [allowed?: 1], requires: [{Datumo.TestCap, contract: 1}]}
    ],
    hooks: [allowed?: 1]
end

defmodule Datumo.CapApp.PackHost do
  @moduledoc false
  use Datumo.Model,
    name: "PackHost",
    store: {:persistent_term, :get, [{Datumo.Jobs, :store}, nil]}

  pack Datumo.TestPack.NeedsCap, version: 2, hooks: Datumo.PackTest.Hooks
end

defmodule Datumo.CapApp.OldContractHost do
  @moduledoc false
  use Datumo.Model, name: "OldHost", store: {:persistent_term, :get, [{Datumo.Jobs, :store}, nil]}

  pack Datumo.TestPack.NeedsCap, version: 3, hooks: Datumo.PackTest.Hooks
end
