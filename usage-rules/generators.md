# Datumo generators

The generators change the model and write the files that follow from it.
Everything that can be derived is generated; the leaves are left to write
(`mix datumo.leaves`). A generator writes nothing when its checks fail, and
says why.

Fields are `name:type`. After the type, marks: `:tag` for an event's tag
(`book_id:string:tag`); for a command's field, `:generated` (the server fills
it: an id, an instant, who's calling) or `:optional`. Types:
`string`, `integer`, `float`, `boolean`, `decimal`, `date`, `time`,
`utc_datetime`, `naive_datetime`, `map`, `array:type`.

## New slices

```sh
mix datumo.gen.state_change "Lend book" --chapter "Lending" \
  --command "LendBook loan_id:string:generated book_id:string member_id:string" \
  --event "BookLent loan_id:string book_id:string:tag member_id:string:tag" \
  --access member

mix datumo.gen.state_view "Loans" --chapter "Lending" \
  --reads BookLent,BookReturned --access librarian

mix datumo.gen.automation "Remind overdue loans" --chapter "Lending" \
  --processor "Reminder" --todo "Overdue loans" \
  --command "SendReminder loan_id:string" \
  --event "ReminderSent loan_id:string:tag sent_on:date"
```

- `--chapter` takes a chapter's name or its start (`"3"` for `"3 · Returns"`).
  A name no chapter has is created at the end of the model (the generator
  says so: check it isn't a typo).
- `--event` may be given more than once.
- `--access <role>` makes a state change or a view served by the transports.
  Without it, nothing serves the slice.
- `--todo none` makes an automation that runs when the app starts.
- `--by "Bo"` (repeatable, also on `gen.repeat`) says who is at the step:
  one of the actor's people (`gen.actor … --person Bo`). An automation's
  `--by` is the person it serves.
- `--after "Step"` / `--before "Step"` place the slice in its chapter;
  without them it goes at the end. A placed view's step reads only events
  told above it; the rest are named, to read on a later repeat
  (`gen.repeat "<view>" --as "…" --after "<step>"`, then its lines).
- `gen.state_change`/`gen.automation --show "<view>"`: a repeat of the view
  right after the new step, the result frame, its lines left to write.
- `mix datumo.reorder "<step>" --after/--before "<step>"` moves a step in
  its chapter; `--chapter "<chapter>" --after/--before "<chapter>"` moves a
  chapter; with neither, the chapters take the reference's order (where
  `mix datumo.validate` prints `order: …`). It refuses an order that breaks
  the model (left-only included); `--dry-run` shows it first.
- The lines get example values to make into the story; the command and
  events are derived from them (no file). The folder gets the decider or
  processor, the read model, and an `Input` stub when a command's field is
  `:generated`: say on the line where its value comes from (`generated(v,
  :id)`, `(v, :now)`, `(v, actor: :field)`) and the stub goes.

## Changing a slice

```sh
mix datumo.gen.event "Lend book" "LoanRefused book_id:string:tag reason:string"
mix datumo.gen.fields LendBook due_on:date
mix datumo.gen.reads "Loans" LoanRefused
mix datumo.gen.scenario "Lend book" "A lent book can't be lent again"
```

- `gen.event`: a new event the slice produces. The decider isn't touched:
  producing it is a leaf.
- `gen.fields`: fields on a command or an event (by module name or event
  type), with the same marks. A frozen event refuses.
- `gen.reads`: an event a view reads, with a new `apply_event/2` leaf.
  `gen.reads --split "<view>"` spreads a view's `reads`, all on its owning
  step, along its steps: each event to the first step after its producer.
- `gen.scenario`: a draft scenario.
- `datumo.eject "<slice>" Name`: a derived command or event into a file in
  the slice's folder; its line says `own(Name)`. `datumo.inspect
  "<slice>"` prints what the model derives, without writing.
- `datumo.scenarios.covered [--remove]`: the scenarios the story tells
  already.
- `gen.personal_field`: a field of an event is personal (`--subject`,
  `--purpose`, `--unique`, `--forgotten`); `--erase-on-request` or
  `--retain 5:years` declares the purpose when the model hasn't yet.

## The contract before its producer

```sh
mix datumo.gen.event --chapter "Lending" "BookAdded book_id:string:tag title:string" --by "Add book"
```

- An event of the model no slice produces yet, in its chapter. Its module is
  in the folder of the slice that will produce it (`--by`), so other slices
  use it now and it never moves.
- Run again to change its fields or tags, or to give it `--by`.
- `gen.state_change`/`gen.automation` with that event take it over (the same
  fields and tags, or nothing is written).

## A slice's life

```sh
mix datumo.deprecate "Lend book" --since 2026-12-11 --sunset 2027-03-01
mix datumo.retire "Reserve book" --because dropped
```

- `deprecate`: the slice runs as before, marked deprecated.
- `retire`: the slice becomes a tombstone in the model and its folder keeps
  only its events' modules. `--because` (`fields`, `tags`, `meaning`,
  `dropped`) says why its events are retired.

## Reading the model

- `mix datumo.leaves ["<slice>"] [--json]`: what's left to write.
- `mix datumo.done "<slice>" [--since <commit>]`: whether a slice is done.
- `mix datumo.check`: every slice, for CI.
- `mix datumo.model --format json|html|mermaid`: the model as data.
- `mix datumo.ide`: the model in the browser, verified against the code.
