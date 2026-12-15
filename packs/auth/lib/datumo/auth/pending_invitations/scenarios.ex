defmodule Datumo.Auth.PendingInvitations.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Pending invitations"

  alias Datumo.Auth.Events.{InvitationAccepted, InvitationSent, InvitationWithdrawn}

  scenario "Invited and not accepted yet: on the list, the most recent first" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i1",
        email: "ana@example.com",
        fingerprint: "f-i1",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-18T10:00:00Z",
        invited_by: %{"kind" => "account", "id" => "admin"},
        invited_at: "2026-12-15T09:00:00Z"
      },
      %InvitationSent{
        account_id: "a2",
        invitation_id: "i2",
        email: "bea@example.com",
        fingerprint: "f-i2",
        roles: ["admin"],
        context: %{},
        locale: "es",
        expires_at: "2026-12-18T10:00:00Z",
        invited_by: %{"kind" => "account", "id" => "admin"},
        invited_at: "2026-12-15T10:00:00Z"
      }
    ]

    read %{}

    expect [
      %{
        account_id: "a2",
        invitation_id: "i2",
        email: "bea@example.com",
        roles: ["admin"],
        invited_at: "2026-12-15T10:00:00Z",
        expires_at: "2026-12-18T10:00:00Z"
      },
      %{
        account_id: "a1",
        invitation_id: "i1",
        email: "ana@example.com",
        roles: [],
        invited_at: "2026-12-15T09:00:00Z",
        expires_at: "2026-12-18T10:00:00Z"
      }
    ]
  end

  scenario "Invited again: one row, with the newest link" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i1",
        email: "ana@example.com",
        fingerprint: "f-i1",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-18T10:00:00Z",
        invited_by: %{"kind" => "account", "id" => "admin"},
        invited_at: "2026-12-15T09:00:00Z"
      },
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i2",
        email: "ana@example.com",
        fingerprint: "f-i2",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-18T10:00:00Z",
        invited_by: %{"kind" => "account", "id" => "admin"},
        invited_at: "2026-12-15T11:00:00Z"
      }
    ]

    read %{}

    expect [
      %{
        account_id: "a1",
        invitation_id: "i2",
        email: "ana@example.com",
        roles: [],
        invited_at: "2026-12-15T11:00:00Z",
        expires_at: "2026-12-18T10:00:00Z"
      }
    ]
  end

  scenario "Accepted or withdrawn: off the list" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i1",
        email: "ana@example.com",
        fingerprint: "f-i1",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-18T10:00:00Z",
        invited_by: %{"kind" => "account", "id" => "admin"},
        invited_at: "2026-12-15T09:00:00Z"
      },
      %InvitationSent{
        account_id: "a2",
        invitation_id: "i2",
        email: "bea@example.com",
        fingerprint: "f-i2",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-18T10:00:00Z",
        invited_by: %{"kind" => "account", "id" => "admin"},
        invited_at: "2026-12-15T10:00:00Z"
      },
      %InvitationAccepted{
        account_id: "a1",
        invitation_id: "i1",
        password_hash: "$argon2id$x",
        context: %{},
        accepted_at: "2026-12-15T12:00:00Z"
      },
      %InvitationWithdrawn{
        account_id: "a2",
        invitation_id: "i2",
        withdrawn_at: "2026-12-15T12:00:00Z"
      }
    ]

    read %{}

    expect []
  end
end
