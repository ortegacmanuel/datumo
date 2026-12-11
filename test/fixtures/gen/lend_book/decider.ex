defmodule Golden.Slices.LendBook.Decider do
  use Datumo.StateChange

  alias Golden.Slices.LendBook.LendBook

  @impl true
  def query(%LendBook{} = _command),
    do: raise(Datumo.NotWritten, "Lend book: query/1, the events this decision reads")

  @impl true
  def initial_state,
    do: raise(Datumo.NotWritten, "Lend book: initial_state/0")

  @impl true
  def apply_event(_state, %{"event_type" => "BookLent"}),
    do: raise(Datumo.NotWritten, "Lend book: apply_event/2 for BookLent")

  def apply_event(state, _event), do: state

  @impl true
  def execute(%LendBook{} = _command, _state),
    do: raise(Datumo.NotWritten, "Lend book: execute/2, the decision")
end
