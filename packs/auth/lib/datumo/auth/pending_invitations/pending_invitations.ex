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
  def initial_state, do: %{}

  @impl true
  def apply_event(s, %{"event_type" => "datumo.auth.InvitationSent", "event_data" => d}),
    do:
      Map.put(s, d["account_id"], %{
        account_id: d["account_id"],
        invitation_id: d["invitation_id"],
        email: d["email"],
        roles: d["roles"] || [],
        invited_at: d["invited_at"],
        expires_at: d["expires_at"]
      })

  def apply_event(s, %{"event_type" => "datumo.auth.InvitationAccepted", "event_data" => d}),
    do: Map.delete(s, d["account_id"])

  def apply_event(s, %{"event_type" => "datumo.auth.InvitationWithdrawn", "event_data" => d}),
    do: Map.delete(s, d["account_id"])

  @impl true
  def project(s, _args), do: s |> Map.values() |> Enum.sort_by(& &1.invited_at, :desc)
end
