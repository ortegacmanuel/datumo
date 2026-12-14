defmodule Datumo.Auth.RevokeSessions.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Auth.{AccountEvents, RevokeSessions}
  alias Datumo.Auth.Events.{SessionStarted, SessionsRevoked}

  @impl true
  def query(%RevokeSessions{account_id: id}), do: AccountEvents.query(id)

  @impl true
  def initial_state, do: AccountEvents.initial()

  @impl true
  def apply_event(s, record), do: AccountEvents.fold(s, record)

  @impl true
  def execute(_cmd, %{account_id: nil}), do: {:error, :unknown_account}

  def execute(%RevokeSessions{} = cmd, s) do
    revoked = %SessionsRevoked{
      account_id: s.account_id,
      before: cmd.revoked_at,
      reason: cmd.reason
    }

    # The device that asked keeps a session, opened at the same instant.
    kept =
      if cmd.fingerprint && cmd.reason == "sign_out_everywhere" && s.status == "active",
        do: [
          %SessionStarted{
            account_id: s.account_id,
            fingerprint: cmd.fingerprint,
            started_at: cmd.revoked_at
          }
        ],
        else: []

    {:ok, [revoked | kept]}
  end
end
