defmodule Datumo.Auth.ApiKeys.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "API keys"

  alias Datumo.Auth.Events.{ApiKeyIssued, ApiKeyRevoked}

  scenario "The account's keys, newest first, with the revoked ones" do
    given [
      %ApiKeyIssued{
        key_id: "k1",
        account_id: "a1",
        name: "ERP",
        fingerprint: "t1",
        issued_at: "2026-12-01T00:00:00Z"
      },
      %ApiKeyIssued{
        key_id: "k2",
        account_id: "a1",
        name: "BI",
        fingerprint: "t2",
        issued_at: "2026-12-02T00:00:00Z"
      },
      %ApiKeyRevoked{
        key_id: "k1",
        account_id: "a1",
        fingerprint: "t1",
        revoked_at: "2026-12-03T00:00:00Z"
      }
    ]

    read %{account_id: "a1"}

    expect [
      %{key_id: "k2", name: "BI", issued_at: "2026-12-02T00:00:00Z", revoked_at: nil},
      %{key_id: "k1", name: "ERP", revoked_at: "2026-12-03T00:00:00Z"}
    ]
  end
end
