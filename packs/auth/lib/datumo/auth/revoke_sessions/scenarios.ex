defmodule Datumo.Auth.RevokeSessions.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Revoke sessions"

  alias Datumo.Auth.Events.{AccountRegistered, SessionStarted, SessionsRevoked}
  alias Datumo.Auth.RevokeSessions

  scenario "Signed out everywhere: every session ends, this device opens a new one" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      }
    ]

    decide %RevokeSessions{
      account_id: "a1",
      reason: "sign_out_everywhere",
      fingerprint: "f9",
      revoked_at: "2026-12-14T10:00:00.123456Z"
    }

    expect {:ok,
            [
              %SessionsRevoked{
                account_id: "a1",
                before: "2026-12-14T10:00:00.123456Z",
                reason: "sign_out_everywhere"
              },
              %SessionStarted{
                account_id: "a1",
                fingerprint: "f9",
                started_at: "2026-12-14T10:00:00.123456Z"
              }
            ]}
  end

  scenario "An erasure ends them all, and keeps none" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      }
    ]

    decide %RevokeSessions{
      account_id: "a1",
      reason: "erasure",
      fingerprint: "f9",
      revoked_at: "2026-12-14T10:00:00Z"
    }

    expect {:ok, [%SessionsRevoked{account_id: "a1", reason: "erasure"}]}
  end

  scenario "No account, nothing to revoke" do
    given []

    decide %RevokeSessions{
      account_id: "a9",
      reason: "admin",
      revoked_at: "2026-12-14T10:00:00Z"
    }

    expect {:error, :unknown_account}
  end
end
