defmodule Golden.Slices.Loans.ReadModel do
  @behaviour Datumo.StateView

  @impl true
  def query(_args),
    do: raise(Datumo.NotWritten, "Loans: query/1, the events this view reads")

  @impl true
  def initial_state,
    do: raise(Datumo.NotWritten, "Loans: initial_state/0")

  @impl true
  def apply_event(_state, %{"event_type" => "BookLent"}),
    do: raise(Datumo.NotWritten, "Loans: apply_event/2 for BookLent")

  def apply_event(state, _event), do: state
end
