defmodule Datumo.Auth.InvitationsToForget do
  @moduledoc """
  The withdrawn invitations whose email isn't forgotten yet: a row
  `%{account_id:, invitation_id:}` each, the to-do list of "Forget
  withdrawn invitation".
  """
  @behaviour Datumo.StateView

  import Datumo.Query

  @impl true
  def query(_args),
    do: types(~w(datumo.auth.InvitationWithdrawn datumo.auth.InvitationForgotten))

  @impl true
  def initial_state, do: %{}

  @impl true
  def apply_event(s, %{"event_type" => "datumo.auth.InvitationWithdrawn", "event_data" => d}),
    do:
      Map.put(s, d["invitation_id"], %{
        account_id: d["account_id"],
        invitation_id: d["invitation_id"]
      })

  def apply_event(s, %{"event_type" => "datumo.auth.InvitationForgotten", "event_data" => d}),
    do: Map.delete(s, d["invitation_id"])

  @impl true
  def project(s, _args), do: s |> Map.values() |> Enum.sort_by(& &1.invitation_id)
end
