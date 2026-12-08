# A model whose code disagrees with it in one place, for Datumo.Verify and
# the IDE: one scenario passes, one fails, and one slice has none.
defmodule Datumo.VerifyTest.LendScenarios do
  use Datumo.Model.Scenarios, slice: "Lend book"

  alias Datumo.Lending.LendBook

  scenario "A book never added can't be lent" do
    decide %LendBook{loan_id: "l1", book_id: "b1", member_id: "m1"}
    expect {:error, :book_not_found}
  end

  scenario "The code says otherwise" do
    decide %LendBook{loan_id: "l1", book_id: "b1", member_id: "m1"}
    expect {:error, :no_such_book}
  end
end

defmodule Datumo.VerifyTest.Model do
  use Datumo.Model, name: "Verify"

  alias Datumo.Lending

  produced_elsewhere [Lending.BookAdded]

  chapter "Lending" do
    state_change "Lend book" do
      command Lending.LendBook
      decider Lending.Decider
      produces Lending.BookLent
      scenarios Datumo.VerifyTest.LendScenarios
    end

    state_view "Loans" do
      read_model Lending.Loans
      reads [Lending.BookLent]
    end
  end
end
