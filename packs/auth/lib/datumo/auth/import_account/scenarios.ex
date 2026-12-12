defmodule Datumo.Auth.ImportAccount.Scenarios do
  @moduledoc false
  use Datumo.Model.Scenarios, slice: "Import account"

  alias Datumo.Auth.Events.AccountImported
  alias Datumo.Auth.ImportAccount

  scenario "An account from before keeps its id, its email and its hash" do
    given []

    decide %ImportAccount{
      account_id: "u-17",
      email: "ana@example.com",
      password_hash: "$2b$12$abcdefghijklmnopqrstuu",
      registered_at: "2026-03-01T09:00:00Z",
      imported_from: "namu.UsuarioRegistrado"
    }

    expect {:ok,
            [
              %AccountImported{
                account_id: "u-17",
                email: "ana@example.com",
                password_hash: "$2b$12$abcdefghijklmnopqrstuu",
                imported_from: "namu.UsuarioRegistrado"
              }
            ]}
  end

  scenario "An account already imported isn't imported again" do
    given [
      %AccountImported{
        account_id: "u-17",
        email: "ana@example.com",
        password_hash: "$2b$12$abcdefghijklmnopqrstuu",
        registered_at: "2026-03-01T09:00:00Z",
        imported_from: "namu.UsuarioRegistrado"
      }
    ]

    decide %ImportAccount{
      account_id: "u-17",
      email: "ana@example.com",
      password_hash: "$2b$12$abcdefghijklmnopqrstuu",
      registered_at: "2026-03-01T09:00:00Z",
      imported_from: "namu.UsuarioRegistrado"
    }

    expect {:error, :account_exists}
  end
end
