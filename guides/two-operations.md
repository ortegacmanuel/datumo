# Two operations

An information system remembers what happened and tells people about it. However
large it gets, it does two things:

- **State change:** someone asks for something, and the system decides whether
  to record it.
- **State view:** someone asks a question, and the system answers from what it
  has recorded.

This page shows how little code those two need, then why Datumo has so much
around them. Each layer is there because something specific goes wrong without
it.

## The two, as functions

What the system remembers is a list of **events**, facts that are only ever
added: *course opened*, *student enrolled*, *student left*.

Both operations start the same way: pick the events that matter and apply them
one by one, to get the state you need.

```
state view:    events → apply, apply, apply → answer
state change:  events → apply, apply, apply → decide → new events, or a refusal
```

A view stops at the answer. A change goes one step further: it decides, and
appends one or more events, or none.

That is why a slice is so small. In Courses, "My courses" has one file of code,
`read_model.ex`, and "Enroll student" has one, `decider.ex`. Their functions:

| Function | In a view | In a change |
|---|---|---|
| `query` | which events matter | which events matter |
| `initial_state` | where the fold starts | where the fold starts |
| `apply_event` | what each event does to the state | what each event does to the state |
| the last step | `project`: shape the answer | `execute`: decide |

The command and the events have no file at all: they come from their lines in
`model.ex`.

### What about automations?

An automation isn't a third operation. It's a view and a change with nobody in
between: a to-do view lists what's pending, and for each row a command is
decided. The event it records takes the row off the list.

## The whole engine

This is enough to run an information system:

```elixir
defmodule TinyEngine do
  # What the system remembers: a list of events, oldest first.
  def start, do: Agent.start_link(fn -> [] end, name: __MODULE__)
  def all, do: Agent.get(__MODULE__, & &1)

  # State view: select, apply, project.
  def read(view, args) do
    state = view |> select(args) |> fold(view)
    if function_exported?(view, :project, 2), do: view.project(state, args), else: state
  end

  # State change: select, apply, decide, append.
  def change(decider, command) do
    state = decider |> select(command) |> fold(decider)

    with {:ok, events} <- decider.execute(command, state) do
      append(events)
      {:ok, events}
    end
  end

  def select(slice, input), do: Enum.filter(all(), &Datumo.Query.selects?(slice.query(input), &1))
  def fold(events, slice), do: Enum.reduce(events, slice.initial_state(), &slice.apply_event(&2, &1))
  def append(events), do: Agent.update(__MODULE__, &(&1 ++ Enum.map(events, fn e -> record(e) end)))

  def record(event) do
    %{type: type, data: data, tags: tags} = Datumo.Event.to_event(event)
    %{"event_type" => type, "event_tags" => tags, "event_data" => Jason.decode!(Jason.encode!(data))}
  end
end
```

It borrows two small helpers from Datumo, one to match an event against a query
and one to turn a struct into an event. It runs the real slices of Courses,
**without changing a line of them**. With one course of one seat:

```
ana enrolls      {:ok, [StudentEnrolled]}
dee enrolls      {:error, :course_full}
dee waits        {:ok, [StudentWaitlisted]}
ana leaves       {:ok, [StudentLeftCourse]}
seats to fill    [%{course_id: "c1", student_id: "dee"}]
the automation   {:ok, [StudentPromoted]}
dee's courses    [%{title: "Elixir 101", status: "enrolled"}]
```

So why isn't Datumo thirty lines long?

Because that engine is right only while one careful person uses it, on one
machine that never stops, in a system that never changes. Each layer removes one
of those conditions.

## The layers at a glance

