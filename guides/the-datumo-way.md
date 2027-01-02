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

A slice plays two parts. In the story it's a **step**; in the code it's a
**unit**. Usually they're the same, but a story sometimes needs a step
again: the same command or view, later on, from somewhere else. That's a
**repeat**, written where it happens:

```elixir
chapter "16 · The focused action" do
  repeats "Lend a book", as: "Lend a book from an action"
end
```

A repeat is a step and nothing more: no folder, no page, no tool, no
access, no scenarios. Those belong to the slice, said once, as Adam
Dymitruk's article ties each specification to one command or view. If the
step needs any of them for itself, it's a different slice.
`mix datumo.gen.repeat` writes the line. `mix datumo.gen.story` puts a
step's example values on its lines (a repeat's too) where the model has
none yet: a build kit uses it to bring a board's examples across, and it
reports, never overwrites, what a person already wrote.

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
the command's `generated/1`, before the decision. A view follows the same
rule: today's date comes from its own `generated/1`. Effects live at the edge:
in a processor, before the command it returns.

That's what makes a scenario a plain function call, and a decision
replayable. The `:pure_slices` rule checks it (`Datumo.Rules.PureSlices`).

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

An event that reached production is a fact on disk forever. Its type, fields,
field types and tags are frozen: `mix datumo.freeze` records them at each deploy, and
`mix datumo.freeze --check` fails a build that changes one. A new fact is a
new event type; the old one is retired in the model when nothing produces it.
No upcasters, no rewriting the store.

## Replace, don't amend

When what an app needs changes, its slices don't grow options: the slice
that no longer fits is replaced by a new one that matches what's needed
now, and the old one goes. It is the Event Modeling way: a slice built
badly is "just replaced" (Adam Dymitruk), and a change to a slice already
built is a new slice (Martin Dilger). Duplication between slices is cheaper
than a slice bent to serve two needs.

- **Not deployed yet**: the slice is deleted, its entry in `model.ex` and
  its folder. Nothing of it is frozen, so nothing remembers it.
- **Deployed**: the new slice is added beside it, and the old one is
  deprecated, then retired (`mix datumo.deprecate`, `mix datumo.retire`).
  Retired, it's a tombstone: its name is reserved and its events stay
  readable, because they're facts on disk.
- **A new fact is a new event**, never a changed one (above).

Datumo is built so this is cheap. Slices share no code, so deleting one
touches nothing else; the generators make a new one in a command; the
scenarios say what the new one must do before it's written; retiring keeps
the history without keeping the code alive.

The same holds for packs: a pack's slice that doesn't fit is superseded
(below), not stretched.

## Packs: use, supersede, eject

A pack (`Datumo.Pack`) brings a whole capability into the model through one
line: accounts and sign-in, erasure. Building on one is a choice made per
feature, and the question is whether the feature is **the same thing** the
pack does, or a different thing that looks like it. A different actor, a
different scope, a different lifecycle, or the app's own vocabulary and
rules make it a different thing.

- **Use it** when it is the same thing. Its settings and hooks adjust the
  questions it already asks (who may invite, who may register). A hook
  never adds a new actor, scope or lifecycle: that's a different thing.
- **Supersede it** when the app needs a different thing: leave the pack's
  slices out with `except:` (or don't serve them), and model the app's own
  slices, with the app's own events. The pack's events stay readable. The
  app keeps using the pack's building blocks where they fit (an account, a
  session, a link token): what the feature means is the app's.
- **Eject a slice** (`mix datumo.pack.eject`) only to change the pack's own
  behaviour for this app. The copy keeps the pack's events and stops
  receiving its fixes, so it is the last resort.
- **Ask for a new pack, or a new pack version,** when a second app needs the
  same thing, not before. One app's need is the app's slices.

A pack's free-form fields (`context` in datumo_auth) carry ids that link
back to the app's own records, nothing more. The business facts are the
app's events: the pack can't check or version what's inside a map it only
carries.

## Act, then see what changed

Using a Datumo app is reading a choose-your-own-adventure book: you see the
state of the world, you choose, and you land on a page where the world has
changed. That loop is the framework's job, not each page's, and it needs
nothing new in the model: a state change says the events it produces (`event`), a view
what it `reads`, each slice its `access`. So Datumo knows which views show
what an action did (`Datumo.Loop`), following the automations it sets
going.

  * `mix datumo.verify` and the rules test warn on a **blind action**: one a
    person may call whose result no view they may read shows (the `:loop`
    rule).
  * datumo_live lands a page there after success: back where the person came
    from when that page shows the change, else the first page that does,
    never the form again. A page can say where instead (`landing/2`), as a
    place in the model, and `mix datumo.live.check` checks it.

Each step a person sees names its **screen** (`screen "My courses"`): first
in a state change, last in a view. Steps that name the same screen are one
page. The generators write it: `--screen "…"`, or the step's title when the
model already names its screens (a new app does). A model whose steps don't
name screens keeps its pages per slice until all of them do, at once.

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
