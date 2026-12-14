defmodule Datumo.Auth.WithdrawInvitation.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Auth.{AccountEvents, WithdrawInvitation}
  alias Datumo.Auth.Events.InvitationWithdrawn

  @impl true
  def query(%WithdrawInvitation{account_id: id}), do: AccountEvents.query(id)

  @impl true
  def initial_state, do: AccountEvents.initial()

  @impl true
  def apply_event(s, record), do: AccountEvents.fold(s, record)

  @impl true
  def execute(%WithdrawInvitation{} = cmd, %{status: "pending", invitation: %{id: id}} = s),
    do:
      {:ok,
       [
         %InvitationWithdrawn{
           account_id: s.account_id,
           invitation_id: id,
           withdrawn_at: cmd.withdrawn_at
         }
       ]}

  def execute(_cmd, _s), do: {:error, :no_pending_invitation}
end