| The question | The layer |
|---|---|
| **Can the record be trusted?** | |
| Is the input even valid? | Commands |
| What if two people decide at once? | The store and its append condition |
| What if the code changes but old events don't? | Frozen events |
| What if someone asks to be forgotten? | The personal store |
| **Can it be used, and act?** | |
| Who is asking, and may they? | The entry point and identity |
| How do people, programs and agents reach it? | Transports and pages |
| Who does the work nobody clicks? | Processors |
| **Does it still mean what we agreed?** | |
| What does the system do, in all? | The model |
| Does the code do what the model says? | Scenarios |
| Will it stay simple? | Rules |
| **Can a person find their way?** | |
| What happened after I acted, and what can I do now? | The loop |
| **Can we afford to build and run it?** | |
| Who writes the repetitive part? | Generators and the IDE |
| Must every app solve sign-in again? | Packs and capabilities |
| What if the machine dies? | Backup, restore and deploy |

## Can the record be trusted?

These layers come first, because events are never edited. A mistake in a page
can be fixed tomorrow. A wrong event stays in the record.

### Commands: is the input even valid?

Open a course on the tiny engine with the capacity `"lots"`:

```
{:ok, [%CourseOpened{title: "Ecto", capacity: "lots"}]}
```

Accepted, and now a fact. The decider did check `capacity < 1`, but in Elixir
any text sorts after any number, so the check passed.

`Datumo.Command` checks the shape before anything is decided: types, required
fields, closed lists. The same input gives `capacity: is invalid`. The decider
is then left with the question that is really its own: is this allowed, given
what has happened?

It also separates what the caller says from what the server fills: an id, the
time, who is calling.

### The store: what if two decide at once?

Two students take the last seat at the same moment. Both read one free seat,
both are told yes, both events are appended:

```
%{title: "OTP", capacity: 1, seated: 2}
```

No function was wrong. Each decided correctly on what it had read, and by the
time it wrote, that was out of date.

So an append carries a condition: *only if nothing my query matches was written
since I read*. If something was, Datumo reads and decides again. The same race
then gives one enrollment and one `:course_full`.

