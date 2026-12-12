defmodule Datumo.Auth.GrantRole.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Grant role"

  alias Datumo.Auth.Events.{AccountRegistered, RoleGranted}
  alias Datumo.Auth.GrantRole

  scenario "The account gets the role" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T10:00:00Z"
      }
    ]

    decide %GrantRole{account_id: "a1", role: "admin", granted_at: "2026-12-12T10:00:00Z"}

    expect {:ok,
            [%RoleGranted{account_id: "a1", role: "admin", granted_at: "2026-12-12T10:00:00Z"}]}
  end

  scenario "A role the account has isn't granted again" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T10:00:00Z"
      },
      %RoleGranted{account_id: "a1", role: "admin", granted_at: "2026-12-02T00:00:00Z"}
    ]

    decide %GrantRole{account_id: "a1", role: "admin", granted_at: "2026-12-12T10:00:00Z"}
    expect {:error, :already_granted}
  end

  scenario "No account, no role" do
    given []
    decide %GrantRole{account_id: "a1", role: "admin", granted_at: "2026-12-12T10:00:00Z"}
    expect {:error, :unknown_account}
  end
end
