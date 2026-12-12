defmodule Datumo.Auth.EndSession.Decider do
  @moduledoc false
  use Datumo.StateChange

  import Datumo.Query

  alias Datumo.Auth.Events.SessionEnded
  alias Datumo.Auth.{EndSession, Session}

  @impl true
  def query(%EndSession{fingerprint: f}),
    do: types(Session.types()) |> tags(["datumo.auth.session:#{f}"])

  @impl true
  def initial_state, do: Session.initial()

  @impl true
  def apply_event(s, record), do: Session.fold(s, record)

  @impl true
  def execute(%EndSession{} = cmd, s) do
    session = Session.get(s, cmd.fingerprint)

    if Session.valid?(session, cmd.ended_at, cmd.rule),
      do:
        {:ok,
         [
           %SessionEnded{
             account_id: session.account_id,
             fingerprint: cmd.fingerprint,
             ended_at: cmd.ended_at
           }
         ]},
      else: {:error, :unknown_session}
  end
end
