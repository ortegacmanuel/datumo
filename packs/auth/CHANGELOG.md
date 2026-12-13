# Changelog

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
