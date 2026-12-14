# The pack's facts. Times travel as ISO 8601 text. No event holds a password
# or a token: a password lives only in its command and leaves as an Argon2id
# hash, in the vault (`personal:`); a token lives only in its command and the
# cookie or the caller's program, and leaves as its fingerprint, sha256.

defmodule Datumo.Auth.Events.AccountRegistered do
  @moduledoc """
  An account, with its email (unique, in the vault) and the hash of its
  password (in the vault: erasing the account forgets both).
  """
  @derive {Datumo.Event,
           type: "datumo.auth.AccountRegistered",
           tags: ["datumo.auth.account": [:account_id]],
           personal: [:email, :password_hash]}
  defstruct [:account_id, :email, :password_hash, :registered_at]
end

defmodule Datumo.Auth.Events.AccountImported do
  @moduledoc """
  An account brought from where the app kept it before, with the hash it had
  there (Argon2id or bcrypt; a bcrypt one is rehashed on the next sign-in).
  `imported_from` says from what.
  """
  @derive {Datumo.Event,
           type: "datumo.auth.AccountImported",
           tags: ["datumo.auth.account": [:account_id]],
           personal: [:email, :password_hash]}
  defstruct [:account_id, :email, :password_hash, :registered_at, :imported_from]
end

defmodule Datumo.Auth.Events.PasswordRehashed do
  @moduledoc "The account's password, hashed again with Argon2id at sign-in."
  @derive {Datumo.Event,
           type: "datumo.auth.PasswordRehashed",
           tags: ["datumo.auth.account": [:account_id]],
           personal: [:password_hash]}
  defstruct [:account_id, :password_hash, :rehashed_at]
end

defmodule Datumo.Auth.Events.SessionStarted do
  @moduledoc "Someone signed in: a session, known by its token's fingerprint."
  @derive {Datumo.Event,
           type: "datumo.auth.SessionStarted",
           tags: ["datumo.auth.account": [:account_id], "datumo.auth.session": [:fingerprint]]}
  defstruct [:account_id, :fingerprint, :started_at]
end

defmodule Datumo.Auth.Events.SessionRenewed do
  @moduledoc """
  A session's token, replaced: the previous one stays valid for the grace
  period, for the requests already on their way.
  """
  @derive {Datumo.Event,
           type: "datumo.auth.SessionRenewed",
           tags: [
             "datumo.auth.account": [:account_id],
             "datumo.auth.session": [:previous_fingerprint],
             "datumo.auth.session": [:fingerprint]
           ]}
  defstruct [:account_id, :previous_fingerprint, :fingerprint, :renewed_at]
end

defmodule Datumo.Auth.Events.SessionEnded do
  @moduledoc "Someone signed out."
  @derive {Datumo.Event,
           type: "datumo.auth.SessionEnded",
           tags: ["datumo.auth.account": [:account_id], "datumo.auth.session": [:fingerprint]]}
  defstruct [:account_id, :fingerprint, :ended_at]
end

defmodule Datumo.Auth.Events.ApiKeyIssued do
  @moduledoc "A key for a program, acting as the account; the token's fingerprint, never the token."
  @derive {Datumo.Event,
           type: "datumo.auth.ApiKeyIssued",
           tags: [
             "datumo.auth.account": [:account_id],
             "datumo.auth.key": [:key_id],
             "datumo.auth.token": [:fingerprint]
           ]}
  defstruct [:key_id, :account_id, :name, :fingerprint, :issued_at]
end

defmodule Datumo.Auth.Events.ApiKeyRevoked do
  @moduledoc "A key that no longer works."
  @derive {Datumo.Event,
           type: "datumo.auth.ApiKeyRevoked",
           tags: [
             "datumo.auth.account": [:account_id],
             "datumo.auth.key": [:key_id],
             "datumo.auth.token": [:fingerprint]
           ]}
  defstruct [:key_id, :account_id, :fingerprint, :revoked_at]
end

defmodule Datumo.Auth.Events.RoleGranted do
  @moduledoc "The account has the role, one of the app's (`roles:`)."
  @derive {Datumo.Event,
           type: "datumo.auth.RoleGranted", tags: ["datumo.auth.account": [:account_id]]}
  defstruct [:account_id, :role, :granted_at]
end

defmodule Datumo.Auth.Events.RoleRevoked do
  @moduledoc "The account no longer has the role."
  @derive {Datumo.Event,
           type: "datumo.auth.RoleRevoked", tags: ["datumo.auth.account": [:account_id]]}
  defstruct [:account_id, :role, :revoked_at]
end

# Model version 2: invitations, sessions revoked, passwords changed and
# reset, and the account mails. A link's token is never in an event either:
# only its fingerprint, the `datumo.auth.link` tag.

