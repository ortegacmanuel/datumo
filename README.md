# Datumo

An Elixir framework for building information systems, with
[Event Modeling](https://eventmodeling.org) and event sourcing built in.

You describe the system as slices: commands that record events, and views
that read them. Datumo runs that model on [FACT](https://github.com/evntd/fact),
a file-based event store, so there's no database server.

New to it? [Two operations](guides/two-operations.md) says what Datumo is for
and why it has each layer, [The Datumo Way](guides/the-datumo-way.md) is the doctrine,
[Building Courses](guides/building-courses.md) builds a small domain from an
empty app, and [Fifteen minutes](guides/fifteen-minutes.md) is the short tour.

What 1.0 stands for:

- **The event model is the code.** `model.ex` declares the app's chapters
  and slices. Datumo runs it and checks it against the reference model
  taken from your board.
- **Scenarios are the tests.** Each slice's Given/When/Then scenarios run
  as its tests.
- **Pure deciders.** A decision sees only past events and the command's data.
- **DCB on FACT.** Each slice names the events it needs, with no aggregates
  and no streams. An append fails if anything the decision read has changed.
- **Frozen events.** A deployed event never changes shape. A change is a new
  event, and a check at deploy enforces it.

> **Early.** Datumo is being extracted from two real apps. Until 1.0 the API
> can change between minor versions; every change that touches your slices is
> in the changelog.

*Datumo* is Esperanto for "a datum": one piece of data, one fact.

## What it is

Each slice of the board becomes a small module that Datumo runs:

- **Write slices** implement `Datumo.StateChange`: `query/1` names the past
  events the decision needs, `apply_event/2` folds them, `execute/2` decides.
  `Datumo.Decide` reads, folds, decides and appends with a
  [DCB](https://dcb.events) append condition: the append fails if anything the
  decision read changed in between, and the decision is retried.
- **Read slices** implement `Datumo.StateView`: the view is folded when it's
  read, from the events its query names. No tables to keep in sync.
- **Events** are structs that say their board type and tags:
  `@derive {Datumo.Event, type: "BookLent", tags: [:book_id, :member_id]}`.
- **Commands** are `embedded_schema`s (`use Datumo.Command`): `new/2` checks
  their shape with an Ecto changeset before anything is decided.
- **Tests are the board's scenarios**: `Datumo.Scenario` runs
  `given |> decide |> expect` through the slice's own query, so a query that
  misses an event fails the test instead of passing silently.
- **Architecture rules** keep it that way: `Datumo.Rules` checks that a slice
  names no other slice, that its decider defines only the contract, that its
  model matches the reference model, and more.

The opinions are deliberate: one store (FACT), DCB instead of aggregates,
folding on read, Ecto changesets for input. No database server.

Slices are replaced, not amended. When a need changes, the slice that no
longer fits gives way to a new one: deleted if it never reached production,
retired (its events kept) if it did. Packs follow the same rule: a feature
that isn't the pack's is the app's own slices, not a new option in the pack.
[The Datumo Way](guides/the-datumo-way.md) says why and how.

Slices never name the store: they query with `Datumo.Query`, and every read
and append goes through `Datumo.Store`. FACT is the store Datumo supports;
the behaviour exists so another one can be added if FACT ever reaches a
limit, and `Datumo.Store.Memory` keeps it honest in tests.

## Agents

Datumo's rules for agents ship in the package: `usage-rules.md` and
`usage-rules/` (slices, scenarios, generators, events). In an app they're in
`deps/datumo/`, so they're always the rules of the version `mix.lock` pins.

`mix datumo.agents` writes Datumo's block in the app's `AGENTS.md`: write
only a slice's leaves (`mix datumo.leaves`), never the model, the scenarios,
the commands or the events; stop and name the generator call when the slice
needs more; done is `mix datumo.done`. It goes between `<!-- datumo-start
-->` and `<!-- datumo-end -->`, inside the `usage-rules` region Phoenix and
the [usage_rules](https://hexdocs.pm/usage_rules) package use, and nothing
else in the file changes. With no `AGENTS.md`, it writes one. `mix
datumo.new` and `mix datumo.install` write the block too; after upgrading
Datumo, run `mix datumo.agents` again (`--check` in CI fails while it's
out of date).

## Installation

In a Phoenix app (`mix phx.new my_app --no-ecto`):

```sh
mix igniter.install datumo
```

That adds the dependency and the thin layer an app keeps: FACT and a
`TaskSupervisor` in the supervision tree, `fact_db/0`, the store's path per
environment, `datumo.setup` and `datumo.reset` in the aliases, and the
architecture rules (`config` and one test file). It changes nothing that's
already there, so it can run again. Without
[Igniter](https://hexdocs.pm/igniter), add `{:datumo, "~> 0.6"}` and see
`mix help datumo.install` for what to set up by hand.

## A write slice

```elixir
defmodule Library.Slices.LendBook.Decider do
  use Datumo.StateChange

  alias Library.Slices.LendBook.{BookLent, LendBook}

  @impl true
  def query(%LendBook{book_id: book_id}) do
    Datumo.Query.types(["BookAdded", "BookLent"])
    |> Datumo.Query.tags(["book:#{book_id}"])
  end

  @impl true
  def initial_state, do: %{added: false, lent: false}

  @impl true
  def apply_event(state, %{"event_type" => "BookAdded"}), do: %{state | added: true}
  def apply_event(state, %{"event_type" => "BookLent"}), do: %{state | lent: true}

  @impl true
  def execute(%LendBook{} = cmd, state) do
    cond do
      not state.added -> {:error, :book_not_found}
      state.lent -> {:error, :book_already_lent}
      true -> {:ok, [%BookLent{loan_id: cmd.loan_id, book_id: cmd.book_id, member_id: cmd.member_id}]}
    end
  end
end

Datumo.Decide.execute(db, Library.Slices.LendBook.Decider, cmd)
```

## The model

The app's event model is declared in code, in the board's words, and checked
when it compiles:

```elixir
defmodule MyApp.Model do
  use Datumo.Model, name: "Lending library"

  alias MyApp.Slices.{Catalogue, LendBook}

  chapter "Lending library" do
    state_change "Lend book" do
      command LendBook.LendBook
      event LendBook.BookLent
    end

    state_view "Catalogue" do
      read_model Catalogue.ReadModel
      reads [LendBook.BookLent]
    end
  end
end
```

A slice's decider and scenarios are its own by its title (since 0.7.87):
"Lend book" has `MyApp.Slices.LendBook.Decider` and, when it has scenarios,
`MyApp.Slices.LendBook.Scenarios`; `decider …` or `scenarios …` in the slice
names another module. Scenarios can also be written in the slice itself,
`scenarios do … end`, while they're few.

A decider that isn't a `Datumo.StateChange`, an event a view reads that no
slice produces, an automation whose to-do list isn't a view of the model:
each is a `CompileError` naming its chapter and slice. `mix datumo.model`
prints it as JSON (or draws it: see below).

### Fields

A command and an event can say what they carry, and an event its tags:

```elixir
state_change "Lend book" do
  command LendBook.LendBook,
    fields: [loan_id: :string, book_id: :string, member_id: :string]

  event LendBook.BookLent,
    fields: [loan_id: :string, book_id: :string, member_id: :string],
    tags: [:book_id, :member_id]
end
```

`event` is one event the slice produces, one line per event; `produces`
is its old word, still read (a module or a list, without details). `fields:`
and `tags:` are optional. Declared, the model is the
truth and the code has to follow it: the command's schema fields and types,
the event's struct keys and its `@derive {Datumo.Event, tags: …}`. A
difference is a `CompileError`. The types are Ecto's (`:string`, `:integer`,
`:float`, `:boolean`, `:decimal`, `:date`, `:time`, `:utc_datetime`,
`:naive_datetime`, `:map`, `{:array, type}`); an event's struct has none, so
for events only names are checked. A model with fields prints as JSON
version 2.

Datumo knows only its own model, not the tool you model in. A **reference
model** (the same JSON) is what a translator writes from your modelling tool's
board; the build kit below does it for eventmodelers.ai, and another kit could
do it for another tool. With

```elixir
config :my_app, Datumo.Rules, model: MyApp.Model, reference: "path/to/model.json"
```

`mix datumo.validate` compares the model in code with the reference, slice by
slice and event tag by event tag (`Datumo.Model.diff/2`), and so does the
`:reference_model` rule in `mix test`. Where a chapter's steps stand in
another order than the reference's, it prints `order: …` (a warning,
`Datumo.Model.order_diff/2`), and `mix datumo.reorder` puts them in the
reference's order.

### Scenarios

A slice's scenarios live in its folder and the model links them:

```elixir
defmodule MyApp.Slices.LendBook.Scenarios do
  use Datumo.Model.Scenarios, slice: "Lend book"

  alias MyApp.Slices.AddBook.BookAdded
  alias MyApp.Slices.LendBook.{BookLent, LendBook}

  scenario "A book already lent can't be lent again" do
    given [%BookAdded{book_id: "b1"}, %BookLent{loan_id: "l1", book_id: "b1"}]
    decide %LendBook{loan_id: "l2", book_id: "b1"}
    expect {:error, :book_already_lent}
  end
end

# in the model
state_change "Lend book" do
  # …
  scenarios LendBook.Scenarios
end
```

The model checks them when it compiles: a view's scenarios `read`, the others
`decide` the slice's own command, `expect` names only events the slice
produces, `given` only events some slice produces. One test file runs them all,
through `Datumo.Scenario` (the production queries read the `given`):

```elixir
defmodule MyApp.ModelTest do
  use Datumo.Model.Test, model: MyApp.Model
end
```

They're part of the model: `mix datumo.model` prints each scenario's `given`,
`when`, `then` and `error`, and `diff/2` compares them with the reference's for
every slice that has scenarios in the code.

### Screens

A step a person sees names its screen, Event Modeling's UI element: first in
a state change (screen → command → events), last in a view (events → read
model → screen).

```elixir
state_change "Lend book" do
  screen "Lend a book"
  command LendBook.LendBook
  ...
end

state_view "Catalogue" do
  read_model Catalogue.ReadModel
  reads [LendBook.BookLent]
  screen "Catalogue"
end
```

Slices that name the same screen are one screen. What it shows, what the
person types and what travels from the screen before are worked out from the
model (`Datumo.Model.screens/1`), and the pictures draw each screen as a small
wireframe on the timeline, with arrows from one screen to the next.

A screen is **not a channel**: it doesn't limit how a slice is called. Every
slice with `access` is served on every way in (below), screen or not; a
script, a program or an agent calls the same state change a person calls
from the screen. Nor is it technical: screens are a means to understand the
data flow and the whole feature.

### Seeing the model

The model is data, so Datumo draws it; nobody draws it by hand:

```sh
mix datumo.model --format html --output model.html   # one page, no server, no JavaScript
mix datumo.model --format mermaid --chapter 3        # a flowchart, for docs
```

The page has an index of the chapters, with their slices and scenarios
counted, and a page per chapter laid out as an event model: a column per
slice over three lanes (who may call it or the automation's processor; the
command or read model; the events), with arrows from a command to its events,
from an event to the views that read it, and from a view to the automation
that works its to-do list. Under it, each slice's modules, where its events
come from and its scenarios as given → when → then (`Datumo.Model.Diagram`).

[`notebooks/model.livemd`](https://github.com/ortegacmanuel/datumo/blob/main/notebooks/model.livemd) does the same in Livebook
against a running node, and reads its views through the model as an actor.

The pictures only show the model: it stays in code, the one source of truth.

### Checking the code against the model

```sh
mix datumo.verify          # every scenario, the slices without any, the architecture rules
mix datumo.verify --json   # the same, for CI and agents
mix datumo.ide             # all of it in the browser, live
```

`mix datumo.verify` (`Datumo.Verify`) runs every slice's scenarios in
memory, through the slice's production queries, lists the slices the model
says nothing checkable about yet, and runs the architecture rules
(`Datumo.Rules`); it fails when a scenario fails or a rule is broken. Comparing
with a modelling tool's board stays optional: that's the `:reference_model`
rule, which compares only when the app configures a reference (and `mix
datumo.validate`, which does only that).

`mix datumo.ide` is the IDE that ships with Datumo (`Datumo.IDE`): a tool to
view, verify and inspect the model, never to edit it. Each chapter is a
canvas you pan and zoom, laid out from the model: a column per slice over
Event Modeling's lanes (one per actor, a person's own after their role's
when the model names people (`Bo (Student)`, since 0.7.105), the
information flow, then the app's events), lane names pinned to the left edge, commands and events as cards with their fields (types from the
command's schema, `#` for an event's tags, `◆` for fields the server fills),
and portals to the chapters an event comes from. It opens on the
**overview** (since 0.7.104, `#o`, key `o`): the whole model on one page,
chapters in the model's order. Zoomed out, a card per chapter with every
event its steps tell, one after the other; zoomed in, each step (numbered
`3.2`, the chapter then the step) as Event Modeling draws it: screens in a
lane per actor, processors in the system's, commands and views in the
middle, events below, with the arrows between them. One link per chapter
pair counts the reads in one chapter of what the other tells; click it for
the list. A link pointing back (a read of a later chapter, only while
`pending: [left_only: …]` allows it) is red. Click a card or a step to open
its chapter. Select a node or a slice and
everything but it and its neighbours dims, and its card opens: modules, where
its events come from, its scenarios. The **Verify** lens colours each slice by
its scenarios and lists what fails and why; `⌘K` finds any chapter, slice,
command, event or view. It runs on `127.0.0.1` with a one-time token, without
starting the app; keep it open while you work: it recompiles and reloads when
the model or the verification change. With `--node app` (the app started
as `iex --sname app -S mix phx.server`) the **Live** lens shows the running
app on the same canvas: event counts, each automation's to-do list and the
rows it gave up on, the last events of a type; the **Inspect** lens reads
a view there now, with the arguments you give. Both only read
(`Datumo.Inspector`). The page is rendered in Elixir, with
one small script for the canvas (no framework, no build). It needs `:plug`
and `:bandit`.

## A new app

```
mix archive.install hex datumo_new
mix datumo.new library
cd library && mix setup && mix test
```

The skeleton and the infrastructure every Datumo app needs, and no slices:
the FACT store, an empty `model.ex`, an identity to start from, the
scenarios and the rules as tests, an empty events lock, CI, `AGENTS.md`
with Datumo's block, and Phoenix with `Datumo.Web` and `Datumo.MCP` mounted
(`--no-phoenix`, `--no-web`, `--no-mcp`, `--no-ci`, `--no-agents`). With Phoenix, `mix phx.new` writes Phoenix's files,
so its archive must be installed too. For an app that exists, `mix
igniter.install datumo` adds the same infrastructure.

## Generating a slice

Generators write everything about a slice that can be derived; what can't
(the bodies of its functions) is left to write, by hand or by an agent, and
nothing else:

```
mix datumo.gen.state_change "Lend book" --chapter "Lending" \
  --command "LendBook loan_id:string:generated book_id:string member_id:string" \
  --event "BookLent loan_id:string book_id:string:tag member_id:string:tag"

mix datumo.gen.state_view "Loans" --chapter "Lending" --reads BookLent

mix datumo.gen.automation "Remind loans" --chapter "Reminders" \
  --processor "Reminder" --todo "Loans" \
  --command "SendReminder loan_id:string" \
  --event "ReminderSent loan_id:string:tag sent_on:date"
```

A field's marks: `:tag` on an event's, `:generated` (the server fills it:
an id, an instant, who's calling) and `:optional` on a command's.

Each adds the slice to the model, fields and tags included, and writes its
files in `lib/<app>/slices/<slice>/`: the command, the events, the decider
(or the read model, or the processor) and the scenarios. Then:

1. **The spec.** `scenarios.ex` has the happy path, guessed from the fields
   and marked `draft: true`. A person makes it true, adds the failure cases
   and takes `draft: true` out.
2. **`mix datumo.leaves "Lend book"`** lists what's left: the functions that
   raise `Datumo.NotWritten`, and how each scenario runs.
3. **The leaves.** Only those functions, and helper modules in the slice's
   folder. Nothing calls a slice (slices meet through events), so whatever
   is written there stays there.
4. **`mix datumo.done "Lend book"`** passes when the scenarios pass (none a
   draft), no leaf is left, the code still has the generators' shape apart
   from the leaves, and the rules hold. With `--since <commit>` it also
   fails if anything outside the slice's folder changed, or the model, or
   the scenarios: those are a person's.

A slice that exists changes through generators too, so its shape stays the
model's:

```
mix datumo.gen.event "Lend book" "LoanRefused book_id:string:tag reason:string"
mix datumo.gen.fields LendBook due_on:date      # a frozen event refuses
mix datumo.gen.reads "Loans" LoanRefused        # and a new apply_event leaf
mix datumo.gen.scenario "Lend book" "A lent book can't be lent again"
mix datumo.deprecate "Lend book" --sunset 2027-03-01
mix datumo.retire "Reserve book" --because dropped
```

They edit the model and the slice's modules in place, keeping comments and
leaves, and change nothing when something doesn't hold. `retire` makes the
slice a tombstone, declares the events nothing else produces `retired`, and
deletes the slice's files but its events'.

`mix datumo.check` does the same for every slice, for CI. Slices whose
fields the model doesn't declare (written before the generators) are listed,
not checked. The generators never overwrite a file: a slice, an event type or
a file that exists stops them before anything is written.

## Ways in

Everything goes through the model: `MyApp.Model.execute(slice, params,
actor)` and `MyApp.Model.read(view, args, actor)` check the slice's
`access` against the actor (`use Datumo.Model, identity: MyApp.Identity`;
see `Datumo.Identity`) before anything is decided. The transports are thin
layers over those two calls, so a screen, a request and an agent are checked
the same way. A slice's `screen` changes none of this: every slice with
`access` is on all of them.

- **HTTP** — `Datumo.Web`: `POST /commands/<slug>`, `GET /views/<slug>`,
  the OpenAPI description at `/openapi.json`.
- **MCP** — `Datumo.MCP.Plug`: each command and each view a tool for an
  agent, over Streamable HTTP. An agent lists only the tools its actor may
  call.

```elixir
# in a Phoenix router
forward "/api", Datumo.Web, model: MyApp.Model
forward "/mcp", Datumo.MCP.Plug, model: MyApp.Model, require_actor: true
```

Both say who is calling with the identity module's `identify(conn)`; a
slice that declares no `access` is reachable from neither. Both take
`rate_limit: [per_minute: 120, anonymous_per_minute: 30]`: requests a minute
per actor, and per address for callers without one; over it, 429 with
`Retry-After` (`Datumo.RateLimit`, started by `Datumo.App`).

From a terminal, `datumo` is a client of those two (`mix escript.install hex
datumo`; it needs only Erlang):

```sh
export DATUMO_URL=https://example.com/api DATUMO_TOKEN=…
datumo list
datumo call borrow-book book_id=b1
datumo read my-loans
datumo mcp    # a local (stdio) MCP server, bridged to the app's /mcp
```

## The rules

One test file runs them all:

```elixir
defmodule MyApp.RulesTest do
  use Datumo.Rules.Test, app: :my_app
end
```

What doesn't comply yet goes in `config`, per rule, and the list only shrinks:
an entry that already complies breaks its rule until it's taken out.

```elixir
config :my_app, Datumo.Rules,
  domain: ~w(Catalogue),
  pending: [slice_contract: ~w(lend_book)],
  off: [:context_api]
```

The nine rules and their options are in `Datumo.Rules`. One of them,
`:frozen_events`, can't be pending or off: see the next section.

## Changing an event

A deployed event never changes. Its facts are in the store for good, and every
reader, decision and consistency check selects them by their type and tags.
So a different shape, different tags or a different meaning is a **new
event**, usually from a new slice. The old one stays: its facts are still
read, and readers that need them name both types. Nothing is rewritten and
nothing is upcast.

`mix datumo.freeze` records what's deployed in a lock file
(`priv/datumo/events.lock.json`, committed): each event's type, field names
and tags with their paths. The `:frozen_events` rule then fails on any change
to a frozen event, an added field included, and says the two ways out: undo
it, or add a new event and retire the old one in the model.

```elixir
# in the model, after the chapters
retired "PlotSurveyed", because: :fields   # or :tags, :meaning, :dropped
```

`:dropped` is for behaviour taken out with nothing in its place. The old type
stays known (views may still read it by name). Which event took
its place isn't in the model: show it on the board, where the new one is
designed.

```sh
mix datumo.freeze                     # freeze what's new (run it when you deploy)
mix datumo.freeze --check --against deployed.lock.json   # a deploy gate
mix datumo.freeze --report            # how often events were retired, and why
```

A deploy can gate on it: keep the lock of the commit that's running, compile
the new one, and run `mix datumo.freeze --check --against` that lock before
releasing; after a good deploy, `mix datumo.freeze` and commit the lock.

## Deprecating and retiring a slice

A slice's life is said in the model, with `status`:

```elixir
state_change "Declare area" do
  status :deprecated, since: ~D[2026-12-10], sunset: ~D[2027-03-01]
  command …                                  # everything as before
end

state_change "Survey plot" do
  status :retired, since: ~D[2026-11-01]
  event Slices.SurveyPlot.PlotSurveyed       # only what it produced
end

retired Slices.SurveyPlot.PlotSurveyed, because: :dropped
```

- **Deprecated** runs exactly as before, and says so everywhere it's seen:
  the `Deprecation` and `Sunset` headers on the web, `deprecated` in OpenAPI,
  the MCP tool's description, a log warning on the first call, the IDE, and
  `mix datumo.verify`, which warns once `sunset` has passed. Nothing fails.
- **Retired** leaves a tombstone: the slice's name, kind and the events it
  produced, nothing else. It isn't served (410 `retired_slice` on the web),
  its processor won't start (even started by hand), its scenarios don't run.
  Its name is reserved, its events stay readable, and their structs stay
  frozen: each one is still produced by a live slice or declared `retired`.
  The `:retired_slices` rule checks its folder keeps only those events.

`mix datumo.verify` also lists which live views still read each retired
event, and the views that read nothing else: information, not failures.
What replaced a slice isn't recorded: that's the board's to show.

A full app built this way:
[eventmodelers-elixir-fact-library](https://github.com/ortegacmanuel/eventmodelers-elixir-fact-library),
a lending library. It is built by the
[Elixir FACT build kit](https://github.com/ortegacmanuel/eventmodelers-elixir-fact-kit)
for [eventmodelers.ai](https://eventmodelers.ai).

## License

MIT
