defmodule Datumo.Erasure.RecordErasureRequest.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Record erasure request"

  alias Datumo.Erasure.Events.{ErasureDeferred, ErasureRequested}
  alias Datumo.Erasure.RecordErasureRequest

  @account %{
    "purpose" => "account",
    "erase" => "on_request",
    "holders" => [%{"type" => "app.UserRegistered", "tag" => "user"}]
  }

  @contracts %{
    "purpose" => "contracts",
    "retain" => [5, "years"],
    "ground" => "Commercial code: 5 years",
    "holders" => [%{"type" => "app.ContractSigned", "tag" => nil}]
  }

  scenario "An email received days ago is due a month from the day it was received" do
    given []

    decide %RecordErasureRequest{
      subject_id: "u1",
      purposes: [],
      received_on: ~D[2026-12-02],
      rules: [@account]
    }

    expect {:ok,
            [
              %ErasureRequested{
                subject_id: "u1",
                purpose: "account",
                received_on: ~D[2026-12-02],
                due_on: ~D[2027-01-02]
              }
            ]}
  end

  scenario "A purpose kept by law is deferred, counted from the day it was received" do
    given []

    decide %RecordErasureRequest{
      subject_id: "u1",
      purposes: ["contracts"],
      received_on: ~D[2026-12-02],
      rules: [@account, @contracts]
    }

    expect {:ok,
            [
              %ErasureDeferred{
                subject_id: "u1",
                purpose: "contracts",
                received_on: ~D[2026-12-02],
                until: ~D[2031-12-02],
                ground: "Commercial code: 5 years"
              }
            ]}
  end

  scenario "A request already open isn't recorded again" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-12-01],
        due_on: ~D[2027-01-01]
      }
    ]

    decide %RecordErasureRequest{
      subject_id: "u1",
      purposes: [],
      received_on: ~D[2026-12-02],
      rules: [@account]
    }

    expect {:error, :already_requested}
  end
end
