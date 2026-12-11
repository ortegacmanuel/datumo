state_change "Lend book" do
  command Slices.LendBook.LendBook, fields: [loan_id: :string, book_id: :string, due_on: :date]
  decider Slices.LendBook.Decider

  event Slices.LendBook.BookLent,
    fields: [loan_id: :string, book_id: :string, due_on: :date],
    tags: [:book_id]

  scenarios Slices.LendBook.Scenarios
  access :member
end

state_view "Loans" do
  read_model Slices.Loans.ReadModel
  reads [Slices.LendBook.BookLent]
  scenarios Slices.Loans.Scenarios
end

automation "Remind loans" do
  processor Slices.RemindLoans.Processor, name: "Reminder"
  todo "Loans"
  command Slices.RemindLoans.SendReminder, fields: [loan_id: :string]
  decider Slices.RemindLoans.Decider
  event Slices.RemindLoans.ReminderSent, fields: [loan_id: :string], tags: [:loan_id]
  scenarios Slices.RemindLoans.Scenarios
end
