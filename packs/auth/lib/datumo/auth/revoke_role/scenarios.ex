defmodule Datumo.Auth.RevokeRole.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Revoke role"

  alias Datumo.Auth.Events.{AccountRegistered, RoleGranted, RoleRevoked}
  alias Datumo.Auth.RevokeRole

  scenario "The account loses the role" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T10:00:00Z"
      },
      %RoleGranted{account_id: "a1", role: "admin", granted_at: "2026-12-02T00:00:00Z"}
    ]

    decide %RevokeRole{account_id: "a1", role: "admin", revoked_at: "2026-12-12T10:00:00Z"}

    expect {:ok,
            [%RoleRevoked{account_id: "a1", role: "admin", revoked_at: "2026-12-12T10:00:00Z"}]}
  end

  scenario "A role the account doesn't have can't be revoked" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T10:00:00Z"
      }
    ]

    decide %RevokeRole{account_id: "a1", role: "admin", revoked_at: "2026-12-12T10:00:00Z"}
    expect {:error, :not_granted}
  end

  scenario "No account, nothing to revoke" do
    given []
    decide %RevokeRole{account_id: "a1", role: "admin", revoked_at: "2026-12-12T10:00:00Z"}
    expect {:error, :unknown_account}
  end
end
