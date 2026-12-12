defmodule Datumo.Auth.RevokeApiKey.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Revoke API key"

  alias Datumo.Auth.Events.{ApiKeyIssued, ApiKeyRevoked}
  alias Datumo.Auth.RevokeApiKey

  scenario "The account's key stops working" do
    given [
      %ApiKeyIssued{
        key_id: "k1",
        account_id: "a1",
        name: "ERP sync",
        fingerprint: "t1",
        issued_at: "2026-12-01T10:00:00Z"
      }
    ]

    decide %RevokeApiKey{key_id: "k1", account_id: "a1", revoked_at: "2026-12-12T10:00:00Z"}

    expect {:ok,
            [
              %ApiKeyRevoked{
                key_id: "k1",
                account_id: "a1",
                fingerprint: "t1",
                revoked_at: "2026-12-12T10:00:00Z"
              }
            ]}
  end

  scenario "Another account's key is unknown" do
    given [
      %ApiKeyIssued{
        key_id: "k1",
        account_id: "a1",
        name: "ERP sync",
        fingerprint: "t1",
        issued_at: "2026-12-01T10:00:00Z"
      }
    ]

    decide %RevokeApiKey{key_id: "k1", account_id: "a2", revoked_at: "2026-12-12T10:00:00Z"}
    expect {:error, :unknown_key}
  end

  scenario "A key revoked once is revoked" do
    given [
      %ApiKeyIssued{
        key_id: "k1",
        account_id: "a1",
        name: "ERP sync",
        fingerprint: "t1",
        issued_at: "2026-12-01T10:00:00Z"
      },
      %ApiKeyRevoked{
        key_id: "k1",
        account_id: "a1",
        fingerprint: "t1",
        revoked_at: "2026-12-05T00:00:00Z"
      }
    ]

    decide %RevokeApiKey{key_id: "k1", account_id: "a1", revoked_at: "2026-12-12T10:00:00Z"}
    expect {:error, :already_revoked}
  end

  scenario "No key, nothing to revoke" do
    given []
    decide %RevokeApiKey{key_id: "k1", account_id: "a1", revoked_at: "2026-12-12T10:00:00Z"}
    expect {:error, :unknown_key}
  end
end
