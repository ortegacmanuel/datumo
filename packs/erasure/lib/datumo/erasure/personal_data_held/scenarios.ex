defmodule Datumo.Erasure.PersonalDataHeld.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Personal data held"

  alias Datumo.Erasure.Events.{ErasureCompleted, ErasureDeferred, ErasureRequested}

  # Rules as the app's model gives them; the app's own events can't be a
  # pack scenario's given, so what's held is tested in the package
  # (test/personal_data_held_test.exs).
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

  scenario "Before any request, what asking would do to each purpose" do
    given []

    read %{subject_id: "u1", today: ~D[2026-12-14], rules: [@account]}

    expect %{
      subject_id: "u1",
      purposes: [
        %{
          purpose: "account",
          holds: false,
          on_request: :erase,
          until: nil,
          ground: nil,
          status: nil,
          due_on: nil
        }
      ]
    }
  end

  scenario "After a request, each purpose's status and the date it's due" do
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
        until: ~D[2031-12-12],
        ground: "Commercial code: 5 years"
      }
    ]

    read %{subject_id: "u1", today: ~D[2026-12-14], rules: [@account]}

    expect %{
      subject_id: "u1",
      purposes: [
        %{
          purpose: "account",
          holds: false,
          on_request: :erase,
          until: nil,
          ground: nil,
          status: :requested,
          due_on: ~D[2027-01-12]
        }
      ]
    }
  end

  scenario "Once erased, the purpose says so" do
    given [
      %ErasureRequested{
        subject_id: "u1",
        purpose: "account",
        received_on: ~D[2026-12-12],
        due_on: ~D[2027-01-12]
      },
      %ErasureCompleted{subject_id: "u1", purpose: "account", completed_on: ~D[2026-12-13]}
    ]

    read %{subject_id: "u1", today: ~D[2026-12-14], rules: [@account]}

    expect %{
      subject_id: "u1",
      purposes: [
        %{
          purpose: "account",
          holds: false,
          on_request: :erase,
          until: nil,
          ground: nil,
          status: :erased,
          due_on: nil
        }
      ]
    }
  end

  scenario "A purpose kept by law whose events don't tag the person: unknown, kept from today" do
    given []

    read %{subject_id: "u1", today: ~D[2026-12-14], rules: [@contracts]}

    expect %{
      subject_id: "u1",
      purposes: [
        %{
          purpose: "contracts",
          holds: :unknown,
          on_request: :keep,
          until: ~D[2031-12-14],
          ground: "Commercial code: 5 years",
          status: nil,
          due_on: nil
        }
      ]
    }
  end
end
