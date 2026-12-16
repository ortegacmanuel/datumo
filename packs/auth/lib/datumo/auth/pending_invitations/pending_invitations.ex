defmodule Datumo.Auth.PendingInvitations do
  @moduledoc """
  The invitations not accepted or withdrawn yet, the most recent first: a
  row `%{account_id:, invitation_id:, email:, roles:, invited_at:,
  expires_at:}` each. Invited again, the row shows the newest link. A
  link past `expires_at` stays on the list (the screen says it's expired):
  inviting again sends a new one, withdrawing takes it off.
  """
  @behaviour Datumo.StateView

  import Datumo.Query

  @impl true
  def args(_params), do: %{}

  @impl true
  def query(_args),
    do:
      types(
        ~w(datumo.auth.InvitationSent datumo.auth.InvitationAccepted datumo.auth.InvitationWithdrawn)
      )

  @impl true
  def initial_state, do: %{rows: %{}, n: 0}

  @impl true
  # `n`: the order they came in, for two sent in the same second.
  def apply_event(%{rows: rows, n: n}, %{
        "event_type" => "datumo.auth.InvitationSent",
        "event_data" => d
      }),
      do: %{
        rows:
          Map.put(
            rows,
            d["account_id"],
            {n,
             %{
               account_id: d["account_id"],
               invitation_id: d["invitation_id"],
               email: d["email"],
               roles: d["roles"] || [],
               invited_at: d["invited_at"],
               expires_at: d["expires_at"]
             }}
          ),
        n: n + 1
      }

  def apply_event(s, %{"event_type" => t, "event_data" => d})
      when t in ~w(datumo.auth.InvitationAccepted datumo.auth.InvitationWithdrawn),
      do: %{s | rows: Map.delete(s.rows, d["account_id"])}

  def apply_event(s, _record), do: s

  @impl true
  def project(%{rows: rows}, _args),
    do:
      rows
      |> Map.values()
      |> Enum.sort_by(fn {n, row} -> {row.invited_at, n} end, :desc)
      |> Enum.map(&elem(&1, 1))
end