defmodule Datumo.Auth.Events.InvitationSent do
  @moduledoc """
  An account invited by its email (unique, in the vault), pending until the
  person accepts: the roles it will have, the app's `context` (non-personal
  data the app reads when it's accepted), the mail's locale, and when the
  link stops working. Another invitation to the same account voids this one.
  """
  @derive {Datumo.Event,
           type: "datumo.auth.InvitationSent",
           tags: [
             "datumo.auth.account": [:account_id],
             "datumo.auth.request": [:invitation_id],
             "datumo.auth.link": [:fingerprint]
           ],
           personal: [:email]}
  defstruct [
    :account_id,
    :invitation_id,
    :email,
    :fingerprint,
    :roles,
    :context,
    :locale,
    :expires_at,
    :invited_by,
    :invited_at
  ]
end

defmodule Datumo.Auth.Events.InvitationAccepted do
  @moduledoc """
  The invited person chose a password: the account is active, its email
  proved. The invitation's `context` travels here for the app's automations.
  """
  @derive {Datumo.Event,
           type: "datumo.auth.InvitationAccepted",
           tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:invitation_id]],
           personal: [:password_hash]}
  defstruct [:account_id, :invitation_id, :password_hash, :context, :accepted_at]
end

defmodule Datumo.Auth.Events.InvitationWithdrawn do
  @moduledoc "An invitation taken back before it was accepted: its link stops working."
  @derive {Datumo.Event,
           type: "datumo.auth.InvitationWithdrawn",
           tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:invitation_id]]}
  defstruct [:account_id, :invitation_id, :withdrawn_at]
end

defmodule Datumo.Auth.Events.InvitationForgotten do
  @moduledoc "A withdrawn invitation's email, forgotten: the address is free again."
  @derive {Datumo.Event,
           type: "datumo.auth.InvitationForgotten",
           tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:invitation_id]]}
  defstruct [:account_id, :invitation_id, :forgotten_at]
end

defmodule Datumo.Auth.Events.SessionsRevoked do
  @moduledoc """
  Every session of the account opened before `before` ends, whatever its
  token: signed out everywhere, a password changed or reset, an erasure, an
  admin. `reason` says which.
  """
  @derive {Datumo.Event,
           type: "datumo.auth.SessionsRevoked", tags: ["datumo.auth.account": [:account_id]]}
  defstruct [:account_id, :before, :reason]
end

defmodule Datumo.Auth.Events.PasswordChanged do
  @moduledoc """
  The account's password, changed by its holder (the new hash in the vault).
  `request_id` names the notice mail that tells them.
  """
  @derive {Datumo.Event,
           type: "datumo.auth.PasswordChanged",
           tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:request_id]],
           personal: [:password_hash]}
  defstruct [:account_id, :request_id, :password_hash, :locale, :changed_at]
end

defmodule Datumo.Auth.Events.PasswordResetRequested do
  @moduledoc """
  A link to reset the account's password, owed by mail: its fingerprint,
  the mail's locale, and when it stops working. Only the latest one works.
  """
  @derive {Datumo.Event,
           type: "datumo.auth.PasswordResetRequested",
           tags: [
             "datumo.auth.account": [:account_id],
             "datumo.auth.request": [:request_id],
             "datumo.auth.link": [:fingerprint]
           ]}
  defstruct [:account_id, :request_id, :fingerprint, :locale, :expires_at, :requested_at]
end

defmodule Datumo.Auth.Events.PasswordResetDeclined do
  @moduledoc """
  A reset asked for and not sent: no active account has the email, or the
  account asked too often. The caller gets the same answer as when it's
  sent; this is the record of it. No email, no account.
  """
  @derive {Datumo.Event,
           type: "datumo.auth.PasswordResetDeclined", tags: ["datumo.auth.request": [:request_id]]}
  defstruct [:request_id, :reason, :requested_at]
end

defmodule Datumo.Auth.Events.PasswordReset do
  @moduledoc """
  The account's password, set again through the reset link (the new hash in
  the vault). Its request's link stops working.
  """
  @derive {Datumo.Event,
           type: "datumo.auth.PasswordReset",
           tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:request_id]],
           personal: [:password_hash]}
  defstruct [:account_id, :request_id, :password_hash, :locale, :reset_at]
end

defmodule Datumo.Auth.Events.AccountEmailSent do
  @moduledoc """
  An account mail (`kind`: invitation, password_reset, password_changed,
  password_reset_done) handed to the provider, with its id there.
  """
  @derive {Datumo.Event,
           type: "datumo.auth.AccountEmailSent",
           tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:request_id]]}
  defstruct [:request_id, :account_id, :kind, :provider_id, :sent_at]
end

defmodule Datumo.Auth.Events.AccountEmailCancelled do
  @moduledoc """
  An account mail that won't be sent: the account was erased, or the
  provider refused it for good (`reason`).
  """
  @derive {Datumo.Event,
           type: "datumo.auth.AccountEmailCancelled",
           tags: ["datumo.auth.account": [:account_id], "datumo.auth.request": [:request_id]]}
  defstruct [:request_id, :account_id, :kind, :reason, :cancelled_at]
end
