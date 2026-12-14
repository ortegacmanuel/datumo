defmodule Datumo.Auth.RequestPasswordReset.Decider do
  @moduledoc false
  use Datumo.StateChange

  alias Datumo.Auth.{AccountEvents, RequestPasswordReset}
  alias Datumo.Auth.Events.{PasswordResetDeclined, PasswordResetRequested}

  @impl true
  def query(%RequestPasswordReset{account_id: id}), do: AccountEvents.query(id)

  @impl true
  def initial_state, do: AccountEvents.initial()

  @impl true
  def apply_event(s, record), do: AccountEvents.fold(s, record)

  @impl true
  def execute(%RequestPasswordReset{} = cmd, s) do
    case why_not(cmd, s) do
      nil ->
        {:ok,
         [
           %PasswordResetRequested{
             account_id: s.account_id,
             request_id: cmd.request_id,
             fingerprint: cmd.fingerprint,
             locale: cmd.locale,
             expires_at: cmd.expires_at,
             requested_at: cmd.requested_at
           }
         ]}

      reason ->
        {:ok,
         [
           %PasswordResetDeclined{
             request_id: cmd.request_id,
             reason: reason,
             requested_at: cmd.requested_at
           }
         ]}
    end
  end

  defp why_not(cmd, s) do
    recent = Enum.filter(s.resets_at, &within?(&1, cmd.requested_at, 3600))

    cond do
      s.account_id == nil or s.status != "active" -> "no_account"
      Enum.any?(recent, &within?(&1, cmd.requested_at, 300)) -> "too_soon"
      length(recent) >= 5 -> "too_many"
      true -> nil
    end
  end

  defp within?(at, now, seconds),
    do: DateTime.diff(AccountEvents.at(now), AccountEvents.at(at), :second) < seconds
end
