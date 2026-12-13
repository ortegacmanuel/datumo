defmodule Datumo.Auth do
  @moduledoc """
  Accounts, sign-in, sessions, API keys and roles as a Datumo pack: every
  fact an event, every rule a decider with its scenarios. One line in the
  app's model:

      pack Datumo.Auth,
        version: 1,
        hooks: MyApp.Packs.Auth,
        roles: [:admin],
        labels: [chapter: "Cuentas y acceso", "Start session": "Iniciar sesión"],
        access: [
          "Register account": :admin,
          "Start session": :public,
          "Renew session": :public,
          "End session": :public,
          "Account": :signed_in,
          "Grant role": :admin
        ]

  The app declares the purpose `:account` in its `personal_purposes`: the
  email (unique) and the password's hash are personal, in the vault, so the
  app runs the personal data layer (`Datumo.Store.Personal`), and the
  erasure pack forgets them on request.

  ## Settings

    * `roles:` the app's roles, atoms (`[:admin]`); "Grant role" takes no other.
    * `min_password:` (15) and `max_password:` (64): a new password's length.
    * `session_days:` (30), `renew_after_days:` (7), `grace_seconds:` (120):
      a session's life (`Datumo.Auth.Session`).
    * `sign_in_per_minute:` (10) attempts per email, and
      `sign_in_per_ip_minute:` (60) per IP address (`Datumo.Auth.Throttle`).
    * `cookie:` (`"datumo_session"`): the session cookie's name (`Datumo.Auth.Plug`).
    * `session:` (`""`): with a key, the token lives in the Plug session under
      it instead of its own cookie, for Phoenix LiveView (`Datumo.Auth.Plug`).

  ## Hooks the app writes

    * `may_register?(registered_by, email)`: whether this caller may
      register an account for this email (`registered_by` is the actor as
      the app's identity audits it). A no refuses the command, nothing written.
    * `weak_password?(password, email)`: whether a new password is too common
      for the app (its lists, its own words). `false` keeps only the length rule.

  ## Who is calling

  `Datumo.Auth.Identity` turns a session token or an API key into an actor,
  `%{account_id:, roles:, key_id:}`, for the app's identity to use or wrap;
  `Datumo.Auth.Plug` reads the cookie on every request and renews it when
  it's due.
  """
  use Datumo.Pack,
    namespace: "datumo.auth",
    versions: [{1, Datumo.Auth.Model.V1}],
    options: [
      roles: {:list, []},
      min_password: {:integer, 15},
      max_password: {:integer, 64},
      session_days: {:integer, 30},
      renew_after_days: {:integer, 7},
      grace_seconds: {:integer, 120},
      sign_in_per_minute: {:integer, 10},
      sign_in_per_ip_minute: {:integer, 60},
      cookie: {:string, "datumo_session"},
      session: {:string, ""}
    ],
    hooks: [may_register?: 2, weak_password?: 2]

  @doc false
  # `mix datumo.check`: what the pack needs of the app's model.
  def problems(model, %Datumo.Pack.Use{settings: settings}) do
    roles = settings.roles

    purpose =
      if Enum.any?(model.purposes, &(&1.name == :account)),
        do: [],
        else: [
          "the app's `personal_purposes` must declare `purpose :account` (the account's email and password)"
        ]

    roles_problems =
      if is_list(roles) and Enum.all?(roles, &is_atom/1),
        do: [],
        else: ["`roles:` is a list of atoms, not #{inspect(roles)}"]

    purpose ++ roles_problems
  end
end
