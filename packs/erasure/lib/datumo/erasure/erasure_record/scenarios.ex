defmodule Datumo.Erasure.ErasureRecord.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Erasure record"

  alias Datumo.Erasure.Events.{ErasureCompleted, ErasureDeferred, ErasureRequested}

  scenario "Every outcome for the person, in order" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-12-12],
        due_on: ~D[2027-01-12]
      },
      %ErasureDeferred{
        subject_id: "u1",
        purpose: "contracts",
        received_on: ~D[2026-12-12],
        until: ~D[2030-06-30],
        ground: "g"
      },
      %ErasureRequested{
        subject_id: "u2",
        purpose: "account",
        received_on: ~D[2026-12-12],
        due_on: ~D[2027-01-12]
      },
      %ErasureCompleted{subject_id: "u1", purpose: "account", completed_on: ~D[2026-12-13]}
    ]

    read "u1"

    expect [
      %{outcome: :requested, subject_id: "u1", purpose: "account", due_on: "2027-01-12"},
      %{
        outcome: :deferred,
        subject_id: "u1",
        purpose: "contracts",
        until: "2030-06-30",
        ground: "g"
      },
      %{outcome: :completed, subject_id: "u1", purpose: "account", completed_on: "2026-12-13"}
    ]
  end
end
