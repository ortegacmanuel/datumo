defmodule Datumo.Auth.ChangePassword.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Change password"

  alias Datumo.Auth.ChangePassword

  alias Datumo.Auth.Events.{
    AccountRegistered,
    PasswordChanged,
    SessionRenewed,
    SessionStarted,
    SessionsRevoked
  }

  scenario "Signed in a few minutes ago: the password changes, other sessions end, this one goes on" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      },
      %SessionStarted{
        account_id: "a1",
        fingerprint: "s1",
        started_at: "2026-12-14T10:00:00Z"
      }
    ]

    decide %ChangePassword{
      account_id: "a1",
      session_fingerprint: "s1",
      password_hash: "$argon2id$new",
      fingerprint: "s2",
      request_id: "r1",
      locale: "es",
      changed_at: "2026-12-14T10:10:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect {:ok,
            [
              %PasswordChanged{
                account_id: "a1",
                request_id: "r1",
                password_hash: "$argon2id$new"
              },
              %SessionsRevoked{
                account_id: "a1",
                before: "2026-12-14T10:10:00Z",
                reason: "password_changed"
              },
              %SessionStarted{
                account_id: "a1",
                fingerprint: "s2",
                started_at: "2026-12-14T10:10:00Z"
              }
            ]}
  end

  scenario "A session signed in long ago needs the current password" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      },
      %SessionStarted{
        account_id: "a1",
        fingerprint: "s1",
        started_at: "2026-12-14T09:00:00Z"
      }
    ]

    decide %ChangePassword{
      account_id: "a1",
      session_fingerprint: "s1",
      password_hash: "$argon2id$new",
      fingerprint: "s2",
      request_id: "r1",
      locale: "es",
      changed_at: "2026-12-14T10:10:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect {:error, :reauthenticate}
  end

  scenario "A renewed session isn't a recent sign-in" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      },
      %SessionRenewed{
        account_id: "a1",
        previous_fingerprint: "s0",
        fingerprint: "s1",
        renewed_at: "2026-12-14T10:05:00Z"
      }
    ]

    decide %ChangePassword{
      account_id: "a1",
      session_fingerprint: "s1",
      password_hash: "$argon2id$new",
      fingerprint: "s2",
      request_id: "r1",
      locale: "es",
      changed_at: "2026-12-14T10:10:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect {:error, :reauthenticate}
  end

  scenario "Someone else's session doesn't count" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      },
      %SessionStarted{
        account_id: "a2",
        fingerprint: "s1",
        started_at: "2026-12-14T10:00:00Z"
      }
    ]

    decide %ChangePassword{
      account_id: "a1",
      session_fingerprint: "s1",
      password_hash: "$argon2id$new",
      fingerprint: "s2",
      request_id: "r1",
      locale: "es",
      changed_at: "2026-12-14T10:10:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect {:error, :reauthenticate}
  end

  scenario "A wrong current password is refused, even signed in a few minutes ago" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      },
      %SessionStarted{
        account_id: "a1",
        fingerprint: "s1",
        started_at: "2026-12-14T10:00:00Z"
      }
    ]

    decide %ChangePassword{
      account_id: "a1",
      current_password: "not the password at all",
      session_fingerprint: "s1",
      password_hash: "$argon2id$new",
      fingerprint: "s2",
      request_id: "r1",
      locale: "es",
      changed_at: "2026-12-14T10:10:00Z",
      rule: %{session_days: 30, renew_after_days: 7, grace_seconds: 120}
    }

    expect {:error, :wrong_password}
  end
end
