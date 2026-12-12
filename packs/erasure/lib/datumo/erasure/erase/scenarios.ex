defmodule Datumo.Erasure.Erase.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Erase"

  alias Datumo.Erasure.CompleteErasure
  alias Datumo.Erasure.Events.{ErasureCompleted, ErasureDeferred, ErasureRequested}

  scenario "Erased, the request is complete" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-12-12],
        due_on: ~D[2027-01-12]
      }
    ]

    decide %CompleteErasure{subject_id: "u1", purpose: "account", completed_on: ~D[2026-12-13]}

    expect {:ok,
            [
              %ErasureCompleted{
                subject_id: "u1",
                purpose: "account",
                completed_on: ~D[2026-12-13]
              }
            ]}
  end

  scenario "A deferral is completed the same way" do
    given [
      %ErasureDeferred{
        subject_id: "u1",
        purpose: "contracts",
        received_on: ~D[2020-01-01],
        until: ~D[2025-01-01],
        ground: "g"
      }
    ]

    decide %CompleteErasure{subject_id: "u1", purpose: "contracts", completed_on: ~D[2026-12-13]}
    expect {:ok, [%ErasureCompleted{purpose: "contracts"}]}
  end

  scenario "Twice is once" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-12-12],
        due_on: ~D[2027-01-12]
      },
      %ErasureCompleted{subject_id: "u1", purpose: "account", completed_on: ~D[2026-12-13]}
    ]

    decide %CompleteErasure{subject_id: "u1", purpose: "account", completed_on: ~D[2026-12-14]}
    expect {:error, :nothing_to_complete}
  end
end
