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
