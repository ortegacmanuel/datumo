defmodule Datumo.Auth.AccountLink.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Account link"

  alias Datumo.Auth.Events.{
    AccountRegistered,
    InvitationAccepted,
    InvitationSent,
    InvitationWithdrawn,
    PasswordReset,
    PasswordResetRequested
  }

  scenario "The latest reset link, not used yet: open until it expires" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      },
      %PasswordResetRequested{
        account_id: "a1",
        request_id: "r1",
        fingerprint: "f1",
        locale: "es",
        expires_at: "2026-12-14T11:00:00Z",
        requested_at: "2026-12-14T10:00:00Z"
      }
    ]

    read %{kind: "reset", fingerprint: "f1"}

    expect %{kind: "reset", state: "open", expires_at: "2026-12-14T11:00:00Z"}
  end

  scenario "A reset link already used: void" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      },
      %PasswordResetRequested{
        account_id: "a1",
        request_id: "r1",
        fingerprint: "f1",
        locale: "es",
        expires_at: "2026-12-14T11:00:00Z",
        requested_at: "2026-12-14T10:00:00Z"
      },
      %PasswordReset{
        account_id: "a1",
        request_id: "r1",
        password_hash: "$argon2id$new",
        locale: "es",
        reset_at: "2026-12-14T10:30:00Z"
      }
    ]

    read %{kind: "reset", fingerprint: "f1"}

    expect %{kind: "reset", state: "void", expires_at: nil}
  end

  scenario "An earlier reset link, once a newer one is asked for: void" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      },
      %PasswordResetRequested{
        account_id: "a1",
        request_id: "r1",
        fingerprint: "f1",
        locale: "es",
        expires_at: "2026-12-14T11:00:00Z",
        requested_at: "2026-12-14T10:00:00Z"
      },
      %PasswordResetRequested{
        account_id: "a1",
        request_id: "r2",
        fingerprint: "f2",
        locale: "es",
        expires_at: "2026-12-14T11:10:00Z",
        requested_at: "2026-12-14T10:10:00Z"
      }
    ]

    read %{kind: "reset", fingerprint: "f1"}

    expect %{kind: "reset", state: "void", expires_at: nil}
  end

  scenario "An invitation not accepted yet: open until it expires" do
    given [
      %InvitationSent{
        account_id: "a2",
        invitation_id: "i1",
        email: "bea@example.com",
        fingerprint: "g1",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-18T10:00:00Z",
        invited_by: %{"kind" => "account", "id" => "admin"},
        invited_at: "2026-12-15T10:00:00Z"
      }
    ]

    read %{kind: "invitation", fingerprint: "g1"}

    expect %{kind: "invitation", state: "open", expires_at: "2026-12-18T10:00:00Z"}
  end

  scenario "A withdrawn invitation: void" do
    given [
      %InvitationSent{
        account_id: "a2",
        invitation_id: "i1",
        email: "bea@example.com",
        fingerprint: "g1",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-18T10:00:00Z",
        invited_by: %{"kind" => "account", "id" => "admin"},
        invited_at: "2026-12-15T10:00:00Z"
      },
      %InvitationWithdrawn{
        account_id: "a2",
        invitation_id: "i1",
        withdrawn_at: "2026-12-15T11:00:00Z"
      }
    ]

    read %{kind: "invitation", fingerprint: "g1"}

    expect %{kind: "invitation", state: "void", expires_at: nil}
  end

  scenario "An invitation sent again: the earlier link is void" do
    given [
      %InvitationSent{
        account_id: "a2",
        invitation_id: "i1",
        email: "bea@example.com",
        fingerprint: "g1",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-18T10:00:00Z",
        invited_by: %{"kind" => "account", "id" => "admin"},
        invited_at: "2026-12-15T10:00:00Z"
      },
      %InvitationSent{
        account_id: "a2",
        invitation_id: "i2",
        email: "bea@example.com",
        fingerprint: "g2",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-18T12:00:00Z",
        invited_by: %{"kind" => "account", "id" => "admin"},
        invited_at: "2026-12-15T12:00:00Z"
      }
    ]

    read %{kind: "invitation", fingerprint: "g1"}

    expect %{kind: "invitation", state: "void", expires_at: nil}
  end

  scenario "An accepted invitation: accepted" do
    given [
      %InvitationSent{
        account_id: "a2",
        invitation_id: "i1",
        email: "bea@example.com",
        fingerprint: "g1",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-18T10:00:00Z",
        invited_by: %{"kind" => "account", "id" => "admin"},
        invited_at: "2026-12-15T10:00:00Z"
      },
      %InvitationAccepted{
        account_id: "a2",
        invitation_id: "i1",
        password_hash: "$argon2id$x",
        context: %{},
        accepted_at: "2026-12-15T11:00:00Z"
      }
    ]

    read %{kind: "invitation", fingerprint: "g1"}

    expect %{kind: "invitation", state: "accepted", expires_at: nil}
  end

  scenario "A token no link has: nothing" do
    given []

    read %{kind: "reset", fingerprint: "unknown"}

    expect nil
  end
end
