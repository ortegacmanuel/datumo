defmodule Golden.Slices.RemindLoans.Decider do
  use Datumo.StateChange

  alias Golden.Slices.RemindLoans.SendReminder

  @impl true
  def query(%SendReminder{} = _command),
    do: raise(Datumo.NotWritten, "Remind loans: query/1, the events this decision reads")

  @impl true
  def initial_state,
    do: raise(Datumo.NotWritten, "Remind loans: initial_state/0")

  @impl true
  def apply_event(_state, %{"event_type" => "ReminderSent"}),
    do: raise(Datumo.NotWritten, "Remind loans: apply_event/2 for ReminderSent")

  def apply_event(state, _event), do: state

  @impl true
  def execute(%SendReminder{} = _command, _state),
    do: raise(Datumo.NotWritten, "Remind loans: execute/2, the decision")
end
