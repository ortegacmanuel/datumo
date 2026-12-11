defmodule Golden.Slices.RemindLoans.Scenarios do
  use Datumo.Model.Scenarios, slice: "Remind loans"

  alias Golden.Slices.RemindLoans.SendReminder
  alias Golden.Slices.RemindLoans.ReminderSent

  # Generated: the happy path, guessed from the fields. Make it true: the
  # values, the events it's given, what it expects. Add the failure cases.
  # Then take `draft: true` out: `mix datumo.done` fails while it's there.
  scenario "Happy path", draft: true do
    given []
    decide %SendReminder{loan_id: "loan_id-1"}
    expect {:ok, [%ReminderSent{loan_id: "loan_id-1"}]}
  end
end
