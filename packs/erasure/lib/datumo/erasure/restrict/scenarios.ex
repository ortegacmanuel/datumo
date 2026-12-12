defmodule Datumo.Erasure.Restrict.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Restrict"

  alias Datumo.Erasure.Events.{ErasureDeferred, ErasureRequested, ErasureRestricted}
  alias Datumo.Erasure.RecordRestriction

  scenario "A deferral's values are restricted" do
    given [
      %ErasureDeferred{
        subject_id: "u1",
        purpose: "contracts",
        received_on: ~D[2026-12-12],
        until: ~D[2030-06-30],
        ground: "g"
      }
    ]

    decide %RecordRestriction{
      subject_id: "u1",
      purpose: "contracts",
      restricted_on: ~D[2026-12-12]
    }

    expect {:ok, [%ErasureRestricted{subject_id: "u1", purpose: "contracts"}]}
  end

  scenario "Once is enough" do
    given [
      %ErasureDeferred{
        subject_id: "u1",
        purpose: "contracts",
        received_on: ~D[2026-12-12],
        until: ~D[2030-06-30],
        ground: "g"
      },
      %ErasureRestricted{subject_id: "u1", purpose: "contracts", restricted_on: ~D[2026-12-12]}
    ]

    decide %RecordRestriction{
      subject_id: "u1",
      purpose: "contracts",
      restricted_on: ~D[2026-12-13]
    }

    expect {:error, :nothing_to_restrict}
  end

  scenario "Only a deferral is restricted; a request is erased" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-12-12],
        due_on: ~D[2027-01-12]
      }
    ]

    decide %RecordRestriction{subject_id: "u1", purpose: "account", restricted_on: ~D[2026-12-12]}
    expect {:error, :nothing_to_restrict}
  end
end
