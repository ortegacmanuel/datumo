defmodule Datumo.Erasure.RecordErasureRequest.Decider do
  @moduledoc false
  # The same decision as "Request erasure", from the day it was received.
  use Datumo.StateChange

  alias Datumo.Erasure.{RecordErasureRequest, RequestErasure}

  @impl true
  def query(%RecordErasureRequest{} = cmd), do: RequestErasure.Decider.query(as_request(cmd))

  @impl true
  def initial_state, do: RequestErasure.Decider.initial_state()

  @impl true
  def apply_event(state, record), do: RequestErasure.Decider.apply_event(state, record)

  @impl true
  def execute(%RecordErasureRequest{} = cmd, state),
    do: RequestErasure.Decider.execute(as_request(cmd), state)

  defp as_request(cmd), do: struct(RequestErasure, Map.from_struct(cmd))
end
