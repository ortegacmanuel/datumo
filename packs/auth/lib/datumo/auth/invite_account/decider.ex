defmodule Datumo.Auth.InviteAccount.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Auth.{AccountEvents, InviteAccount}
  alias Datumo.Auth.Events.InvitationSent

  @impl true
  def query(%InviteAccount{account_id: id}), do: AccountEvents.query(id)

  @impl true
  def initial_state, do: AccountEvents.initial()

  @impl true
  def apply_event(s, record), do: AccountEvents.fold(s, record)

  @impl true
  def execute(_cmd, %{status: "active"}), do: {:error, :account_exists}

  # Withdrawn, its email not forgotten yet (a moment): the address is
  # still held. Asked again in a moment, it's a new account.
  def execute(_cmd, %{status: "withdrawn", forgotten: false}),
    do: {:error, :invitation_being_withdrawn}

  def execute(%InviteAccount{} = cmd, _s),
    do:
      {:ok,
       [
         %InvitationSent{
           account_id: cmd.account_id,
           invitation_id: cmd.invitation_id,
           email: cmd.email,
           fingerprint: cmd.fingerprint,
           roles: cmd.roles || [],
           context: cmd.context || %{},
           locale: cmd.locale,
           expires_at: cmd.expires_at,
           invited_by: cmd.invited_by,
           invited_at: cmd.invited_at
         }
       ]}
end
