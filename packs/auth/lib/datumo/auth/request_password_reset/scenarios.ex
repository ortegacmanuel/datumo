defmodule Datumo.Auth.RequestPasswordReset.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Request password reset"

  alias Datumo.Auth.Events.{
    AccountRegistered,
    InvitationSent,
    PasswordResetDeclined,
    PasswordResetRequested
  }

  alias Datumo.Auth.RequestPasswordReset

  scenario "An account's email: a link is owed, valid an hour" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      }
    ]

    decide %RequestPasswordReset{
      email: "ana@example.com",
      locale: "es",
      account_id: "a1",
      request_id: "r1",
      fingerprint: "f1",
      requested_at: "2026-12-14T10:00:00Z",
      expires_at: "2026-12-14T11:00:00Z"
    }

    expect {:ok,
            [
              %PasswordResetRequested{
                account_id: "a1",
                request_id: "r1",
                fingerprint: "f1",
                locale: "es",
                expires_at: "2026-12-14T11:00:00Z"
              }
            ]}
  end

  scenario "No account has the email: declined, the same answer" do
    given []

    decide %RequestPasswordReset{
      email: "ana@example.com",
      locale: "es",
      account_id: nil,
      request_id: "r1",
      fingerprint: "f1",
      requested_at: "2026-12-14T10:00:00Z",
      expires_at: "2026-12-14T11:00:00Z"
    }

    expect {:ok, [%PasswordResetDeclined{request_id: "r1", reason: "no_account"}]}
  end

  scenario "An invited account, not accepted yet, has no password to reset" do
    given [
      %InvitationSent{
        account_id: "a1",
        invitation_id: "i1",
        email: "ana@example.com",
        fingerprint: "fi",
        roles: ["admin"],
        context: %{"team" => "t7"},
        locale: "es",
        expires_at: "2026-12-17T10:00:00Z",
        invited_by: %{"system" => true},
        invited_at: "2026-12-14T09:00:00Z"
      }
    ]

    decide %RequestPasswordReset{
      email: "ana@example.com",
      locale: "es",
      account_id: "a1",
      request_id: "r1",
      fingerprint: "f1",
      requested_at: "2026-12-14T10:00:00Z",
      expires_at: "2026-12-14T11:00:00Z"
    }

    expect {:ok, [%PasswordResetDeclined{reason: "no_account"}]}
  end

  scenario "Asked less than 5 minutes ago: declined" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      },
      %PasswordResetRequested{
        account_id: "a1",
        request_id: "r0",
        fingerprint: "f-r0",
        locale: "es",
        expires_at: "2026-12-14T23:00:00Z",
        requested_at: "2026-12-14T09:57:00Z"
      }
    ]

    decide %RequestPasswordReset{
      email: "ana@example.com",
      locale: "es",
      account_id: "a1",
      request_id: "r1",
      fingerprint: "f1",
      requested_at: "2026-12-14T10:00:00Z",
      expires_at: "2026-12-14T11:00:00Z"
    }

    expect {:ok, [%PasswordResetDeclined{reason: "too_soon"}]}
  end

  scenario "Five times in the last hour: declined" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      },
      %PasswordResetRequested{
        account_id: "a1",
        request_id: "ra",
        fingerprint: "f-ra",
        locale: "es",
        expires_at: "2026-12-14T23:00:00Z",
        requested_at: "2026-12-14T09:10:00Z"
      },
      %PasswordResetRequested{
        account_id: "a1",
        request_id: "rb",
        fingerprint: "f-rb",
        locale: "es",
        expires_at: "2026-12-14T23:00:00Z",
        requested_at: "2026-12-14T09:20:00Z"
      },
      %PasswordResetRequested{
        account_id: "a1",
        request_id: "rc",
        fingerprint: "f-rc",
        locale: "es",
        expires_at: "2026-12-14T23:00:00Z",
        requested_at: "2026-12-14T09:30:00Z"
      },
      %PasswordResetRequested{
        account_id: "a1",
        request_id: "rd",
        fingerprint: "f-rd",
        locale: "es",
        expires_at: "2026-12-14T23:00:00Z",
        requested_at: "2026-12-14T09:40:00Z"
      },
      %PasswordResetRequested{
        account_id: "a1",
        request_id: "re",
        fingerprint: "f-re",
        locale: "es",
        expires_at: "2026-12-14T23:00:00Z",
        requested_at: "2026-12-14T09:50:00Z"
      }
    ]

    decide %RequestPasswordReset{
      email: "ana@example.com",
      locale: "es",
      account_id: "a1",
      request_id: "r1",
      fingerprint: "f1",
      requested_at: "2026-12-14T10:00:00Z",
      expires_at: "2026-12-14T11:00:00Z"
    }

    expect {:ok, [%PasswordResetDeclined{reason: "too_many"}]}
  end
end
