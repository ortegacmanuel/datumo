defmodule Datumo.Auth.KeyCaller.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Key caller"

  alias Datumo.Auth.Events.{ApiKeyIssued, ApiKeyRevoked}

  scenario "A key's token says whose it is" do
    given [
      %ApiKeyIssued{
        key_id: "k1",
        account_id: "a1",
        name: "ERP",
        fingerprint: "t1",
        issued_at: "2026-12-01T00:00:00Z"
      }
    ]

    read %{fingerprint: "t1"}
    expect %{key_id: "k1", account_id: "a1", valid: true}
  end

  scenario "A revoked key's token no longer works" do
    given [
      %ApiKeyIssued{
        key_id: "k1",
        account_id: "a1",
        name: "ERP",
        fingerprint: "t1",
        issued_at: "2026-12-01T00:00:00Z"
      },
      %ApiKeyRevoked{
        key_id: "k1",
        account_id: "a1",
        fingerprint: "t1",
        revoked_at: "2026-12-03T00:00:00Z"
      }
    ]

    read %{fingerprint: "t1"}
    expect %{key_id: "k1", valid: false}
  end

  scenario "A token no key has is no one's" do
    given [
      %ApiKeyIssued{
        key_id: "k1",
        account_id: "a1",
        name: "ERP",
        fingerprint: "t1",
        issued_at: "2026-12-01T00:00:00Z"
      }
    ]

    read %{fingerprint: "t9"}
    expect nil
  end
end
