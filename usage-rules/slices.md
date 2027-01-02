# Datumo slices

A slice is one step of the event model. It lives in
`lib/<app>/slices/<slice>/`, its modules under `<App>.Slices.<Slice>`. The
generators write every file. You write the leaves: the bodies that raise
`Datumo.NotWritten`.

## Events as a leaf sees them

`apply_event/2` gets the event as the store returns it, a map with string
keys:

```elixir
%{
  "event_type" => "BookLent",
  "event_tags" => ["book:b1"],
  "event_data" => %{"loan_id" => "l1", "book_id" => "b1", "due_on" => "2026-01-15"}
}
```

`"event_data"` is decoded JSON: its keys are strings, and a date or an instant
is a string. Match on `"event_type"`; keep the generated catch-all clause
(`def apply_event(state, _event), do: state`).

A tag is `"<name>:<value>"`. A field `book_id` tagged in the event gives
`"book:<value>"`: the `_id` suffix goes.

## Queries

`query/1` says which events to read: by type, and narrowed by tags. An event
matches when it has one of the types and every tag.

```elixir
def query(%LendBook{book_id: book_id}) do
  Datumo.Query.types(["BookAdded", "BookLent", "BookReturned"])
  |> Datumo.Query.tags(["book:#{book_id}"])
end
```

A decision over two things (a course's seats and a student's courses) reads
both in one query: a list of items, `join/1`, matches an event that matches
any item. The write is guarded by the same query.

```elixir
import Datumo.Query

def query(%EnrollStudent{course_id: course, student_id: student}) do
  join([
    types(["CourseOpened", "StudentEnrolled"]) |> tags(["course:#{course}"]),
    types(["StudentEnrolled"]) |> tags(["student:#{student}"])
  ])
end
```

A joined query's events don't say which item they matched: fold by the
entity's id (open loans by `loan_id`), then pick what the command names in
`execute/2`.

```elixir
def apply_event(state, %{"event_type" => "BookLent", "event_data" => data}),
  do: put_in(state.open_loans[data["loan_id"]], %{book_id: data["book_id"], member_id: data["member_id"]})
```

A decider or a view reads other slices' events too: add an `apply_event/2`
clause for each event its query reads, before the catch-all.

`next_query/1` (optional) is what else to read once the state is folded: the
lot's plots can't be named before the lot is read. It returns the follow-up
queries the state implies, or `nil`.

## State change: a command, a decision, events

Files: the command (`<command>.ex`), its events (`<event>.ex`), `decider.ex`,
`scenarios.ex`.

In `model.ex` the step writes its lines with example values (since 0.7.92):
the values are the fields and their types, markers say the rest
(`generated(v, :id | :now | actor: :f)`, `optional(v)`, `tag(v)`,
`personal(v, …)`, `derived(v)`, `typed(v, type)`). Write one continuous
story: a step's given is every event line above it, and `mix test` checks
that the decider turns the command line into exactly the event lines. An
event field named like a command field carries its value unless `derived`.
Retell a step later with `repeats "…", as: "…" do command …; event … end`
(values only, every field).

The decider (`use Datumo.StateChange`):

- `query(command)`: the events this decision reads.
- `initial_state()`, `apply_event(state, event)`: fold them into the state the
  decision needs, no more.
- `execute(command, state)`: the decision. `{:ok, [%Event{}, ...]}` with the
  slice's event structs, or `{:error, reason}` with an atom the scenarios
  name (`{:error, :book_already_lent}`).
- `append_condition(command)` (optional): which concurrent events invalidate
  the decision. It defaults to `query/1`, which is the safe value.

The decision is made again if another append changed what it read: write it
as a pure function of the command and the state.

The command and its events are derived from their lines in `model.ex`
(since 0.7.95): `command LendBook, loan_id: generated("l1", :id), book_id:
"b1"`. Every field is required unless its value is `optional(v)`;
`one_of(v, [...])` closes a field to a list. `generated(v, :id)`, `(v,
:now)` and `(v, actor: :user)` fill a field on the server, before the
decision; a value only the app knows is `generated(v)`, and the slice's
`Input` module makes it:

```elixir
defmodule Library.Slices.LendBook.Input do
  def generated(:due_on, _actor), do: Date.utc_today() |> Date.add(14)
end
```

`validates_input Input` before the command line runs the slice's
`Input.validate(changeset)` on every command, for a check a line can't say.
Both are leaves. A command the app took into a file (`own(Name)` on its
line, `mix datumo.eject`) is a `use Datumo.Command` module: an
`embedded_schema`, and two leaves may exist on it:

