defmodule Datumo.Auth.AccountEmails do
  @moduledoc """
  The account mails owed (args: `%{now: …}`, the server's): each
  invitation still pending, each reset request not used, each password
  changed or reset, without a mail sent or cancelled yet. A link that has
  already expired isn't owed any more: nobody gets a dead link after an
  outage. A row: `%{request_id:, account_id:, kind:, locale:, expires_at:}`,
  `kind` one of `"invitation"`, `"password_reset"`, `"password_changed"`,
  `"password_reset_done"`; the oldest first.
  """
  @behaviour Datumo.StateView

  import Datumo.Query

  alias Datumo.Auth.AccountEvents

  @impl true
  def generated(_actor), do: %{now: AccountEvents.now()}

  @impl true
  def query(_args),
    do: types(~w(datumo.auth.InvitationSent datumo.auth.InvitationAccepted
               datumo.auth.InvitationWithdrawn datumo.auth.PasswordResetRequested
               datumo.auth.PasswordReset datumo.auth.PasswordChanged
               datumo.auth.AccountEmailSent datumo.auth.AccountEmailCancelled))

  # %{{request_id, kind} => row}, and each account's latest invitation.
  @impl true
  def initial_state, do: %{owed: %{}, n: 0}

  @impl true
  def apply_event(s, %{"event_type" => t, "event_data" => d}) do
    case t do
      "datumo.auth.InvitationSent" ->
        # A new invitation voids the account's earlier ones.
        s
        |> drop(&(&1.kind == "invitation" and &1.account_id == d["account_id"]))
        |> owe(d["invitation_id"], "invitation", d, d["expires_at"])

      t when t in ~w(datumo.auth.InvitationAccepted datumo.auth.InvitationWithdrawn) ->
        drop(s, &(&1.request_id == d["invitation_id"] and &1.kind == "invitation"))

      "datumo.auth.PasswordResetRequested" ->
        owe(s, d["request_id"], "password_reset", d, d["expires_at"])

      "datumo.auth.PasswordReset" ->
        s
        |> drop(&(&1.request_id == d["request_id"] and &1.kind == "password_reset"))
        |> owe(d["request_id"], "password_reset_done", d, nil)

      "datumo.auth.PasswordChanged" ->
        owe(s, d["request_id"], "password_changed", d, nil)

      t when t in ~w(datumo.auth.AccountEmailSent datumo.auth.AccountEmailCancelled) ->
        %{s | owed: Map.delete(s.owed, {d["request_id"], d["kind"]})}

      _ ->
        s
    end
  end

  def apply_event(s, _record), do: s

  defp owe(s, request_id, kind, d, expires_at) do
    row = %{
      request_id: request_id,
      account_id: d["account_id"],
      kind: kind,
      locale: d["locale"],
      expires_at: expires_at,
      n: s.n
    }

    %{s | owed: Map.put(s.owed, {request_id, kind}, row), n: s.n + 1}
  end

  defp drop(s, fun), do: %{s | owed: s.owed |> Enum.reject(fn {_, r} -> fun.(r) end) |> Map.new()}

  @impl true
  def project(s, %{now: now}) do
    s.owed
    |> Map.values()
    |> Enum.filter(&(&1.expires_at == nil or AccountEvents.before?(now, &1.expires_at)))
    |> Enum.sort_by(& &1.n)
    |> Enum.map(&Map.delete(&1, :n))
  end
end
