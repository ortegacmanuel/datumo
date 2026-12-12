defmodule Datumo.Auth.RevokeRole.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Auth.{AccountEvents, RevokeRole}
  alias Datumo.Auth.Events.RoleRevoked

  @impl true
  def query(%RevokeRole{account_id: id}), do: AccountEvents.query(id)

  @impl true
  def initial_state, do: AccountEvents.initial()

  @impl true
  def apply_event(s, record), do: AccountEvents.fold(s, record)

  @impl true
  def execute(_cmd, %{account_id: nil}), do: {:error, :unknown_account}

  def execute(%RevokeRole{role: role} = cmd, s) do
    if role in s.roles,
      do: {:ok, [%RoleRevoked{account_id: s.account_id, role: role, revoked_at: cmd.revoked_at}]},
      else: {:error, :not_granted}
  end
end
