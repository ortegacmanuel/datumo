defmodule Datumo.Auth.AccountEvents do
  @moduledoc false
  # An account's own events (by its tag), folded: whether it exists and how
  # (`status`), its email and hash, its roles, when its sessions were last
  # revoked, its open invitation and its reset requests. Sign-in, the roles'
  # slices, the "Account" view and version 2's slices read it.

  import Datumo.Query

  @v1 ~w(datumo.auth.AccountRegistered datumo.auth.AccountImported
         datumo.auth.PasswordRehashed datumo.auth.RoleGranted datumo.auth.RoleRevoked)

  @v2 ~w(datumo.auth.InvitationSent datumo.auth.InvitationAccepted
         datumo.auth.InvitationWithdrawn datumo.auth.InvitationForgotten
         datumo.auth.SessionsRevoked datumo.auth.PasswordChanged
         datumo.auth.PasswordResetRequested datumo.auth.PasswordReset)

  @doc false
  def types, do: @v1 ++ @v2

  def query(nil), do: :none
  def query(account_id), do: types(types()) |> tags(["datumo.auth.account:#{account_id}"])

  # `status`: "active", "pending" (invited), "withdrawn" (an invitation
  # taken back), or nil (no account). `invitation` and `reset` are the open
  # ones: %{id, fingerprint, expires_at, …}; `resets_at`, when resets were
  # asked for (the throttle).
  def initial,
    do: %{
      account_id: nil,
      email: nil,
      password_hash: nil,
      registered_at: nil,
      roles: [],
      status: nil,
      revoked_before: nil,
      invitation: nil,
      forgotten: false,
      reset: nil,
      resets_at: []
    }

  def fold(s, %{"event_type" => t, "event_data" => d})
      when t in ~w(datumo.auth.AccountRegistered datumo.auth.AccountImported),
      do: %{
        s
        | account_id: d["account_id"],
          email: d["email"],
          password_hash: d["password_hash"],
          registered_at: d["registered_at"],
          status: "active"
      }

  def fold(s, %{"event_type" => "datumo.auth.PasswordRehashed", "event_data" => d}),
    do: %{s | password_hash: d["password_hash"]}

  def fold(s, %{"event_type" => "datumo.auth.RoleGranted", "event_data" => %{"role" => r}}),
    do: %{s | roles: Enum.uniq(s.roles ++ [r])}

  def fold(s, %{"event_type" => "datumo.auth.RoleRevoked", "event_data" => %{"role" => r}}),
    do: %{s | roles: List.delete(s.roles, r)}

  def fold(s, %{"event_type" => "datumo.auth.InvitationSent", "event_data" => d}),
    do: %{
      s
      | account_id: d["account_id"],
        email: d["email"],
        status: "pending",
        forgotten: false,
        invitation: %{
          id: d["invitation_id"],
          fingerprint: d["fingerprint"],
          expires_at: d["expires_at"],
          roles: d["roles"] || [],
          context: d["context"] || %{},
          locale: d["locale"]
        }
    }

  def fold(s, %{"event_type" => "datumo.auth.InvitationAccepted", "event_data" => d}),
    do: %{
      s
      | password_hash: d["password_hash"],
        registered_at: d["accepted_at"],
        status: "active",
        invitation: nil
    }

  def fold(s, %{"event_type" => "datumo.auth.InvitationWithdrawn"}),
    do: %{s | status: "withdrawn", invitation: nil}

  def fold(s, %{"event_type" => "datumo.auth.InvitationForgotten"}),
    do: %{s | forgotten: true}

  def fold(s, %{"event_type" => "datumo.auth.SessionsRevoked", "event_data" => d}),
    do: %{s | revoked_before: later(s.revoked_before, d["before"])}

  # A changed password voids the open reset link.
  def fold(s, %{"event_type" => "datumo.auth.PasswordChanged", "event_data" => d}),
    do: %{s | password_hash: d["password_hash"], reset: nil}

  def fold(s, %{"event_type" => "datumo.auth.PasswordResetRequested", "event_data" => d}),
    do: %{
      s
      | account_id: s.account_id || d["account_id"],
        reset: %{
          id: d["request_id"],
          fingerprint: d["fingerprint"],
          expires_at: d["expires_at"],
          locale: d["locale"]
        },
        resets_at: s.resets_at ++ [d["requested_at"]]
    }

  def fold(s, %{"event_type" => "datumo.auth.PasswordReset", "event_data" => d}),
    do: %{s | password_hash: d["password_hash"], reset: nil}

  def fold(s, _record), do: s

  @doc false
  # The later of two instants (ISO 8601 text), either may be nil.
  def later(nil, b), do: b
  def later(a, nil), do: a
  def later(a, b), do: if(before?(a, b), do: b, else: a)

  @doc false
  # Whether instant `a` is strictly before `b` (ISO 8601 text or DateTime).
  def before?(a, b), do: DateTime.compare(at(a), at(b)) == :lt

  @doc false
  def at(%DateTime{} = t), do: t

  def at(text) when is_binary(text) do
    {:ok, t, _} = DateTime.from_iso8601(text)
    t
  end

  @doc false
  def now, do: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  @doc false
  # To the microsecond: what sessions start and are revoked at, so a session
  # started right after a revocation, in the same second, still counts.
  def now_precise, do: DateTime.utc_now() |> DateTime.to_iso8601()

  @doc false
  # `seconds` after the instant `from` (text), as text.
  def plus(from, seconds),
    do: from |> at() |> DateTime.add(seconds, :second) |> DateTime.to_iso8601()

  @doc false
  # A param, by atom or string key.
  def param(params, key), do: params[key] || params[to_string(key)]
end
