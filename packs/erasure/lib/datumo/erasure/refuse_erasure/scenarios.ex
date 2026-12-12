defmodule Datumo.Erasure.RefuseErasure.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Refuse erasure"

  alias Datumo.Erasure.Events.{ErasureRefused, ErasureRequested}
  alias Datumo.Erasure.RefuseErasure

  scenario "A pending request is refused on a ground" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-12-12],
        due_on: ~D[2027-01-12]
      }
    ]

    decide %RefuseErasure{
      subject_id: "u1",
      purpose: "account",
      ground: "Legal claim pending",
      refused_on: ~D[2026-12-20]
    }

    expect {:ok,
            [
              %ErasureRefused{
                purpose: "account",
                ground: "Legal claim pending",
                refused_on: ~D[2026-12-20]
              }
            ]}
  end

  scenario "Nothing pending for the purpose, nothing to refuse" do
    given []

    decide %RefuseErasure{
      subject_id: "u1",
      purpose: "account",
      ground: "x",
      refused_on: ~D[2026-12-20]
    }

    expect {:error, :nothing_pending}
  end
end
