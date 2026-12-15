# The Datumo Way

Datumo is a way to build an event-sourced app on the BEAM where the event
model is the program. This page is the doctrine: what holds in every Datumo
app, and why. [Building Courses](building-courses.md) shows it on a domain,
step by step; [Fifteen minutes](fifteen-minutes.md) is the short version.

## The model is the truth

`lib/<app>/model.ex` is the event model, in code: chapters of slices, each
slice with its command, events, read model or processor, its scenarios and
who may call it. It's checked when it compiles: a decider that isn't one, an
event a view reads that no slice produces, a field the code has and the model
doesn't. A board, a diagram, the IDE (`mix datumo.ide`), the HTTP API and the
MCP tools are views of it.

So a change starts in the model, through a generator, never in the code
around it. When the model and the code disagree, the build fails.

## Slices

An app is a list of slices, the steps of its processes. There are three
kinds:

- **State change**: a command comes in, a decider looks at the events that
  matter, and either writes new events or refuses with a reason.
- **State view**: events are folded into what someone reads. No table, no
  projection to keep up to date: the view is computed on every read.
- **Automation**: a processor works the rows of a to-do view, one command per
  row, until the events it writes take the row out.

A slice is a folder. Nothing outside the folder names what's inside it, and
the architecture rules (`Datumo.Rules`, run by `mix test`) say so when that
breaks. Slices don't share code: two slices that fold the same events fold
them each in their own way, for their own decision.

## Given is events

A scenario is a slice's spec: given these events, when this command (or this
read), expect these events, this refusal or this view. `given` is always
events, never a state: the only state there is comes from folding events.

A person writes the scenarios. They are written before the code that makes
them pass, and they don't change to make the code pass.

## Pure deciders

A decision reads events and returns events. It doesn't read a clock, make an
id, call a service or touch the store. What the server fills (an id, an
instant, who's calling) is declared in the model (`generated:`) and made in
the command's `generated/1`, before the decision. Effects live at the edge:
in a processor, before the command it returns.

That's what makes a scenario a plain function call, and a decision
replayable.

## Who's calling: an account, from the first day

Every call has an actor, and the model says who may make it: a slice's
`access` (`:student`, `:admin`, `:signed_in`, `:public`), and the model's
`actors`, the people those names stand for, in a person's words, with what
each one's home shows. `mix test` fails when a slice names an access no
actor stands for.

An actor is an **account**: `%{account_id: "…", roles: ["…"]}`. That's the
shape before anyone signs in (in development, a fake account chosen in the
bar at the top) and after (datumo_auth's sessions and API keys). So sign-in
is something an app adds when it's ready, not something it's built around:
the slices, their scenarios and the leaves that read the actor
(`generated/1` puts `account_id` on a command, a view's `scope/1` reads
it) don't change when it comes. [People and sign-in](people-and-sign-in.md)
is the path, step by step.

## One decision, the events it needs

A decision reads exactly the events it needs, chosen by type and tag, not an
aggregate's stream. A rule that spans two things (a course's seats and a
student's courses) is one query over both: [Dynamic Consistency
Boundaries](https://dcb.events). The write is accepted only if nothing that
query matches was written since it was read; otherwise Datumo reads again and
decides again.

## Deployed events never change

An event that reached production is a fact on disk forever. Its type, fields
and tags are frozen: `mix datumo.freeze` records them at each deploy, and
`mix datumo.freeze --check` fails a build that changes one. A new fact is a
new event type; the old one is retired in the model when nothing produces it.
No upcasters, no rewriting the store.

## Generators write; you write the leaves

Everything that follows from the model is generated: the model's entry, the
modules, the fields, the structs, the scenario drafts, and a stub for every
function only a person can write. Those stubs are the **leaves**: the bodies
of a decider's, a read model's or a processor's functions. They raise
`Datumo.NotWritten` until written.

    mix datumo.leaves "Enroll student"     # what's left to write
    mix datumo.done "Enroll student" --since <the commit that generated it>

`done` passes when the scenarios pass, no leaf is unwritten, the code has the
generators' shape, and (with `--since`) nothing outside the slice's folder
changed. That's the contract for a person and for an agent alike: an agent
writes the leaves, and only those. The rules an agent follows ship with the
package, for its version: `deps/datumo/usage-rules.md`, pointed to from the
app's `AGENTS.md`.

## No database

The store is [FACT](https://hex.pm/packages/fact): events in files, indexed
by type and tag. There's no ORM, no migration, no table. Ecto is used for what
it's good at without a database: a command is an `embedded_schema` validated
by a changeset.
