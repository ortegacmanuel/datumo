defmodule Datumo.Auth.GrantRole.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Auth.{AccountEvents, GrantRole}
  alias Datumo.Auth.Events.RoleGranted

  @impl true
  def query(%GrantRole{account_id: id}), do: AccountEvents.query(id)

  @impl true
  def initial_state, do: AccountEvents.initial()

  @impl true
  def apply_event(s, record), do: AccountEvents.fold(s, record)

  @impl true
  def execute(_cmd, %{account_id: nil}), do: {:error, :unknown_account}

  def execute(%GrantRole{role: role} = cmd, s) do
    if role in s.roles,
      do: {:error, :already_granted},
      else:
        {:ok, [%RoleGranted{account_id: s.account_id, role: role, granted_at: cmd.granted_at}]}
  end
end
