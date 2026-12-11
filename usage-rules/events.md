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

## Events before their producer

An event is part of the contract from the moment it's modelled, before the
slice that produces it is built. Put it in its chapter with
`mix datumo.gen.event --chapter "Lending" "BookAdded book_id:string:tag
title:string" --by "Add book"`: the model gets `event
Slices.AddBook.BookAdded, fields: …, tags: …` outside any slice, and the
struct goes in Add book's folder. Other slices can then be given it in their
scenarios and views can read it, whatever the order they're built in. When
Add book is generated with the same fields and tags, it takes the event
over: same module, same file. Different fields are refused: change the
contract first. Without `--by` it's a type only (brainstormed), which a
view can read by name but a scenario can't use until it has its module.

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
