defmodule Golden.Slices.LendBook.Scenarios do
  use Datumo.Model.Scenarios, slice: "Lend book"

  alias Golden.Slices.LendBook.LendBook
  alias Golden.Slices.LendBook.BookLent

  # Generated: the happy path, guessed from the fields. Make it true: the
  # values, the events it's given, what it expects. Add the failure cases.
  # Then take `draft: true` out: `mix datumo.done` fails while it's there.
  scenario "Happy path", draft: true do
    given []
    decide %LendBook{loan_id: "loan_id-1", book_id: "book_id-1", due_on: ~D[2026-01-01]}
    expect {:ok, [%BookLent{loan_id: "loan_id-1", book_id: "book_id-1", due_on: ~D[2026-01-01]}]}
  end
end
