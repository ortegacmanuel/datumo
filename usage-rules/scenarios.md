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

    expect {:error, :book_already_lent},
      says: "Someone has this book already.",
      because: "a BookLent for it with no BookReturned after"
  end
end
```

- `given`: the events in the store, as event structs (`[]` for none). Never
  a view's state: a view has no "given state", only events.
- `decide %Command{}` for a state change or an automation, or `read args`
  for a state view (`read nil` when it takes no arguments).
- `expect`: a pattern the result matches. For a decision,
  `{:ok, [%Event{...}]}` or `{:error, reason}`; for a view, what it returns.
- A refusal (`{:error, reason}`) says what the person reads with `says:`, and
  may say why the step refuses with `because:`: the facts it was checked
  against, for people reading the model (no screen shows it). One sentence
  and one because per reason in a slice. From the board, the error's
  description is `reason — words`, a blank line, then the because.

Write `given` and `expect` literally: the model reads them, when it compiles,
to check that a given event is produced by some slice and an expected event by
this one. A `given` built by a function runs, but can't be checked.

Example values are what the store and the screens would hold:

- each value casts exactly to its field's declared type and comes back from
  JSON as itself: `capacity: 2`, not `"2"`; `~U[2026-03-05 09:00:00Z]`, not a
  string and without microseconds; a map's keys as strings. The
  `:example_types` rule says which ones don't;
- an e-mail address uses a domain kept for examples (`ana@example.com`,
  `bo@lastrojas.test`), never one someone may own. The `:example_emails` rule
  says which ones don't. The same goes for names, phones and ids: make them up.

The happy path is the story's: the example values on the slice's lines in
`model.ex`, checked by `mix test` at the slice's place on the timeline. A
scenario that only says it again is listed by `mix
datumo.scenarios.covered` (`--remove` takes it out). Scenarios are for
what the story doesn't tell: the failure cases, and other paths.

`mix datumo.gen.scenario "<slice>" "<name>"` adds a draft (`draft: true`).
`mix datumo.done` and `mix datumo.check` fail while a draft is left. Make it
true, then take `draft: true` out.

Each failure case on the board is its own scenario: one `given`, one
`decide` or `read`, one `expect`, with no helpers and no setup outside it.
