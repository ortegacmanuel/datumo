# A pack for Datumo.PackTest: two model versions, namespaced events and tags,
# one hook. And a host app that brings it in.
defmodule Datumo.TestPack.Events.ThingRequested do
  @moduledoc false
  @derive {Datumo.Event,
           type: "datumo.testpack.ThingRequested",
           tags: ["datumo.testpack.subject": [:subject_id]]}
  defstruct [:subject_id, :note]
end

defmodule Datumo.TestPack.Events.ThingDone do
  @moduledoc false
  @derive {Datumo.Event,
           type: "datumo.testpack.ThingDone", tags: ["datumo.testpack.subject": [:subject_id]]}
  defstruct [:subject_id]
end

defmodule Datumo.TestPack.RequestThing do
  @moduledoc false
  use Datumo.Command

  embedded_schema do
    field(:subject_id, :string)
    field(:note, :string)
  end
end

defmodule Datumo.TestPack.FinishThing do
  @moduledoc false
  use Datumo.Command

  embedded_schema do
    field(:subject_id, :string)
  end
end

defmodule Datumo.TestPack.RequestDecider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.TestPack.Events.ThingRequested
  alias Datumo.TestPack.RequestThing

  @impl true
  def query(%RequestThing{subject_id: id}),
    do:
      Datumo.Query.types(["datumo.testpack.ThingRequested"])
      |> Datumo.Query.tags(["datumo.testpack.subject:#{id}"])

  @impl true
  def initial_state, do: false
  @impl true
  def apply_event(_state, _event), do: true
  @impl true
  def execute(%RequestThing{}, true), do: {:error, :already_requested}

  def execute(%RequestThing{} = c, false),
    do: {:ok, [%ThingRequested{subject_id: c.subject_id, note: c.note}]}
end

