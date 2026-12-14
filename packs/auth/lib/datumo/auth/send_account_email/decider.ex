defmodule Datumo.Auth.SendAccountEmail.Decider do
  @moduledoc false
  use Datumo.StateChange

  import Datumo.Query

  alias Datumo.Auth.RecordAccountEmail
  alias Datumo.Auth.Events.{AccountEmailCancelled, AccountEmailSent}

  @impl true
  def query(%RecordAccountEmail{request_id: id}),
    do:
      types(~w(datumo.auth.AccountEmailSent datumo.auth.AccountEmailCancelled))
      |> tags(["datumo.auth.request:#{id}"])

  # The kinds already recorded for the request.
  @impl true
  def initial_state, do: []

  @impl true
  def apply_event(kinds, %{"event_data" => %{"kind" => kind}}), do: [kind | kinds]

  @impl true
  def execute(%RecordAccountEmail{kind: kind} = cmd, kinds) do
    cond do
      kind in kinds ->
        {:error, :already_recorded}

      cmd.outcome == "sent" ->
        {:ok,
         [
           %AccountEmailSent{
             request_id: cmd.request_id,
             account_id: cmd.account_id,
             kind: kind,
             provider_id: cmd.provider_id,
             sent_at: cmd.at
           }
         ]}

      true ->
        {:ok,
         [
           %AccountEmailCancelled{
             request_id: cmd.request_id,
             account_id: cmd.account_id,
             kind: kind,
             reason: cmd.reason,
             cancelled_at: cmd.at
           }
         ]}
    end
  end
end
