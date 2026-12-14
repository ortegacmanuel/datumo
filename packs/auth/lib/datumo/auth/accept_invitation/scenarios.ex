defmodule Datumo.Auth.AcceptInvitation.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Accept invitation"

  alias Datumo.Auth.AcceptInvitation
  alias Datumo.Auth.Events.{InvitationAccepted, InvitationSent, InvitationWithdrawn, RoleGranted}

  scenario "The link's holder chooses a password: active, with the invitation's roles" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i1",
        email: "ana@example.com",
        fingerprint: "f1",
        roles: ["admin"],
        context: %{"team" => "t7"},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      }
    ]

    decide %AcceptInvitation{
      fingerprint: "f1",
      password_hash: "$argon2id$v=19$m=65536,t=3,p=4$c2FsdA$aGFzaA",
      accepted_at: "2026-12-15T10:00:00Z"
    }

    expect {:ok,
            [
              %InvitationAccepted{
                account_id: "a1",
                invitation_id: "i1",
                password_hash: "$argon2id$" <> _,
                context: %{"team" => "t7"}
              },
              %RoleGranted{account_id: "a1", role: "admin"}
            ]}
  end

  scenario "An earlier link, voided by a new invitation, doesn't work" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i1",
        email: "ana@example.com",
        fingerprint: "f1",
        roles: ["admin"],
        context: %{"team" => "t7"},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      },
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i2",
        email: "ana@example.com",
        fingerprint: "f2",
        roles: ["admin"],
        context: %{"team" => "t7"},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      }
    ]

    decide %AcceptInvitation{
      fingerprint: "f1",
      password_hash: "$argon2id$v=19$m=65536,t=3,p=4$c2FsdA$aGFzaA",
      accepted_at: "2026-12-15T10:00:00Z"
    }

    expect {:error, :invalid_link}
  end

  scenario "Past its 72 hours, the link has expired" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i1",
        email: "ana@example.com",
        fingerprint: "f1",
        roles: ["admin"],
        context: %{"team" => "t7"},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      }
    ]

    decide %AcceptInvitation{
      fingerprint: "f1",
      password_hash: "$argon2id$v=19$m=65536,t=3,p=4$c2FsdA$aGFzaA",
      accepted_at: "2026-12-17T10:00:01Z"
    }

    expect {:error, :link_expired}
  end

  scenario "A withdrawn invitation can't be accepted" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i1",
        email: "ana@example.com",
        fingerprint: "f1",
        roles: ["admin"],
        context: %{"team" => "t7"},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      },
      %InvitationWithdrawn{
        account_id: "a1",
        invitation_id: "i1",
        withdrawn_at: "2026-12-14T11:00:00Z"
      }
    ]

    decide %AcceptInvitation{
      fingerprint: "f1",
      password_hash: "$argon2id$v=19$m=65536,t=3,p=4$c2FsdA$aGFzaA",
      accepted_at: "2026-12-15T10:00:00Z"
    }

    expect {:error, :invalid_link}
  end

  scenario "Accepted once, not twice" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i1",
        email: "ana@example.com",
        fingerprint: "f1",
        roles: ["admin"],
        context: %{"team" => "t7"},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      },
      %InvitationAccepted{
        account_id: "a1",
        invitation_id: "i1",
        password_hash: "$argon2id$x",
        context: %{},
        accepted_at: "2026-12-14T12:00:00Z"
      }
    ]

    decide %AcceptInvitation{
      fingerprint: "f1",
      password_hash: "$argon2id$v=19$m=65536,t=3,p=4$c2FsdA$aGFzaA",
      accepted_at: "2026-12-15T10:00:00Z"
    }

    expect {:error, :already_accepted}
  end
end
