defmodule Datumo.Auth.AccountEvents do
  @moduledoc false
  # An account's own events (by its tag), folded: whether it exists, its
  # email and hash, and its roles. Sign-in, the roles' slices and the
  # "Account" view read it.

  import Datumo.Query

  @types ~w(datumo.auth.AccountRegistered datumo.auth.AccountImported
            datumo.auth.PasswordRehashed datumo.auth.RoleGranted datumo.auth.RoleRevoked)

  def query(nil), do: :none
  def query(account_id), do: types(@types) |> tags(["datumo.auth.account:#{account_id}"])

  def initial,
    do: %{account_id: nil, email: nil, password_hash: nil, registered_at: nil, roles: []}

  def fold(s, %{"event_type" => t, "event_data" => d})
      when t in ~w(datumo.auth.AccountRegistered datumo.auth.AccountImported),
      do: %{
        s
        | account_id: d["account_id"],
          email: d["email"],
          password_hash: d["password_hash"],
          registered_at: d["registered_at"]
      }

  def fold(s, %{"event_type" => "datumo.auth.PasswordRehashed", "event_data" => d}),
    do: %{s | password_hash: d["password_hash"]}

  def fold(s, %{"event_type" => "datumo.auth.RoleGranted", "event_data" => %{"role" => r}}),
    do: %{s | roles: Enum.uniq(s.roles ++ [r])}

  def fold(s, %{"event_type" => "datumo.auth.RoleRevoked", "event_data" => %{"role" => r}}),
    do: %{s | roles: List.delete(s.roles, r)}

  def fold(s, _record), do: s

  @doc false
  def now, do: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  @doc false
  # A param, by atom or string key.
  def param(params, key), do: params[key] || params[to_string(key)]
end
