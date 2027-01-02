defmodule Datumo.Erasure.ErasuresToDo.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Erasures to do"

  alias Datumo.Erasure.Events.{
    ErasureCompleted,
    ErasureDeferred,
    ErasureExtended,
    ErasureRequested
  }

  scenario "Requests to do, the earliest due first; a deferral once its date has come" do
    given [
      %ErasureRequested{
        subject_id: "u2",
        purpose: "account",
        received_on: ~D[2026-12-10],
        due_on: ~D[2027-01-10]
      },
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-11-01],
        due_on: ~D[2026-12-01]
      },
      %ErasureDeferred{
        subject_id: "u1",
        purpose: "contracts",
        received_on: ~D[2026-11-01],
        until: ~D[2030-06-30],
        ground: "g"
      },
      %ErasureDeferred{
        subject_id: "u3",
        purpose: "contracts",
        received_on: ~D[2020-11-01],
        until: ~D[2026-12-01],
        ground: "g"
      }
    ]

    read %{today: ~D[2026-12-12]}

    expect [
      %{subject_id: "u1", purpose: "account", due_on: ~D[2026-12-01], late: true},
      %{subject_id: "u3", purpose: "contracts", due_on: ~D[2027-01-01], late: false},
      %{subject_id: "u2", purpose: "account", due_on: ~D[2027-01-10], late: false}
    ]
  end

  scenario "Done, or extended" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-11-01],
        due_on: ~D[2026-12-01]
      },
      %ErasureExtended{subject_id: "u1", due_on: ~D[2027-01-31], reason: "r"},
      %ErasureRequested{
        subject_id: "u2",
        purpose: "account",
        received_on: ~D[2026-11-01],
        due_on: ~D[2026-12-01]
      },
      %ErasureCompleted{subject_id: "u2", purpose: "account", completed_on: ~D[2026-11-02]}
    ]

    read %{today: ~D[2026-12-12]}
    expect [%{subject_id: "u1", due_on: ~D[2027-01-31], late: false}]
  end
end
