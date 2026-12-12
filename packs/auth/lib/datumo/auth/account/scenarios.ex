defmodule Datumo.Auth.Account.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Account"

  alias Datumo.Auth.Events.{AccountRegistered, RoleGranted, RoleRevoked}

  scenario "The account, with the roles it has now" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-12T10:00:00Z"
      },
      %RoleGranted{account_id: "a1", role: "admin", granted_at: "2026-12-12T11:00:00Z"},
      %RoleGranted{account_id: "a1", role: "auditor", granted_at: "2026-12-12T11:00:00Z"},
      %RoleRevoked{account_id: "a1", role: "auditor", revoked_at: "2026-12-12T12:00:00Z"}
    ]

    read %{account_id: "a1"}

    expect %{
      account_id: "a1",
      email: "ana@example.com",
      roles: ["admin"],
      registered_at: "2026-12-12T10:00:00Z"
    }
  end

  scenario "No account, nothing" do
    given []
    read %{account_id: "a9"}
    expect nil
  end
end
