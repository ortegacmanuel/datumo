state_change "Lend book" do
  command LendBook, loan_id: "loan_id-1", book_id: "book_id-1", due_on: ~D[2026-01-01]
  decider Slices.LendBook.Decider
  event BookLent, loan_id: "loan_id-1", book_id: tag("book_id-1"), due_on: ~D[2026-01-01]
  access :member
end

state_view "Loans" do
  reads [Slices.LendBook.BookLent]
  read_model Slices.Loans.ReadModel
end

automation "Remind loans" do
  processor Slices.RemindLoans.Processor, name: "Reminder"
  todo "Loans"
  command SendReminder, loan_id: "loan_id-1"
  decider Slices.RemindLoans.Decider
  event ReminderSent, loan_id: tag("loan_id-1")
end
