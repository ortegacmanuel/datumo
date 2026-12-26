defmodule Golden.Slices.Loans.ReadModel do
  # query/1 reads what the view's steps say they read (the model's).
  use Datumo.StateView

  @impl true
  def initial_state,
    do: raise(Datumo.NotWritten, "Loans: initial_state/0")

  @impl true
  def apply_event(_state, %{"event_type" => "BookLent"}),
    do: raise(Datumo.NotWritten, "Loans: apply_event/2 for BookLent")

  def apply_event(state, _event), do: state
end
