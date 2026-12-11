defmodule Golden.Slices.RemindLoans.ReminderSent do
  @derive {Datumo.Event, type: "ReminderSent", tags: [:loan_id]}
  defstruct [:loan_id]
end
