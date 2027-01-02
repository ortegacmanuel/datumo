defmodule Datumo.Auth.AccountEmails.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Account emails to send"

  alias Datumo.Auth.Events.{
    AccountEmailCancelled,
    AccountEmailSent,
    InvitationAccepted,
    InvitationSent,
    PasswordChanged,
    PasswordReset,
    PasswordResetRequested
  }

  scenario "Each mail owed once, the oldest first, until it's sent or cancelled" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i1",
        email: "x@example.com",
        fingerprint: "f-i1",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      },
      %PasswordResetRequested{
        account_id: "a2",
        request_id: "r1",
        fingerprint: "fr",
        locale: "en",
        expires_at: "2026-12-14T11:00:00Z",
        requested_at: "2026-12-14T10:00:00Z"
      },
      %PasswordChanged{
        account_id: "a3",
        request_id: "c1",
        password_hash: "$argon2id$x",
        locale: "es",
        changed_at: "2026-12-14T10:00:00Z"
      },
      %InvitationSent{
        account_id: "a4",
        invitation_id: "i2",
        email: "x@example.com",
        fingerprint: "f-i2",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      },
      %AccountEmailSent{
        request_id: "i2",
        account_id: "a4",
        kind: "invitation",
        provider_id: "p1",
        sent_at: "2026-12-14T10:01:00Z"
      }
    ]

    read %{now: "2026-12-14T10:30:00Z"}

    expect [
      %{request_id: "i1", account_id: "a1", kind: "invitation", locale: "es"},
      %{request_id: "r1", account_id: "a2", kind: "password_reset", locale: "en"},
      %{request_id: "c1", account_id: "a3", kind: "password_changed"}
    ]
  end

  scenario "A link that has expired isn't owed; a voided or accepted invitation neither" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i1",
        email: "x@example.com",
        fingerprint: "f-i1",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-14T11:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      },
      %InvitationSent{
        account_id: "a2",
        invitation_id: "i2",
        email: "x@example.com",
        fingerprint: "f-i2",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      },
      %InvitationSent{
        account_id: "a2",
        invitation_id: "i3",
        email: "x@example.com",
        fingerprint: "f-i3",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      },
      %InvitationSent{
        account_id: "a3",
        invitation_id: "i4",
        email: "x@example.com",
        fingerprint: "f-i4",
        roles: [],
        context: %{},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T10:00:00Z"
      },
      %InvitationAccepted{
        account_id: "a3",
        invitation_id: "i4",
        password_hash: "$argon2id$x",
        context: %{},
        accepted_at: "2026-12-14T10:05:00Z"
      }
    ]

    read %{now: "2026-12-14T12:00:00Z"}

    expect [%{request_id: "i3", account_id: "a2", kind: "invitation"}]
  end

  scenario "A reset used: its link isn't owed, the notice is" do
    given [
      %PasswordResetRequested{
        account_id: "a1",
        request_id: "r1",
        fingerprint: "fr",
        locale: "es",
        expires_at: "2026-12-14T11:00:00Z",
        requested_at: "2026-12-14T10:00:00Z"
      },
      %PasswordReset{
        account_id: "a1",
        request_id: "r1",
        password_hash: "$argon2id$x",
        locale: "es",
        reset_at: "2026-12-14T10:10:00Z"
      },
      %AccountEmailCancelled{
        request_id: "zz",
        account_id: "a9",
        kind: "invitation",
        reason: "erased",
        cancelled_at: "2026-12-14T10:00:00Z"
      }
    ]

    read %{now: "2026-12-14T10:30:00Z"}

    expect [%{request_id: "r1", kind: "password_reset_done", locale: "es"}]
  end
end
