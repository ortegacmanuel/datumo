defmodule Datumo.Erasure.RestrictionsToApply.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Restrictions to apply"

  alias Datumo.Erasure.Events.{ErasureCompleted, ErasureDeferred, ErasureRestricted}

  scenario "Each deferral, until it's restricted or done" do
    given [
      %ErasureDeferred{
        subject_id: "u1",
        purpose: "contracts",
        received_on: ~D[2026-12-12],
        until: ~D[2030-06-30],
        ground: "g"
      },
      %ErasureDeferred{
        subject_id: "u2",
        purpose: "contracts",
        received_on: ~D[2026-12-12],
        until: ~D[2030-06-30],
        ground: "g"
      },
      %ErasureDeferred{
        subject_id: "u3",
        purpose: "contracts",
        received_on: ~D[2020-12-12],
        until: ~D[2025-06-30],
        ground: "g"
      },
      %ErasureRestricted{subject_id: "u1", purpose: "contracts", restricted_on: ~D[2026-12-12]},
      %ErasureCompleted{subject_id: "u3", purpose: "contracts", completed_on: ~D[2026-12-12]}
    ]

    read nil
    expect [%{subject_id: "u2", purpose: "contracts"}]
  end
end
