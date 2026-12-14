defmodule Datumo.Auth.ResetPassword.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Reset password"

  alias Datumo.Auth.Events.{
    AccountRegistered,
    PasswordChanged,
    PasswordReset,
    PasswordResetRequested,
    SessionsRevoked
  }

  alias Datumo.Auth.ResetPassword

  scenario "The latest link, in time: the password is reset and every session ends" do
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

    decide %ResetPassword{
      fingerprint: "f1",
      password_hash: "$argon2id$new",
      reset_at: "2026-12-14T10:30:00Z"
    }

    expect {:ok,
            [
              %PasswordReset{
                account_id: "a1",
                request_id: "r1",
                password_hash: "$argon2id$new",
                locale: "es"
              },
              %SessionsRevoked{
                account_id: "a1",
                before: "2026-12-14T10:30:00Z",
                reason: "password_reset"
              }
            ]}
  end

  scenario "An earlier link doesn't work once a newer one is asked for" do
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
        expires_at: "2026-12-14T11:00:00Z",
        requested_at: "2026-12-14T10:00:00Z"
      }
    ]

    decide %ResetPassword{
      fingerprint: "f1",
      password_hash: "$argon2id$new",
      reset_at: "2026-12-14T10:30:00Z"
    }

    expect {:error, :invalid_link}
  end

  scenario "Used once, never again" do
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
        password_hash: "$argon2id$y",
        locale: "es",
        reset_at: "2026-12-14T10:20:00Z"
      }
    ]

    decide %ResetPassword{
      fingerprint: "f1",
      password_hash: "$argon2id$new",
      reset_at: "2026-12-14T10:30:00Z"
    }

    expect {:error, :invalid_link}
  end

  scenario "A password changed since voids the link" do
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
      %PasswordChanged{
        account_id: "a1",
        request_id: "c1",
        password_hash: "$argon2id$z",
        locale: "es",
        changed_at: "2026-12-14T10:10:00Z"
      }
    ]

    decide %ResetPassword{
      fingerprint: "f1",
      password_hash: "$argon2id$new",
      reset_at: "2026-12-14T10:30:00Z"
    }

    expect {:error, :invalid_link}
  end

  scenario "Past its hour, the link has expired" do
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

    decide %ResetPassword{
      fingerprint: "f1",
      password_hash: "$argon2id$new",
      reset_at: "2026-12-14T11:00:01Z"
    }

    expect {:error, :link_expired}
  end
end
