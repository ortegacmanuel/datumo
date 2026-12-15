defmodule Datumo.Auth.StartSession.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Start session"

  alias Datumo.Auth.Events.{AccountImported, AccountRegistered, PasswordRehashed, SessionStarted}
  alias Datumo.Auth.StartSession

  # "correct horse battery staple", hashed cheaply (test parameters).

  scenario "The right password starts a session, known by the token's fingerprint" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash:
          "$argon2id$v=19$m=256,t=1,p=4$qyh6jGVrk6HqcK0PffmUgw$u4PtGvQ+xg2sdY9wgCQKg0xfTy90iDpFp82YD1FXFa0",
        registered_at: "2026-12-01T10:00:00Z"
      }
    ]

    decide %StartSession{
      email: "ana@example.com",
      password: "correct horse battery staple",
      account_id: "a1",
      fingerprint: "f1",
      started_at: "2026-12-12T10:00:00Z"
    }

    expect {:ok,
            [
              %SessionStarted{
                account_id: "a1",
                fingerprint: "f1",
                started_at: "2026-12-12T10:00:00Z"
              }
            ]}
  end

  scenario "A wrong password is invalid credentials" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "ana@example.com",
        password_hash:
          "$argon2id$v=19$m=256,t=1,p=4$qyh6jGVrk6HqcK0PffmUgw$u4PtGvQ+xg2sdY9wgCQKg0xfTy90iDpFp82YD1FXFa0",
        registered_at: "2026-12-01T10:00:00Z"
      }
    ]

    decide %StartSession{
      email: "ana@example.com",
      password: "correct horse battery stable",
      account_id: "a1",
      fingerprint: "f1",
      started_at: "2026-12-12T10:00:00Z"
    }

    expect {:error, :invalid_credentials}
  end

  scenario "An email without an account is the same error" do
    given []

    decide %StartSession{
      email: "nadie@example.com",
      password: "correct horse battery staple",
      account_id: nil,
      fingerprint: "f1",
      started_at: "2026-12-12T10:00:00Z"
    }

    expect {:error, :invalid_credentials}
  end

  # Only with bcrypt_elixir among the app's dependencies (it's optional):
  # without it an imported bcrypt hash can't sign in, and an app that never
  # imports one doesn't need it.
  if Code.ensure_loaded?(Bcrypt) do
    scenario "An imported bcrypt hash signs in, and becomes Argon2id" do
      given [
        %AccountImported{
          account_id: "a1",
          email: "ana@example.com",
          password_hash: "$2b$04$JgfMR9BSqGOEBNjSRum6yu1Y7TG4n6Icxxwz0dN46F80.RFAUDrnG",
          registered_at: "2026-03-01T09:00:00Z",
          imported_from: "namu.UsuarioRegistrado"
        }
      ]

      decide %StartSession{
        email: "ana@example.com",
        password: "correct horse battery staple",
        account_id: "a1",
        fingerprint: "f1",
        started_at: "2026-12-12T10:00:00Z"
      }

      expect {:ok,
              [
                %SessionStarted{account_id: "a1", fingerprint: "f1"},
                %PasswordRehashed{
                  account_id: "a1",
                  password_hash: "$argon2id$" <> _,
                  rehashed_at: "2026-12-12T10:00:00Z"
                }
              ]}
    end
  end

  scenario "Once rehashed, the new hash is the one checked" do
    given [
      %AccountImported{
        account_id: "a1",
        email: "ana@example.com",
        password_hash: "$2b$04$someoneelsesoldhashxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx",
        registered_at: "2026-03-01T09:00:00Z",
        imported_from: "namu.UsuarioRegistrado"
      },
      %PasswordRehashed{
        account_id: "a1",
        password_hash:
          "$argon2id$v=19$m=256,t=1,p=4$qyh6jGVrk6HqcK0PffmUgw$u4PtGvQ+xg2sdY9wgCQKg0xfTy90iDpFp82YD1FXFa0",
        rehashed_at: "2026-12-01T00:00:00Z"
      }
    ]

    decide %StartSession{
      email: "ana@example.com",
      password: "correct horse battery staple",
      account_id: "a1",
      fingerprint: "f1",
      started_at: "2026-12-12T10:00:00Z"
    }

    expect {:ok, [%SessionStarted{account_id: "a1"}]}
  end

  scenario "An erased account no longer signs in" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "",
        password_hash: "",
        registered_at: "2026-12-01T10:00:00Z"
      }
    ]

    decide %StartSession{
      email: "ana@example.com",
      password: "correct horse battery staple",
      account_id: "a1",
      fingerprint: "f1",
      started_at: "2026-12-12T10:00:00Z"
    }

    expect {:error, :invalid_credentials}
  end
end
