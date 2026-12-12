defmodule Datumo.Auth.RegisterAccount.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Register account"

  alias Datumo.Auth.Events.{AccountImported, AccountRegistered}
  alias Datumo.Auth.RegisterAccount

  scenario "An email and a password make an account, with the password's hash" do
    given []

    decide %RegisterAccount{
      account_id: "a1",
      email: "ana@example.com",
      password_hash: "$argon2id$v=19$m=65536,t=3,p=4$c2FsdA$aGFzaA",
      registered_at: "2026-12-12T10:00:00Z"
    }

    expect {:ok,
            [
              %AccountRegistered{
                account_id: "a1",
                email: "ana@example.com",
                password_hash: "$argon2id$" <> _,
                registered_at: "2026-12-12T10:00:00Z"
              }
            ]}
  end

  scenario "An email another account holds is taken" do
    given [
      %AccountImported{
        account_id: "a0",
        email: "Ana@Example.com",
        password_hash: "$2b$12$hash",
        registered_at: "2026-01-01T00:00:00Z",
        imported_from: "namu"
      }
    ]

    decide %RegisterAccount{
      account_id: "a1",
      email: "ana@example.com",
      password_hash: "$argon2id$v=19$m=65536,t=3,p=4$c2FsdA$aGFzaA",
      registered_at: "2026-12-12T10:00:00Z"
    }

    expect {:error, :email_taken}
  end

  scenario "An account id is never registered twice" do
    given [
      %AccountRegistered{
        account_id: "a1",
        email: "otra@example.com",
        password_hash: "$argon2id$x",
        registered_at: "2026-12-01T00:00:00Z"
      }
    ]

    decide %RegisterAccount{
      account_id: "a1",
      email: "ana@example.com",
      password_hash: "$argon2id$v=19$m=65536,t=3,p=4$c2FsdA$aGFzaA",
      registered_at: "2026-12-12T10:00:00Z"
    }

    expect {:error, :account_exists}
  end
end
