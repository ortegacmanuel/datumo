defmodule Datumo.Auth.ForgetInvitation.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Auth.{AccountEvents, ForgetInvitation}
  alias Datumo.Auth.Events.InvitationForgotten

  @impl true
  def query(%ForgetInvitation{account_id: id}), do: AccountEvents.query(id)

  @impl true
  def initial_state, do: AccountEvents.initial()

  @impl true
  def apply_event(s, record), do: AccountEvents.fold(s, record)

  @impl true
  def execute(_cmd, %{forgotten: true}), do: {:error, :already_forgotten}

  def execute(%ForgetInvitation{} = cmd, %{status: "withdrawn"}),
    do:
      {:ok,
       [
         %InvitationForgotten{
           account_id: cmd.account_id,
           invitation_id: cmd.invitation_id,
           forgotten_at: cmd.forgotten_at
         }
       ]}

  def execute(_cmd, _s), do: {:error, :not_withdrawn}
end
