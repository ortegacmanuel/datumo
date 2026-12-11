defmodule Golden.Slices.Loans.Scenarios do
  use Datumo.Model.Scenarios, slice: "Loans"

  alias Golden.Slices.LendBook.BookLent

  # Generated: the happy path, guessed from the fields. Make it true: the
  # values, the events it's given, what it expects. Add the failure cases.
  # Then take `draft: true` out: `mix datumo.done` fails while it's there.
  scenario "Happy path", draft: true do
    given [%BookLent{loan_id: "loan_id-1", book_id: "book_id-1", due_on: ~D[2026-01-01]}]
    read nil
    expect :write_the_view_this_given_makes
  end
end