The condition is the decision's own query, so it covers exactly what the
decision looked at, whether that's one thing or several. This is called a
[Dynamic Consistency Boundary](https://dcb.events).

The store also keeps events when the machine stops, which a list in memory
doesn't. Datumo uses [FACT](https://hex.pm/packages/fact), events in files.
Slices never name it.

### Frozen events: what if the code changes?

Suppose an early version called the field `seats`, and a later one renamed it
`capacity`. The old events still say `seats`. Nothing crashes:

```
catalogue      %{title: "Nerves", capacity: nil, next_step: "Enroll student"}
enroll         {:error, :no_such_course}
```

The catalogue invites people into a course that enrollment says doesn't exist.

Code can be replaced, but recorded facts can't. `mix datumo.freeze` records the
shape of every deployed event, and a build that changes one fails. A new fact
gets a new event type, and the old one stays readable.

### The personal store: what if someone asks to be forgotten?

A record that never forgets conflicts with a person's right to be forgotten.
Deleting or rewriting events would break the promise everything else rests on.

So fields the model marks as personal never enter the events. They live in a
separate vault, and the event holds a reference. Erasing a person empties their
entries in the vault: what happened stays, and who it was is gone.

## Can it be used, and act?

### The entry point: who is asking?

On the tiny engine, anyone can read Dee's courses by passing Dee's id, or enroll
her in another one. It has no notion of a caller.

Everything in Datumo goes through `Model.execute/3` and `Model.read/3`, with an
actor. The model says who may call each slice, and the app's identity module
says whether this actor is one of them. Without an actor, "My courses" answers
`{:error, :forbidden}`. Signed in, it shows your own courses, whatever id you
send.

Each event also records who caused it.

### Transports and pages: how is it reached?

People use pages, programs use HTTP, agents use MCP, and operators use a
terminal. If each had its own code, each would have its own rules, and they
would drift apart.

In Datumo they are all thin layers over the same two calls. A new way in adds no
new way to break a rule, and an agent is refused for the same reasons as a
person.

### Processors: who does the work nobody clicks?

Ana leaves, and "Seats to fill" shows a row for Dee. On the tiny engine it
stays there until somebody runs the automation by hand.

`Datumo.Processor` wakes when a relevant event arrives, and looks again on a
timer in case it missed one. It works each row, waits longer after each failure,
and sets aside a row that keeps failing. It's also the one place for effects on
the outside world, such as sending an email. Deciders stay pure.

What is pending is never stored separately: it's a view. After a restart, the
list is simply read again.

## Does it still mean what we agreed?

The layers so far protect a running system. These protect its meaning, which is
what usually goes first as a system grows.

### The model: what does the system do, in all?

Small slices have a cost: no single one tells you what the system does.

`model.ex` does. It's the story in order, with every command, event, view, actor
and example value. It isn't documentation beside the code: commands, events,
routes, tools and diagrams come from it. If a view reads an event nobody
produces, it doesn't compile.

### Scenarios: does the code do what the model says?

*Given these events, when this command, then these events or this refusal.*

Because a decision is events in and events out, a scenario is simply that,
written down. A person can write it before the code exists, and it then runs as
the test, through the slice's real query. A query that forgets an event type
fails here instead of failing silently in production.

### Rules: will it stay simple?

Nothing in the tiny engine stops a decider from calling a service, or one slice
from using another's code. Each shortcut is reasonable on its own. After enough
of them, no slice can be understood or replaced alone.

`Datumo.Rules` checks, as part of the tests, that slices stay isolated, that
decider and read model files hold only the contract's functions, and that no
database appears. It's what lets a slice be *replaced* instead of patched.

It also follows what each decider and view calls, through the app's own modules,
and reports one that reads the clock, makes an id, or calls a service. This one is
a warning for now; an app makes it an error with `strict: [:pure_slices]`.

## Can a person find their way?

### The loop: what happened, and what now?

The operations answer a call and stop. A person needs more: to see that their
action worked, and to know what they can do next.

The model already holds the answer. A change names the events it produces, and a
view names the events it reads, so Datumo knows which views show the result of
an action. It lands people there, and warns when an action's result can't be
seen anywhere.

It can also try an action without recording anything. So it can say what someone
can do now, and why not: "The course is full: join its waitlist."

## Can we afford to build and run it?

These layers don't change what the system is. They change what it costs.

- **Generators and the IDE.** Most of a slice follows from its line in the
  model, so a generator writes it. What's left are the *leaves*: the function
  bodies that need thought. A person or an agent writes them, and
  `mix datumo.done` says when they're finished. The IDE shows the model and
  checks it, and never edits it.
- **Packs.** Sign-in and erasure are needed in many apps and are easy to get
  wrong. A pack brings them in as ordinary slices and events, with one line.
- **Capabilities.** Sending mail or storing files differs between development
  and production. A capability keeps that choice out of the model.
- **Operations.** The events are the system, so losing them is losing
  everything. Backup, restore, a restore drill, a health check and a deploy
  recipe come with Datumo.

## What the layers may not do

The tiny engine runs the same slice files that Datumo runs in production. That
is the design: **the layers go around the slice, never inside it.**

A read model may add a few optional functions for the entry point, such as
`scope`, which limits a view to its caller's rows. The fold and the decision
know nothing about stores, users, HTTP or agents.

So a new layer has to pass three questions:

1. **What goes wrong without it?** If nobody can show the failure, it isn't
   needed yet.
2. **Does it add a third operation?** If so, it's wrong. Whatever is new should
   come down to a change, a view, or the two together.
3. **Do slices have to know about it?** If so, it's in the wrong place.

## What this costs

- **Views are worked out on every read.** No tables to keep in step, but more
  events mean more work per read.
- **A decision about something brand new scans the whole record** to be sure
  nothing relevant was written. That was measured at about 1.1 seconds with
  37,000 events. The cure is known, and described in `Datumo.Decide`.
- **There are layers to learn.** You can begin with two: the model and the
  slice. You meet the others when their question comes up.

## In one sentence

> An information system is two operations over a list of facts. Everything else
> in Datumo keeps those facts true, keeps their meaning clear, and puts them
> within reach.
