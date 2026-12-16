defmodule Datumo.Auth.InviteAccount.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Invite account"

  alias Datumo.Auth.Events.{AccountRegistered, InvitationSent, InvitationWithdrawn}
  alias Datumo.Auth.InviteAccount

  scenario "An email is invited: a pending account, with its roles and the app's context" do
    given []

    decide %InviteAccount{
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

    expect {:ok,
            [
              %InvitationSent{
                account_id: "a1",
                invitation_id: "i1",
                email: "ana@example.com",
                fingerprint: "f1",
                roles: ["admin"],
                context: %{"team" => "t7"},
                expires_at: "2026-12-17T10:00:00Z"
              }
            ]}
  end

  scenario "Invited again: the same account, a new link" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i0",
        email: "ana@example.com",
        fingerprint: "f0",
        roles: [],
        context: %{"team" => "t7"},
        locale: "es",
        expires_at: "2026-12-17T09:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-07T10:00:00Z"
      }
    ]

    decide %InviteAccount{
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

    expect {:ok, [%InvitationSent{account_id: "a1", invitation_id: "i1", fingerprint: "f1"}]}
  end

  scenario "An email with an account isn't invited" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      }
    ]

    decide %InviteAccount{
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

    expect {:error, :account_exists}
  end

  scenario "Withdrawn a moment ago, the address is still held" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i0",
        email: "ana@example.com",
        fingerprint: "f0",
        roles: ["admin"],
        context: %{"team" => "t7"},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T09:00:00Z"
      },
      %InvitationWithdrawn{
        account_id: "a1",
        invitation_id: "i0",
        withdrawn_at: "2026-12-14T09:30:00Z"
      }
    ]

    decide %InviteAccount{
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

    expect {:error, :invitation_being_withdrawn}
  end

  scenario "Pending for someone else: the invitation stays theirs" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i0",
        email: "ana@example.com",
        fingerprint: "f0",
        roles: [],
        context: %{"team" => "t7"},
        locale: "es",
        expires_at: "2026-12-16T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-13T10:00:00Z"
      }
    ]

    decide %InviteAccount{
      account_id: "a1",
      invitation_id: "i1",
      email: "ana@example.com",
      fingerprint: "f1",
      roles: [],
      context: %{"team" => "t9"},
      locale: "es",
      expires_at: "2026-12-17T10:00:00Z",
      invited_by: %{"system" => true},
      invited_at: "2026-12-14T10:00:00Z"
    }

    expect {:error, :invited_elsewhere}
  end

  scenario "Pending for someone else, its link expired: invited anew" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i0",
        email: "ana@example.com",
        fingerprint: "f0",
        roles: [],
        context: %{"team" => "t7"},
        locale: "es",
        expires_at: "2026-12-10T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-07T10:00:00Z"
      }
    ]

    decide %InviteAccount{
      account_id: "a1",
      invitation_id: "i1",
      email: "ana@example.com",
      fingerprint: "f1",
      roles: [],
      context: %{"team" => "t9"},
      locale: "es",
      expires_at: "2026-12-17T10:00:00Z",
      invited_by: %{"system" => true},
      invited_at: "2026-12-14T10:00:00Z"
    }

    expect {:ok,
            [%InvitationSent{account_id: "a1", invitation_id: "i1", context: %{"team" => "t9"}}]}
  end
end
