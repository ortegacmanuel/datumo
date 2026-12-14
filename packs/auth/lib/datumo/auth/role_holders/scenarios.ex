defmodule Datumo.Auth.RoleHolders.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Role holders"

  alias Datumo.Auth.Events.{RoleGranted, RoleRevoked}

  scenario "The accounts holding a role now" do
    given [
      %RoleGranted{account_id: "a1", role: "admin", granted_at: "2026-12-01T00:00:00Z"},
      %RoleGranted{account_id: "a2", role: "admin", granted_at: "2026-12-02T00:00:00Z"},
      %RoleGranted{account_id: "a3", role: "editor", granted_at: "2026-12-02T00:00:00Z"},
      %RoleRevoked{account_id: "a1", role: "admin", revoked_at: "2026-12-03T00:00:00Z"}
    ]

    read %{role: "admin"}

    expect ["a2"]
  end
end
