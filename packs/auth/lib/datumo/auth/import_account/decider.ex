defmodule Datumo.Auth.ImportAccount.Decider do
  @moduledoc false
  use Datumo.StateChange

  import Datumo.Query

  alias Datumo.Auth.Events.AccountImported
  alias Datumo.Auth.ImportAccount

  @impl true
  def query(%ImportAccount{account_id: id}),
    do:
      types(~w(datumo.auth.AccountRegistered datumo.auth.AccountImported))
      |> tags(["datumo.auth.account:#{id}"])

  @impl true
  def initial_state, do: :none

  @impl true
  def apply_event(_state, _record), do: :exists

  # Importing again what was imported is a no: the migration that sends it
  # can run twice.
  @impl true
  def execute(_cmd, :exists), do: {:error, :account_exists}

  def execute(%ImportAccount{} = cmd, :none),
    do:
      {:ok,
       [
         %AccountImported{
           account_id: cmd.account_id,
           email: cmd.email,
           password_hash: cmd.password_hash,
           registered_at: cmd.registered_at,
           imported_from: cmd.imported_from
         }
       ]}
end
