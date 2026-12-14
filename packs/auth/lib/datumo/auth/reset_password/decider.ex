defmodule Datumo.Auth.ResetPassword.Decider do
  @moduledoc false
  use Datumo.StateChange

  import Datumo.Query

  alias Datumo.Auth.{AccountEvents, ResetPassword}
  alias Datumo.Auth.Events.{PasswordReset, SessionsRevoked}

  # The link's event names the account; then the account's own events.
  @impl true
  def query(%ResetPassword{fingerprint: f}),
    do: types(~w(datumo.auth.PasswordResetRequested)) |> tags(["datumo.auth.link:#{f}"])

  @impl true
  def next_query(%{account_id: id}) when is_binary(id), do: AccountEvents.query(id)
  def next_query(_s), do: []

  @impl true
  def initial_state, do: AccountEvents.initial()

  @impl true
  def apply_event(s, record), do: AccountEvents.fold(s, record)

  @impl true
  def execute(%ResetPassword{} = cmd, s) do
    reset = s.reset

    cond do
      s.status != "active" or reset == nil or reset.fingerprint != cmd.fingerprint ->
        {:error, :invalid_link}

      not AccountEvents.before?(cmd.reset_at, reset.expires_at) ->
        {:error, :link_expired}

      true ->
        {:ok,
         [
           %PasswordReset{
             account_id: s.account_id,
             request_id: reset.id,
             password_hash: cmd.password_hash,
             locale: reset.locale,
             reset_at: cmd.reset_at
           },
           %SessionsRevoked{
             account_id: s.account_id,
             before: cmd.reset_at,
             reason: "password_reset"
           }
         ]}
    end
  end
end
