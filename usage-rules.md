# Datumo usage rules

Datumo builds an information system from an event model. The model is code:
`lib/<app>/model.ex` lists every chapter and slice, with their commands,
events, fields and scenarios. The board and the IDE (`mix datumo.ide`) only
show it. The code is checked against the model when it compiles.

These rules are the ones of the Datumo version in `mix.lock`. The details are
in `deps/datumo/usage-rules/`:

- `slices.md`: the three kinds of slice and what each leaf does.
- `scenarios.md`: writing a slice's scenarios.
- `generators.md`: every `mix datumo.*` task that changes the model.
- `events.md`: deployed events never change; how to evolve them.
- `packs.md`: a capability brought in by one `pack` line; its hooks.

## Who writes what

| What | Who |
|---|---|
| `model.ex`, the slice's files | the generators (`mix datumo.gen.*`, `datumo.deprecate`, `datumo.retire`, `datumo.eject`) |
| the story: the example values on `model.ex`'s lines | a person (it's the spec) |
| the model's words: field labels, enum value labels, refusal messages | `mix datumo.gen.words` (into `model.ex`'s `vocabulary` and a slice's `refusals`) |
| `scenarios.ex` (the spec) | a person, or you only when asked |
| the leaves: the bodies that raise `Datumo.NotWritten` | you |
| a pack's hooks module, after `mix datumo.pack.install` | you |

A command or event is derived from its line in `model.ex` (`command
OpenCourse, title: "Elixir 101"`): no file holds it, `mix datumo.inspect
"<slice>"` prints it. One the app took into a file says `own(Name)` on its
line (`mix datumo.eject`).

A slice's leaves are the functions of its decider, its read model or its
processor, plus its `Input` module's `validate/1` or `generated/2` when it
has one (or an own command's `changeset/2` or `generated/1`).
`mix datumo.leaves "<slice>"` lists the ones still to write.

## Writing a slice

1. `mix datumo.leaves "<slice>"`: what's left, and the scenarios with their
   results.
2. Write those function bodies, in the files the generators wrote. Read the
   slice's `scenarios.ex` first: it's the spec.
3. `mix datumo.done "<slice>"` until it passes. It runs the scenarios, checks
   no leaf is left and the files keep the generators' shape, and runs the
   architecture rules.

Stay in the slice's folder (`lib/<app>/slices/<slice>/`). A helper goes in its
own module in that folder: `decider.ex` and `read_model.ex` define only the
contract's functions, private ones included (the `slice_contract` rule).

Don't edit `model.ex`, `scenarios.ex`, an own command's schema, an own
event's struct or `@derive`, or any file outside the slice's folder. If the slice needs one
of those (a field, an event, another view), stop and say which generator
call or decision it needs. `mix datumo.done "<slice>" --since <commit>` fails
when anything outside the slice's leaves changed.

## What always holds

- **The given is events.** A decision or a view knows only events read from
  the store, and the command's data. Nothing else: no database, no files, no
  other process.
- **Deciders and read models are pure.** No clock, no random ids, no HTTP, no
  store calls. An id or an instant comes in the command, filled by the
  server (`generated:` in the command, see `slices.md`); a view's today
  comes from its `generated/1`. The `:pure_slices` rule checks it, through
  the app's modules. Never list a module under `pure:` to silence it: only
  one that is pure, with why.
- **There's no database.** No Repo, no persisted schema, no migration
  (`no_persistence`). Views are folds of events, computed when read.
- **A deployed event never changes**: not its fields, not its tags, not its
  meaning. Record a new fact as a new event (`events.md`).
- **Effects happen at the edge**: in an automation's processor, before it
  returns its command, never in a decider.
- **Replace, don't amend.** A slice that no longer fits isn't given options
  or branches for a second need: a new slice is made for it, and the old
  one is deleted (never deployed) or deprecated and retired (deployed). A
  pack's slice is superseded the same way, not stretched (`packs.md`).

## Order in the story

- **One rule:** a view reads only events told to its left (above it in
  `model.ex`); `:left_only` refuses the rest. A state change's given is the
  events above it.
- **The rest is convention:** after a state change, its result frame (the
  view the person sees next); a view's own block where it first shows,
  later showings as `repeats`; two state changes in a row are allowed.
- Place a new slice with `--after "Step"` / `--before "Step"`; add the
  result frame with `gen.state_change … --show "View"`. Never reorder
  steps to dodge `:left_only`: read the event on a later repeat.

## Words a person reads

A field's label, an enum value's and a refusal's message are the model's
(`vocabulary`, a slice's `refusals`), never a screen's: read them with
`Datumo.Vocabulary.label/3`, `values/3` and `message/3`. The web and MCP
errors already carry the message. A new refusal in a scenario needs its
words: `mix datumo.gen.words refusal "<slice>" <reason> "…"`, or `message`
for words every slice shares.

A screen asks the model, never re-implements it: `Model.can?/2` to show an
action, `Model.validate/2` while a form is typed in, `Model.watch/2` to
re-read a view when it changes (no polling timers), `Model.execute/3` and
`Model.read/3` to act and read. A slice title in code must be a live slice
(the `slice_titles` rule).

A view says what it returns in the model (`returns:`, `fields:`, `args:`,
written by `mix datumo.gen.shape`); its scenarios fail when the read model
returns something else. Change the shape with the generator, not by
returning a different term.

## Checks

- `mix test`: the scenarios of every slice, and the architecture rules.
- `mix datumo.done "<slice>"`: one slice.
- `mix datumo.check`: every slice (for CI).
- `mix datumo.freeze --check`: no deployed event changed.
