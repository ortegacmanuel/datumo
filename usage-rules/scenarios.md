# Datumo scenarios

A slice's scenarios are its spec: Given/When/Then from the board, in the
slice's `scenarios.ex`, linked from the model and run by `mix test`. A person
writes them. Change them only when asked; a leaf is written to make them
pass, not the other way round.

```elixir
defmodule Library.Slices.LendBook.Scenarios do
  use Datumo.Model.Scenarios, slice: "Lend book"

  alias Library.Slices.AddBook.BookAdded
  alias Library.Slices.LendBook.{BookLent, LendBook}

  scenario "A book already lent can't be lent again" do
    given [
      %BookAdded{book_id: "b1", title: "The Hobbit"},
      %BookLent{loan_id: "l1", book_id: "b1", member_id: "m1"}
    ]

    decide %LendBook{loan_id: "l2", book_id: "b1", member_id: "m2"}
    expect {:error, :book_already_lent}
  end
end
```

- `given`: the events in the store, as event structs (`[]` for none). Never
  a view's state: a view has no "given state", only events.
- `decide %Command{}` for a state change or an automation, or `read args`
  for a state view (`read nil` when it takes no arguments).
- `expect`: a pattern the result matches. For a decision,
  `{:ok, [%Event{...}]}` or `{:error, reason}`; for a view, what it returns.

Write `given` and `expect` literally: the model reads them, when it compiles,
to check that a given event is produced by some slice and an expected event by
this one. A `given` built by a function runs, but can't be checked.

A generated scenario is a draft (`draft: true`): the happy path guessed from
the fields. `mix datumo.done` and `mix datumo.check` fail while a draft is
left. Make it true, then take `draft: true` out. `mix datumo.gen.scenario
"<slice>" "<name>"` adds another draft.

Each failure case on the board is its own scenario: one `given`, one
`decide` or `read`, one `expect`, with no helpers and no setup outside it.
