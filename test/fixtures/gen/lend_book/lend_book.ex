defmodule Golden.Slices.LendBook.LendBook do
  use Datumo.Command

  embedded_schema do
    field :loan_id, :string
    field :book_id, :string
    field :due_on, :date
  end
end