- `generated(actor)`: when the model says the command has `generated:`
  fields, the server fills them (ids, instants, who's calling) with this
  function. This is where an id or the time is made, never in the decider.
  Which fields they are is the model's (`generated:` on the command), not the
  leaf's.

  ```elixir
  def generated(actor),
    do: %{loan_id: Ecto.UUID.generate(), member_id: actor.user,
          lent_at: DateTime.utc_now() |> DateTime.to_iso8601()}
  ```

- `changeset(params, generated)`: an override for validations the board
  states (a closed list, a format). Keep `super/2`:

  ```elixir
  def changeset(params, generated),
    do: super(params, generated) |> validate_inclusion(:unit, ~w(kg t))
  ```

## State view: events folded into what a screen shows

Files: `read_model.ex`, `scenarios.ex`. No table: the view is computed on
every read.

In `model.ex` each step of the view shows its rows (since 0.7.94):
`reads [...]` (what this step reads: at the owning step everything up to
there, at a repeat what's new since the view's previous step), then
`read_model Mod, args: [...], rows: [[field: value, ...]]` (`row:` for one
record). The view's read set is the union of its steps' reads: list every
type `query/1` selects at the step where its rows first show it, never a
type produced below the step. Mark row fields the view computes with
`derived(v)`, renamed event fields with `from(v, "Event.field")`, the next
step with `step("…")`, on the view's first line that shows a row. The story
test checks the rows exactly, in order.

The read model (`use Datumo.StateView`):

- `query(args)` (optional): the events to read, from the read's arguments.
  The default reads the view's `reads`, the union of its steps'; write it
  to narrow by tags.
- `initial_state()`, `apply_event(state, event)`: the fold, one clause per
  event the view reads.
- `project(state, args)` (optional): what the caller gets. Without it, the
  state is the view.

A list view (a catalogue, a member's loans) keeps its state as a list of row
maps: `initial_state` is `[]`, a row is added on its first event and changed
by id on later ones, through a helper module in the slice's folder
(`Books.update(state, book_id, fun)`).

An argument the events' tags can't narrow by (a date, as in "overdue on
`today`") isn't in `query/1`: fold every row, then filter in `project/2`.

```elixir
def generated(_actor), do: %{today: Date.utc_today()}

def project(state, %{today: today}),
  do: Enum.filter(state, &(Date.compare(Date.from_iso8601!(&1.due_on), today) == :lt))
```

The view never reads the clock itself. `generated(actor)` (optional) is what
the server fills, as a command's: merged over the caller's arguments, which
are then a map, and the caller can't send it. A scenario gives it:
`read %{today: ~D[2026-12-12]}`.

A **served** view (one with `access`) is read over HTTP and MCP with the
request's params: a map of strings (`%{"member_id" => "m1"}`), or `nil`
without any. Its scenarios read it with what `project/2` takes (`read "m1"`,
`read ~D[2026-12-12]`), so when that isn't the params, write `args/1` to turn
them into it, with a clause for no params:

```elixir
def args(%{"member_id" => member_id}), do: member_id
def args(_params), do: nil
```

Without it the scenarios pass and the endpoint answers wrongly;
`mix datumo.done` and `mix datumo.check` refuse it. A to-do view an
automation works isn't served: its argument is `todo_args/0`'s.
- `scope(actor)` (optional): the arguments the caller's identity imposes
  (only their own rows).
- `visible?(view, actor)` (optional): for a view of one record read by id,
  whether this actor may see it.
- `args(params)` (optional): a request's query params (string keys and
  values) as the view's arguments; needed when its scenarios read it with
  anything else (above). The IDE's inspector reads `k=v` the same way.

## Automation: a to-do view worked by a processor

Files: `processor.ex`, the command and events, `decider.ex`, `scenarios.ex`.
The to-do view is another slice: a state view whose rows are the work left.

In `model.ex` the automation's step says the to-do row it works, `todo
"View", row: [field: value, ...]`, then its command and event lines with
values; repeat the to-do view right after it with the worked row gone
(`rows: []`), which proves the processor won't redo it.

The processor (`use Datumo.Processor`):

- `work(row)`: one row of the to-do view in, the command out
  (`{:ok, %Command{}}` or `{:error, reason}`). Effects (an email, a call to
  another system) happen here, before the command. Datumo decides the command
  with the slice's decider and writes the events.
- `todo_args()` (optional): the to-do view's arguments, read on every pass.
- `key(row)` (optional): what tells two rows apart.
- `pass()` and `work(row, pass)` (optional), instead of `work/1`: a costly
  input every row of a pass shares.

A row stays in the to-do view until an event takes it out: that event is the
one the decider writes. A failure the business must see is a fact too: an
event the decider writes, not an error.

## Access

A state change or a view is served by the transports (`Datumo.Web`,
`Datumo.MCP`, the CLI) only when the model gives it `access <role>`. The app's
identity module decides who holds a role (`allowed?/2`). An automation acts as
`:system`. Access is in the model: change it with a person, not in a leaf.
