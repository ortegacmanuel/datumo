# Changelog

## 0.1.8 (2027-01-02)

  * "Session" and "Account emails to send" don't read the clock any more:
    the server fills the instant (and the app's session rule) in
    `generated/1`, so a scenario that gives them fixes the answer. Every
    decider and view of the pack is checked to be pure in its own tests.
  * A caller's own `now:` or `rule:` for "Session" is dropped. "Account
    emails to send" takes `%{now: …}` instead of the bare instant, filled
    by the server.

Needs Datumo 0.7.113 (a view's `generated/1`). No app code to change; the
lock is unchanged.

## 0.1.7 (2026-12-16)

  * Invite account: an email with a pending invitation for someone else
    (another `context`: a team, a company) is refused,
    `{:error, :invited_elsewhere}`, while its link is open. Before, inviting
    it again took the invitation over with the new caller's context, so
    whoever invited last got the person. Invited again with the same
    context (or none, as before), or once the link expired: a new link, as
    before. Versions 2 and 3; the lock is unchanged (a refusal, not a
    field). An app that sends no `context` sees no change.

## 0.1.6 (2026-12-15)

  * Model version 3: version 2, and "Pending invitations", the
    invitations not accepted or withdrawn yet, the most recent first
    (email, roles, invited at, expires at), so the screen that invites can
    list them, invite again or withdraw. No new event; versions 1 and 2
    are unchanged. Move with `version: 3` and give the view an access
    (e.g. `"Pending invitations": :admin`).
  * Model version 3 also has "Account link": what a mailed link (a reset,
    an invitation) is worth now, `"open"` until it expires, `"void"` or
    `"accepted"`, read without spending it. The page a link opens shows
    the form only when it works, instead of a form that a used or withdrawn
    link would only refuse on submit. Give it `:public` access.

  * Change password: a current password that's given must be right, even
    within 20 minutes of signing in (`{:error, :wrong_password}`, with its
    words). Before, a wrong one was ignored then, and a form that asks for
    it read as broken. Without one, the 20-minute rule is as it was.
  * `Datumo.Auth.Password.verify/2`: a hash Argon2 can't read matches no
    password instead of raising.

## 0.1.5 (2026-12-15)

  * Docs: `Datumo.Auth.RoleHolders` points to `invite_admin/2`.

## 0.1.4 (2026-12-15)

  * `datumo_mail` is optional: model version 1 sends no mail and doesn't
    need it (nor Swoosh). An app on version 2 adds it; without it, the
    check says so.

## 0.1.3 (2026-12-15)

  * Every refusal has English words (the slices' `refusals`), so an app
    with a vocabulary passes `refusal_messages` without writing them; its
    own `message`s still say them in its language.
  * The scenario of an imported bcrypt hash is only there with
    `bcrypt_elixir` among the app's dependencies (it's optional), so an app
    that never imports one runs the pack's scenarios green.

## 0.1.2 (2026-12-15)

Model version 2, for Datumo 0.7.58 and `datumo_mail` 0.1. An app on version
1 changes nothing.

- Invitations: Invite account, Accept invitation, Withdraw invitation (the
  email forgotten soon after by Forget withdrawn invitation), with roles and
  the app's `context`. `sign_up: :invite_only` and `invite:` settings.
- `Datumo.Auth.invite_admin/2` and `mix datumo.auth.invite_admin [USER@HOST]
  EMAIL`: the first admin, by invitation.
- Revoke sessions, and `Datumo.Auth.Plug.sign_out_everywhere/2`.
- Change password (current password, or a sign-in less than 20 minutes
  old), and `Datumo.Auth.Plug.change_password/4`.
- Request password reset (same answer either way; declined requests are
  recorded) and Reset password.
- The account mails: Account emails to send, and Send account email through
  `Datumo.Mail` (requires contract 1), with the app's new hooks `link/2` and
  `email/2`. Links are signed with `<APP>_TOKEN_SECRET` (the pack's `env:`).
- Role holders: the accounts with a role.
- Sessions and keys of an erased or inactive account stop at once, and a
  session opened before its account's sessions were revoked is refused
  (`Datumo.Auth.Identity.session_actor/2`; the plug uses it). This also
  closes, for version 1, the gap where an erased account's open sessions
  and keys kept working until they expired.
- Sessions start and renew with microsecond times, so a revocation and a
  sign-in in the same second are told apart.
- The "Account" view also shows `status` and `revoked_before`.

## 0.1.1 (2026-12-13)

Phoenix LiveView. Nothing changes for an app that doesn't set `session:`.

- `session: "auth_token"` on the `pack` line: `Datumo.Auth.Plug`,
  `sign_in/4` and `sign_out/2` keep the token in the Plug session under
  that key instead of its own cookie, renewal included, so a LiveView's
  `on_mount` can read it. Signing in and out renew the session's id
  (against fixation) and keep the rest of the session.
- `Datumo.Auth.Identity.from_session/1` gives `nil` for no token.
- The model and its events don't change: the pack lock is the same.

## 0.1.0 (2026-12-12)

The first release, model version 1, for Datumo 0.7.45. It covers accounts
(Register account, Import account, Account), sessions (Start session, Renew
session, End session, Session), API keys (Issue API key, Revoke API key,
API keys, Key caller) and roles (Grant role, Revoke role).

- Passwords are hashed with Argon2id. Imported bcrypt hashes are rehashed
  at the next sign-in.
- The email (unique) and the hash are personal, kept in the vault.
- Sign-in attempts are throttled per email and per IP address.
- `Datumo.Auth.Identity` and `Datumo.Auth.Plug` are included.
- The app writes two hooks: `may_register?/2` and `weak_password?/2`.
