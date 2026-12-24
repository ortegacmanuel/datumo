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

## Personal data

A field holding a person's data (a name, an email, a phone) is declared
personal in the model, with whose it is and why it's kept:

```elixir
personal_purposes do
  purpose :account, erase: :on_request
  purpose :eudr, retain: {5, :years}
end

event Slices.Register.UserRegistered,
  fields: [user_id: :string, name: :string, email: :string],
  tags: [:user_id],
  personal: [
    name: [subject: :user_id, purpose: :account],
    email: [subject: :user_id, purpose: :account, unique: true]
  ]
```

Declare it with `mix datumo.gen.personal_field UserRegistered email
--subject user_id --purpose account --unique`: the model's entry and the
struct's `@derive {Datumo.Event, …, personal: [...]}` (which keeps the field
out of `inspect/1`) together.

- **Never tag a personal field.** A tag is indexed by every store and is
  part of the frozen fact: an erased person's email would stay in it. Tag
  the person's id (`:user_id`) instead; the model refuses a tag built from a
  personal field.
- **The subject is an id**, a field of the same event that isn't personal.
- A field that isn't a string says what it reads as once erased
  (`forgotten:`); a string reads as `""`. Folds and views must accept it.
- **Don't log events or records whole** in a leaf: `inspect/1` of a struct
  hides personal fields, a plain record map doesn't.
- A deployed event can't simply be declared personal: its old records hold
  the values in the clear, and `mix datumo.freeze --check` refuses it. Move
  them into the vault once with `mix datumo.store.copy --adopt-personal`
  (the app stopped; into a new store, checked event by event), which drops
  the tags on them from the old records and records `personal_adopted
  "Type", on: …` in the model.
- A deployed event can't be declared personal by the generator: its stored
  records hold the value in the clear.

The values live in a vault beside the store, not in the events: start
`Datumo.App` with `personal: [vault: {Datumo.Vault.Files, path: …}, secret:
{:env, "APP_VAULT_SECRET"}]` (it refuses to start without it once the model
declares a personal field). Deciders, views and processors get the values
as before; an erased one reads as its `forgotten:` value. A `unique: true`
value another subject holds refuses the command with `{:error,
:<field>_taken}` (`:email_taken`), in the store and in scenarios alike, so
write that scenario instead of checking in the decider. Find who holds one
with `Model.lookup(:email, email)` (sign-in), never with a tag query.

A purpose whose values are **restricted** (an erasure deferred by the law,
`Datumo.Store.Personal.restrict/3`) reads as forgotten everywhere except in
the read models that declare it: `read_model Mod, reads_purposes:
[:contracts]`. Declare it only on a view that must go on using the data for
that purpose (the contracts a tax inspection asks for), never to get round
the restriction.

## Deployed events never change

Once deployed, an event is frozen: its type, fields, tags, field types and
meaning stay as they are, because the store keeps every one ever written. The
events lock (`priv/datumo/events.lock.json`) lists the frozen events;
`mix datumo.freeze` adds the newly deployed ones, and `mix datumo.freeze
--check` fails when the model changed one. A field's type (from the model's
`fields:`) never changes, not even to a wider one.

When the business needs a different fact:

1. Add the new event: `mix datumo.gen.event "<slice>" "<Event> ..."`.
2. Write the decider to produce it, and the views to read both
   (`mix datumo.gen.reads`).
3. Once no slice produces the old event, retire it
   (`mix datumo.retire ... --because fields|tags|meaning|dropped`).

Never edit a frozen event's struct, rewrite stored events, or write an
upcaster: old events stay as they were written, and every view reads them as
they are.
