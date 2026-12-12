defmodule Datumo.Erasure.ExtendErasureDeadline.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Extend erasure deadline"

  alias Datumo.Erasure.Events.{ErasureCompleted, ErasureExtended, ErasureRequested}
  alias Datumo.Erasure.ExtendErasureDeadline

  scenario "A pending request gets up to two months more" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-12-12],
        due_on: ~D[2027-01-12]
      }
    ]

    decide %ExtendErasureDeadline{
      subject_id: "u1",
      due_on: ~D[2027-03-12],
      reason: "Many systems to search"
    }

    expect {:ok, [%ErasureExtended{subject_id: "u1", due_on: ~D[2027-03-12]}]}
  end

  scenario "Not beyond three months from the request" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-12-12],
        due_on: ~D[2027-01-12]
      }
    ]

    decide %ExtendErasureDeadline{subject_id: "u1", due_on: ~D[2027-03-13], reason: "x"}
    expect {:error, :beyond_three_months}
  end

  scenario "Only to a later date" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-12-12],
        due_on: ~D[2027-01-12]
      }
    ]

    decide %ExtendErasureDeadline{subject_id: "u1", due_on: ~D[2027-01-10], reason: "x"}
    expect {:error, :not_later}
  end

  scenario "Nothing pending, nothing to extend" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-12-12],
        due_on: ~D[2027-01-12]
      },
      %ErasureCompleted{subject_id: "u1", purpose: "account", completed_on: ~D[2026-12-13]}
    ]

    decide %ExtendErasureDeadline{subject_id: "u1", due_on: ~D[2027-02-12], reason: "x"}
    expect {:error, :nothing_pending}
  end
end
