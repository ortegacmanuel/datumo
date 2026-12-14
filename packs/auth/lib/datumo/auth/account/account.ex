defmodule Datumo.Auth.Account do
  @moduledoc """
  The caller's own account: its id, email, roles and when it was registered
  (`nil` when there is none). Since model version 2, also its `status`
  (`"active"`, `"pending"` while invited, `"withdrawn"`) and
  `revoked_before`: sessions opened before it are over. The account is the
  actor's (`scope/1`), never the caller's choice.
  """
  @behaviour Datumo.StateView

  alias Datumo.Auth.AccountEvents

  @impl true
  def args(_params), do: %{}

  # `:system` asks for any account (`Datumo.Auth.Identity`); anyone else
  # for their own.
  @impl true
  def scope(:system), do: %{}
  def scope(actor) when is_map(actor), do: %{account_id: actor[:account_id]}
  def scope(_actor), do: %{account_id: nil}

  @impl true
  def query(args), do: AccountEvents.query(args[:account_id])

  @impl true
  def initial_state, do: AccountEvents.initial()

  @impl true
  def apply_event(s, record), do: AccountEvents.fold(s, record)

  @impl true
  def project(%{account_id: nil}, _args), do: nil

  def project(s, _args),
    do: %{
      account_id: s.account_id,
      email: s.email,
      roles: Enum.sort(s.roles),
      registered_at: s.registered_at,
      status: s.status,
      revoked_before: s.revoked_before
    }
end
