defmodule Datumo.Erasure.RequestErasure.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Request erasure"

  alias Datumo.Erasure.Events.{ErasureCompleted, ErasureRequested}
  alias Datumo.Erasure.RequestErasure

  @account %{
    "purpose" => "account",
    "erase" => "on_request",
    "holders" => [%{"type" => "app.UserRegistered", "tag" => "user"}]
  }

  # The deferral's date, read from the app's events, is tested in the
  # package (test/request_erasure_test.exs): an app's own event types can't
  # be a pack scenario's given.

  scenario "Asked to be forgotten, every purpose that may be erased is requested, due in a month" do
    given []

    decide %RequestErasure{
      subject_id: "u1",
      purposes: [],
      received_on: ~D[2026-12-12],
      rules: [@account]
    }

    expect {:ok,
            [
              %ErasureRequested{
                subject_id: "u1",
                purpose: "account",
                received_on: ~D[2026-12-12],
                due_on: ~D[2027-01-12]
              }
            ]}
  end

  scenario "A purpose already requested isn't requested again" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-12-01],
        due_on: ~D[2027-01-01]
      }
    ]

    decide %RequestErasure{
      subject_id: "u1",
      purposes: [],
      received_on: ~D[2026-12-12],
      rules: [@account]
    }

    expect {:error, :already_requested}
  end

  scenario "Once completed, a new request is a new one" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2025-01-01],
        due_on: ~D[2025-02-01]
      },
      %ErasureCompleted{subject_id: "u1", purpose: "account", completed_on: ~D[2025-01-02]}
    ]

    decide %RequestErasure{
      subject_id: "u1",
      purposes: [],
      received_on: ~D[2026-12-12],
      rules: [@account]
    }

    expect {:ok, [%ErasureRequested{purpose: "account"}]}
  end

  scenario "A purpose the app doesn't keep data for is refused" do
    given []

    decide %RequestErasure{
      subject_id: "u1",
      purposes: ["marketing"],
      received_on: ~D[2026-12-12],
      rules: [@account]
    }

    expect {:error, :unknown_purpose}
  end
end
