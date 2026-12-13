# datumo_auth

Accounts, sign-in, sessions, API keys and roles as a
[Datumo](https://hex.pm/packages/datumo) pack. Every fact is an event,
every rule a decider with its scenarios, and nothing secret is ever in an
event:

- a **password** lives only in its command. It leaves as an Argon2id hash,
  and that hash goes in the vault, outside the events
  (`Datumo.Store.Personal`);
- the **email** is personal and unique, also in the vault. It's never a tag,
  so erasing an account forgets it and frees it for someone else;
- a **token** (session cookie, API key) lives only in its command and with
  whoever holds it. Events and lookups use its fingerprint, `sha256(token)`.

## Bringing it in

```elixir
# mix.exs
{:datumo_auth, "~> 0.1"}
```

```sh
mix datumo.pack.install Datumo.Auth
```

That writes one line in `model.ex`, and the hooks module to write:

```elixir
pack Datumo.Auth,
  version: 1,
  hooks: MyApp.Packs.Auth,
  roles: [:admin],
  labels: [chapter: "Cuentas y acceso", "Start session": "Iniciar sesión"],
  access: [
    "Register account": :admin,
    "Account": :signed_in,
    "Start session": :public,
    "End session": :public,
    "Issue API key": :signed_in,
    "Revoke API key": :signed_in,
    "API keys": :signed_in,
    "Grant role": :admin,
    "Revoke role": :admin
  ]

personal_purposes do
  purpose :account, erase: :on_request
end
```

The app runs the personal data layer (`personal:` on `Datumo.App`). Its
identity is the pack's, or wraps it:

```elixir
use Datumo.Model, name: "My app", identity: Datumo.Auth.Identity
```

```elixir
# the router
plug :fetch_cookies
plug Datumo.Auth.Plug

# the sign-in screen
case Datumo.Auth.Plug.sign_in(conn, email, password) do
  {:ok, conn} -> redirect(conn, to: "/")
  {:error, _} -> render(conn, :sign_in, error: "Wrong email or password")
end
```

### With Phoenix LiveView

A LiveView's socket sees the Plug session, not the app's other cookies. Set
`session: "auth_token"` on the `pack` line and the token lives in the
session instead of its own cookie:

```elixir
# the router, in the :browser pipeline, after :fetch_session
plug Datumo.Auth.Plug

# an on_mount hook
def on_mount(:signed_in, _params, session, socket) do
  case Datumo.Auth.Identity.from_session(session["auth_token"]) do
    nil -> {:halt, Phoenix.LiveView.redirect(socket, to: "/sign-in")}
    actor -> {:cont, Phoenix.Component.assign(socket, :actor, actor)}
  end
end
```

Give the session cookie a `max_age` at least as long as a session
(`session_days:`, 30), or it ends when the browser closes.

## What it does

| Chapter | Slices | Events |
|---|---|---|
| Accounts | Register account, Import account, Account | AccountRegistered, AccountImported |
| Sessions | Start session, Renew session, End session, Session | SessionStarted, PasswordRehashed, SessionRenewed, SessionEnded |
| API keys | Issue API key, Revoke API key, API keys, Key caller | ApiKeyIssued, ApiKeyRevoked |
| Roles | Grant role, Revoke role | RoleGranted, RoleRevoked |

- **Passwords:** Argon2id (OWASP's first choice). A new password must be at
  least 15 characters and at most 64 (NIST SP 800-63B rev. 4), with no
  composition rules. The app's `weak_password?/2` turns away the common
  ones.
- **Sign-in:** one error, `:invalid_credentials`, after the same work
  whether or not the email has an account. Attempts are throttled per email
  (10 a minute) and per IP address (60), and nothing locks an account.
- **Imports:** **Import account** brings an account from where the app kept
  it before, with its bcrypt or Argon2id hash. A bcrypt hash still signs in
  (with `bcrypt_elixir` among the app's dependencies) and becomes Argon2id
  then.
- **Sessions:** they last 30 days, can be renewed once after 7, and the old
  token keeps working for 2 minutes after a renewal. `Datumo.Auth.Plug`
  renews them as requests come in.
- **API keys:** a key acts as its account, can't issue keys, and stops
  working when revoked. `Authorization: Bearer <token>`.
- **Roles:** only the app's own (`roles:`), granted by account id or email.
  `Datumo.Auth.Identity.allowed?/2` answers `:signed_in` and any role.

## Hooks the app writes

- `may_register?(registered_by, email)`: whether this caller may register
  this email. `registered_by` is the actor as the identity audits it, with
  its `"roles"`, or `%{"system" => true}`.
- `weak_password?(password, email)`: whether a new password is too common
  for this app.

## Settings

`roles:`, `min_password:` (15), `max_password:` (64), `session_days:` (30),
`renew_after_days:` (7), `grace_seconds:` (120), `sign_in_per_minute:` (10),
`sign_in_per_ip_minute:` (60), `cookie:` (`"datumo_session"`), `session:`
(`""`: the token in its own cookie; a key: in the Plug session, for
LiveView).

## Not yet

Password reset and email confirmation are planned for model version 2.
They need an email-sending hook.
