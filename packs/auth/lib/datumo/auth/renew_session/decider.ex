defmodule Datumo.Auth.RenewSession.Decider do
  @moduledoc false
  use Datumo.StateChange

  import Datumo.Query

  alias Datumo.Auth.Events.SessionRenewed
  alias Datumo.Auth.{RenewSession, Session}

  @impl true
  def query(%RenewSession{previous_fingerprint: f}),
    do: types(Session.types()) |> tags(["datumo.auth.session:#{f}"])

  @impl true
  def initial_state, do: Session.initial()

  @impl true
  def apply_event(s, record), do: Session.fold(s, record)

  @impl true
  def execute(%RenewSession{} = cmd, s) do
    session = Session.get(s, cmd.previous_fingerprint)

    cond do
      not Session.valid?(session, cmd.renewed_at, cmd.rule) ->
        {:error, :unknown_session}

      session.renewed_at != nil ->
        {:error, :already_renewed}

      not Session.renewable?(session, cmd.renewed_at, cmd.rule) ->
        {:error, :not_due}

      true ->
        {:ok,
         [
           %SessionRenewed{
             account_id: session.account_id,
             previous_fingerprint: cmd.previous_fingerprint,
             fingerprint: cmd.fingerprint,
             renewed_at: cmd.renewed_at
           }
         ]}
    end
  end
end
