defmodule Datumo.Auth.RegisterAccount.Decider do
  @moduledoc false
  use Datumo.StateChange

  import Datumo.Query

  alias Datumo.Auth.Events.AccountRegistered
  alias Datumo.Auth.RegisterAccount

  @impl true
  def query(%RegisterAccount{account_id: id}),
    do:
      types(~w(datumo.auth.AccountRegistered datumo.auth.AccountImported))
      |> tags(["datumo.auth.account:#{id}"])

  @impl true
  def initial_state, do: :none

  @impl true
  def apply_event(_state, _record), do: :exists

  @impl true
  def execute(_cmd, :exists), do: {:error, :account_exists}
  def execute(%RegisterAccount{password_hash: nil}, _state), do: {:error, :password_required}

  def execute(%RegisterAccount{} = cmd, :none),
    do:
      {:ok,
       [
         %AccountRegistered{
           account_id: cmd.account_id,
           email: cmd.email,
           password_hash: cmd.password_hash,
           registered_at: cmd.registered_at
         }
       ]}
end
