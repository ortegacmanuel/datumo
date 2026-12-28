# 0002 A refusal: reason, words, because

- **Status:** accepted
- **Date:** 2026-12-28 (`says:` since 2026-12-17, built in 0.7.87;
  `because:` built in 0.7.108)

## Context

When a state change refuses, three things can be said:

- which refusal it is;
- what the person is told;
- why the step refuses.

Adam Dymitruk's error cards (his event-model-diagram-maker) keep all three
apart:

- a name, `ERR Unknown Customer`;
- a reason clause naming the facts the command was checked against, `no
  EVT Customer Registered with email = …`;
- a `message` property, the only part a screen shows.

Datumo had the first two of Adam's parts, the reason atom and `says:`, but
nowhere for the why. On NAMU's board the why had been written where the
user's words belong.

## Decision

A refusal scenario says all three:

```elixir
expect {:error, :course_full},
  says: "The course is full: join its waitlist.",
  because: "no seat left: as many StudentEnrolled as the course's capacity"
```

- **The reason** (`:course_full`) is what the decider returns: stable, in
  the ubiquitous language, what code matches on.
- **`says:`** is what the person reads, on every screen and transport (the
  API's 409, MCP, `datumo_live`). One sentence per reason in a slice.
- **`because:`** (optional) is why the step refuses, for whoever reads the
  model: the IDE, the static diagram, the JSON model. No screen shows it.
  One wording per reason in a slice, like `says:`.

The IDE draws each reason a step can refuse with as Adam draws errors: a
red chip beside the step's events, `says:` and `because:` on hover, on the
chapter pages and the zoomed-in overview. It draws no arrow from an error to
its screen; that choice is in namu-estudio's `docs/open-questions.md`, to
revisit.

On the board (eventmodelers), the scenario's error element says the same:
`reason — the words`, a blank line, then the because. The build kit maps
them to `says:` and `because:`. Datumo doesn't read the board.

Navigation after a refusal isn't notation: the screen that issued the
command shows the words, which is what Adam's error-feedback NAV slice
draws.

## Consequences

- `because:` is optional; nothing requires it, and models without it are
  unchanged.
- A model that gives one reason two different `because:` in a slice fails
  to compile, as for `says:`.
- Packs and apps add their because when they have one. Packs aren't
  required to.
- NAMU's board moves its explanations below a blank line (item 38) before
  the kit runs there again.

## Alternatives

- **The why as a code comment** above the `expect`: invisible to the IDE,
  the diagram and the JSON.
- **The why elsewhere on the board** (the slice's details): it comes loose
  from its refusal, and the board is a view, not the truth.
- **One string for words and why** (EVE's `rejected:`): the model and the
  screen have different readers.
- **The words outside the model** (catalogues keyed by code, as API
  standards do): decided against on 2026-12-17; domain and user-facing
  words are the same.

## Sources

- namu-estudio `reports/EM4 Errors and refusals.md`, `reports/Where UI
  words come from.md`, `reports/Refusal words and rationale.md`.
- `docs/2026-12-28-item-15-em4-proposal.md` (item 15).
