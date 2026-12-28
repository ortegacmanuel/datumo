# 0001 What goes in model.ex

- **Status:** accepted
- **Date:** 2026-12-17, recorded 2026-12-28

## Context

`model.ex` is the truth: the board, the IDE and the static diagram are views
of it. Every word added to its DSL is a word every app, pack, generator,
agent and view has to know. Earlier versions let it grow words that weren't
Event Modeling: a vocabulary of messages and labels, words for screens. They
put presentation in the model and made it harder to read as a story.

## Decision

The DSL is notation: what an event model draws, written as code. Three
tiers:

1. **Notation, always:** chapters and slices (state change, state view,
   automation, repeats), commands, events, views, screens, actors and the
   people in them (`people:`, `by`), access, scenarios (given, decide or
   read, expect, with a refusal's `says:` and `because:`).
2. **Opt-in additions,** only when all five hold:
   1. the runtime or the store needs the fact;
   2. nothing on the board can say it;
   3. there's no better home outside the model;
   4. a dated decision admits it;
   5. a reference app (Library, Courses, NAMU) uses it in a way that
      isn't the default.

   Today: tags, personal data, a slice's lifecycle (deprecated, retired),
   a pack's entry point.
3. **Outside model.ex:** the store and identity are app config; the
   screens' words and the home are `datumo_live` config; labels and other
   page wording are each page's.

**The tripwire:** if a new word needs a second new word to make sense, stop
and reconsider; it's usually a feature looking for a home outside the
model.

Scenario files (`scenarios.ex`, one per slice) are part of the model. They
are split out only to keep `model.ex` readable; small slices may say theirs
inline. What holds for `model.ex` holds for them.

## Consequences

- A proposal for a new DSL word states which tier it's in and, for tier 2,
  how it meets the five conditions.
- The old vocabulary (`vocabulary`, `message`, `label`, a slice's
  `refusals`, the elements' `labels:` and `values:`) is removed in 0.8.0,
  once NAMU has moved; until then it still works.
- Generators and agents write notation; they don't invent options.

## Alternatives

- **A free DSL, growing with each app's needs:** the path that produced
  the vocabulary. The model stops reading as an event model.
- **Only Event Modeling's elements, no additions:** too strict. The store
  needs tags, erasure needs to know which data is personal.

## Sources

- namu-estudio `reports/Datumo DSL and Event Modeling notation.md`
  (2026-12-17), the decision on words (option 3) and `says:`.
- Martin Rosén-Lidholm comparison, MR8 (2026-12-21): the fifth condition
  and the tripwire.
- Item 15 (2026-12-28): this record instead of a guide section; scenario
  files are part of the model.
