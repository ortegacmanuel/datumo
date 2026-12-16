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
mix datumo.pack.install Datumo.Auth --version 1 --set roles=admin
```

That writes one line in `model.ex`, the `:account` purpose, the vault's
config for development and the tests, and the hooks module to write. With
datumo_live, `mix datumo.live.install --auth` then gives the app its
sign-in page; Datumo's guide «People and sign-in» has the whole path.
Version 1 needs no mail; version 2 (below) needs `datumo_mail`.

The line, with the settings an app commonly adds:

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

## Model version 2: invitations, resets, the account mails

`version: 2` on the `pack` line adds, beside version 1 (whose events don't
change):

| Chapter | Slices | Events |
|---|---|---|
| Accounts | Invite account, Accept invitation, Withdraw invitation, Forget withdrawn invitation (automation), Invitations to forget | InvitationSent, InvitationAccepted, InvitationWithdrawn, InvitationForgotten |
| Sessions | Revoke sessions | SessionsRevoked |
| Passwords | Change password, Request password reset, Reset password | PasswordChanged, PasswordResetRequested, PasswordResetDeclined, PasswordReset |
| Account emails | Account emails to send, Send account email (automation) | AccountEmailSent, AccountEmailCancelled |
| Roles | Role holders | |

It needs the mail capability and a secret for the links:

```elixir
# mix.exs
{:datumo_auth, "~> 0.1.2"},
{:datumo_mail, "~> 0.1"}
```

```sh
mix datumo.capability.install Datumo.Mail   # config for dev, test, prod
mix datumo.deploy.setup root@SERVER          # adds MY_APP_TOKEN_SECRET and MAIL_* to .env
```

And two more hooks: `link(kind, token)`, the app's URL for the link, and
`email(kind, assigns)`, the mail as a `%Swoosh.Email{}` (see
`Datumo.Auth`). New settings: `sign_up: :open | :invite_only` and
`invite: :admin` (a role, `:signed_in`, or `false`).

- **Invitations:** for everyone, not only admins' accounts: the person
  chooses their own password. The invitation may carry roles (only those
  the inviter could grant) and the app's `context`, a map that comes back
  in `InvitationAccepted` for the app's own automation ("add them to team
  7"). Keep ids in it, nothing more: the facts are the app's events. The
  link lasts 72 hours; inviting again sends a new one and voids the old,
  but an email pending for another `context` is refused
  (`:invited_elsewhere`) while its link is open. A withdrawn invitation's
  email is forgotten soon after, so the address is free again.
- **These invitations are the app's to people** (an admin brings someone
  in). An invitation into the app's own group (a person invited by a
  company into that company, with its own rules, list and withdrawal) is a
  different thing: model it as the app's own slices and events, using the
  pack for the account, the session and the link token
  (`Datumo.Auth.Link`). See "Packs: use, supersede, eject" in
  [The Datumo Way](https://hexdocs.pm/datumo/the-datumo-way.html).
- **The first admin**, without a password in any shell:

  ```sh
  mix datumo.auth.invite_admin root@SERVER you@example.com
  ```

  It runs `Datumo.Auth.invite_admin/2` in the running app (`bin/<app>
  rpc`) and prints the link, which works before mail is set up. Refused
  when someone already has the role, unless `--force`.
- **Sign out everywhere:** `Datumo.Auth.Plug.sign_out_everywhere(conn)`
  ends every session of the account and keeps this device on a new one.
- **Change password:** `Datumo.Auth.Plug.change_password(conn, current,
  new)`, with the current password, or within 20 minutes of signing in on
  this device (`{:error, :reauthenticate}` otherwise). A current password
  that's given must be right, even then (`{:error, :wrong_password}`).
  Other sessions end,
  open reset links stop working, a notice mail goes out.
- **Password reset:** the answer is the same whether the email has an
  account or not, and a mail goes out only when it has. The link lasts an
  hour, only the latest works, once. One mail per account every 5 minutes
  and 5 an hour; the rest are recorded as declined, same answer. After a
  reset every session ends (API keys stay: the notice can list them), and
  the person signs in.
- **The mails:** "Send account email" reads the address, calls the app's
  hooks, and sends through `Datumo.Mail` with the key
  `datumo.auth/<kind>/<request id>`, so a retry never sends twice. A mail
  to an erased account is cancelled, not sent; an expired link isn't sent
  at all. Throttle reset requests per IP at the app's edge (the transport's
  `rate_limit:`).

### Erasure

An erased account's sessions and keys stop at once: `Datumo.Auth.Identity`
refuses an account whose email reads as forgotten. To record it as well,
the app's own automation, after the erasure pack's erasure is done, sends

```elixir
MyApp.Model.execute("datumo.auth/Revoke sessions", %{account_id: id, reason: "erasure"}, :system)
```

and "Revoke API key" for each of its keys.

## Model version 3: pending invitations

`version: 3` is version 2 and one view, **Pending invitations**: the
invitations not accepted or withdrawn yet, the most recent first, a row
`%{account_id:, invitation_id:, email:, roles:, invited_at:, expires_at:}`
each. An expired one stays until it's withdrawn or sent again (the screen
can say it expired). And **Account link**: asked with `%{kind: "reset" |
"invitation", token: …}`, what that mailed link is worth now,
`%{kind:, state:, expires_at:}` with `state` `"open"` (until `expires_at`),
`"void"` (used, replaced by a newer link, a withdrawn invitation) or
`"accepted"`, or `nil` for a token no link has. Reading it spends nothing,
so the page a link opens can show the form only when it works. No new
event. Give them an access when you move:

```elixir
pack Datumo.Auth,
  version: 3,
  access: [..., "Pending invitations": :admin, "Account link": :public]
```

## Not yet

E-mail verification and e-mail change are planned for model version 3.
