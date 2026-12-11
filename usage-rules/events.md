# Datumo events

An event is a fact the business recorded. Its struct carries the type and
the tags:

```elixir
defmodule Library.Slices.LendBook.BookLent do
  @derive {Datumo.Event, type: "BookLent", tags: [:book_id, :member_id]}
  defstruct [:loan_id, :book_id, :member_id]
end
```

`type` is the event's name on the board, verbatim, and what the store keeps.
Renaming the module doesn't rename the fact. The generators write this file;
change it only through them.

## Deployed events never change

Once deployed, an event is frozen: its type, fields, tags and meaning stay as
they are, because the store keeps every one ever written. The events lock
(`priv/datumo/events.lock.json`) lists the frozen events; `mix datumo.freeze`
adds the newly deployed ones, and `mix datumo.freeze --check` fails when the
model changed one.

When the business needs a different fact:

1. Add the new event: `mix datumo.gen.event "<slice>" "<Event> ..."`.
2. Write the decider to produce it, and the views to read both
   (`mix datumo.gen.reads`).
3. Once no slice produces the old event, retire it
   (`mix datumo.retire ... --because fields|tags|meaning|dropped`).

Never edit a frozen event's struct, rewrite stored events, or write an
upcaster: old events stay as they were written, and every view reads them as
they are.
