defmodule Golden.Slices.LendBook.BookLent do
  @derive {Datumo.Event, type: "BookLent", tags: [:book_id]}
  defstruct [:loan_id, :book_id, :due_on]
end