defmodule Datumo.TestPack.FinishDecider do
  @moduledoc false
  use Datumo.StateChange

  @impl true
  def query(_cmd), do: Datumo.Query.types(["datumo.testpack.ThingDone"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(state, _event), do: state
  @impl true
  def execute(c, _state), do: {:ok, [%Datumo.TestPack.Events.ThingDone{subject_id: c.subject_id}]}
end

defmodule Datumo.TestPack.Things do
  @moduledoc false
  @behaviour Datumo.StateView

  @impl true
  def query(_args), do: Datumo.Query.types(["datumo.testpack.ThingRequested"])
  @impl true
  def initial_state, do: []
  @impl true
  def apply_event(state, %{"event_data" => %{"subject_id" => id}}), do: state ++ [id]
end

defmodule Datumo.TestPack.RequestScenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Request thing"

  alias Datumo.TestPack.Events.ThingRequested
  alias Datumo.TestPack.RequestThing

  scenario "A first request is recorded" do
    given []
    decide %RequestThing{subject_id: "s1", note: "n"}
    expect {:ok, [%ThingRequested{subject_id: "s1"}]}
  end

  scenario "A second request is refused" do
    given [%ThingRequested{subject_id: "s1"}]
    decide %RequestThing{subject_id: "s1"}
    expect {:error, :already_requested}
  end
end

defmodule Datumo.TestPack.Model.V1 do
  @moduledoc false
  use Datumo.Model, name: "Test pack"

  alias Datumo.TestPack, as: P

  chapter "Things" do
    state_change "Request thing" do
      command P.RequestThing, fields: [subject_id: :string, note: :string]
      decider P.RequestDecider

      event P.Events.ThingRequested,
        fields: [subject_id: :string, note: :string],
        tags: ["datumo.testpack.subject": [:subject_id]]

      scenarios P.RequestScenarios
    end

    state_view "Things" do
      read_model P.Things
      reads P.Events.ThingRequested
    end
  end
end

defmodule Datumo.TestPack.Model.V2 do
  @moduledoc false
  use Datumo.Model, name: "Test pack"

  alias Datumo.TestPack, as: P

  chapter "Things" do
    state_change "Request thing" do
      command P.RequestThing, fields: [subject_id: :string, note: :string]
      decider P.RequestDecider

      event P.Events.ThingRequested,
        fields: [subject_id: :string, note: :string],
        tags: ["datumo.testpack.subject": [:subject_id]]

      scenarios P.RequestScenarios
    end

    state_view "Things" do
      read_model P.Things
      reads P.Events.ThingRequested
    end

    state_change "Finish thing" do
      command P.FinishThing, fields: [subject_id: :string]
      decider P.FinishDecider

      event P.Events.ThingDone,
        fields: [subject_id: :string],
        tags: ["datumo.testpack.subject": [:subject_id]]
    end
  end
end

defmodule Datumo.TestPack do
  @moduledoc false
  use Datumo.Pack,
    namespace: "datumo.testpack",
    versions: [{1, Datumo.TestPack.Model.V1}, {2, Datumo.TestPack.Model.V2}],
    options: [subject: :atom, deadline_days: {:integer, 30}],
    hooks: [allowed?: 1]
end

# A pack whose event isn't in its namespace.
defmodule Datumo.BadPack.Oops do
  @moduledoc false
  @derive {Datumo.Event, type: "Oops", tags: [:subject_id]}
  defstruct [:subject_id]
end

defmodule Datumo.BadPack.Model do
  @moduledoc false
  use Datumo.Model, name: "Bad pack"

  chapter "Bad" do
    event Datumo.BadPack.Oops, fields: [subject_id: :string], tags: [:subject_id]
  end
end

defmodule Datumo.BadPack do
  @moduledoc false
  use Datumo.Pack, namespace: "datumo.badpack", versions: [{1, Datumo.BadPack.Model}]
end

# The host app.
defmodule Datumo.PackTest.Hooks do
  @moduledoc false
  def allowed?(_subject), do: true
end

defmodule Datumo.PackTest.UnwrittenHooks do
  @moduledoc false
  def allowed?(_subject), do: raise(Datumo.NotWritten, "allowed?/1")
end

defmodule Datumo.PackTest.HostThings do
  @moduledoc false
  @behaviour Datumo.StateView

  @impl true
  def query(_args), do: Datumo.Query.types(["datumo.testpack.ThingRequested"])
  @impl true
  def initial_state, do: 0
  @impl true
  def apply_event(n, _event), do: n + 1
end

defmodule Datumo.PackTest.Model do
  @moduledoc false
  use Datumo.Model, name: "Host"

  pack Datumo.TestPack,
    version: 1,
    hooks: Datumo.PackTest.Hooks,
    subject: :member_id,
    labels: [
      chapter: "Cosas",
      "Request thing": "Pedir cosa",
      RequestThing: "PedirCosa",
      ThingRequested: "Cosa pedida"
    ],
    access: ["Request thing": :member]

  chapter "Host" do
    state_view "Host things" do
      read_model Datumo.PackTest.HostThings
      reads Datumo.TestPack.Events.ThingRequested
    end
  end
end

# Releases of the test pack, for the pack lock: one that changed a released
# version, one that dropped one, one that changed a released event, and one
# whose new version asks for another hook.
defmodule Datumo.TestPack.Events.ThingRequestedWider do
  @moduledoc false
  @derive {Datumo.Event,
           type: "datumo.testpack.ThingRequested",
           tags: ["datumo.testpack.subject": [:subject_id]]}
  defstruct [:subject_id, :note, :priority]
end

defmodule Datumo.TestPack.Model.Wider do
  @moduledoc false
  use Datumo.Model, name: "Test pack"

  alias Datumo.TestPack, as: P

  chapter "Things" do
    state_change "Request thing" do
      command P.RequestThing, fields: [subject_id: :string, note: :string]
      decider P.RequestDecider

      event P.Events.ThingRequestedWider,
        fields: [subject_id: :string, note: :string, priority: :string],
        tags: ["datumo.testpack.subject": [:subject_id]]
    end
  end
end

defmodule Datumo.TestPack.ChangedV1 do
  @moduledoc false
  use Datumo.Pack,
    namespace: "datumo.testpack",
    versions: [{1, Datumo.TestPack.Model.V2}, {2, Datumo.TestPack.Model.V2}],
    hooks: [allowed?: 1]
end

defmodule Datumo.TestPack.DroppedV1 do
  @moduledoc false
  use Datumo.Pack,
    namespace: "datumo.testpack",
    versions: [{2, Datumo.TestPack.Model.V2}],
    hooks: [allowed?: 1]
end

defmodule Datumo.TestPack.WiderEvent do
  @moduledoc false
  use Datumo.Pack,
    namespace: "datumo.testpack",
    versions: [
      {1, Datumo.TestPack.Model.V1},
      {2, Datumo.TestPack.Model.V2},
      {3, Datumo.TestPack.Model.Wider}
    ],
    hooks: [allowed?: 1]
end

defmodule Datumo.TestPack.NewHook do
  @moduledoc false
  use Datumo.Pack,
    namespace: "datumo.testpack",
    versions: [
      {1, Datumo.TestPack.Model.V1},
      {2, Datumo.TestPack.Model.V2},
      {3, Datumo.TestPack.Model.V2, hooks: [allowed?: 1, notify: 1]}
    ],
    hooks: [allowed?: 1]
end

defmodule Datumo.PackTest.RemovedModel do
  @moduledoc false
  use Datumo.Model, name: "Host without the pack"

  pack Datumo.TestPack, version: 1, subject: :member_id, retired: ~D[2026-12-12]

  chapter "Host" do
    state_view "Host things" do
      read_model Datumo.PackTest.HostThings
      reads Datumo.TestPack.Events.ThingRequested
    end
  end
end
