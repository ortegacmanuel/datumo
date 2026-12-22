# What a person can do now

*Experimental, since Datumo 0.7.79 and datumo_live 0.1.23. Off unless the
app turns it on.*

A screen that offers a button the decider would refuse sends the person
into a form only to read "You aren't in this course." Datumo can tell before
they click: it runs the slice's decider on what the store holds now,
**without writing anything**, and the screen keeps only what would work.

Nothing new appears on the screen. What's there is filtered: the home's
buttons, and each list row's links. A page that lists "what you can do now"
as a section of its own is not part of it (an idea for later).

## The rule: a dry run

`Model.try/3` runs one state change the way a real call does (access, the
command, the decider's fold) and stops before the append:

    Courses.Model.try("Enroll student", %{course_id: "c1"}, student)
    #=> :available | :nothing_to_do | {:refused, :course_full} | :unknown

  * `:available`: the decider would write events;
  * `:nothing_to_do`: it would accept and write nothing;
  * `{:refused, reason}`: it refuses;
  * `:unknown`: it can't tell yet. Fields the person hasn't filled in are
    empty, and a refusal then may only be about them (the real run, with the
    form filled, decides); a decider that raises is unknown too, and logged.

`Model.available/2` tries every state change the actor may call, or `only:`
some, in `model.ex` order, each as `%{title:, status:, reason:, says:}`
(`says`: the model's sentence for the reason, from the slice's refusals or
the vocabulary's `message`). `values:` fills the commands' fields: a row's
values, to ask about that row. `Datumo.Available` has the details.

It is advice. What only the real run checks (uniqueness, a race with
another person) can still refuse, and the screen shows that refusal as
always.

## The switch

The functions always work; whether a screen uses them is the app's choice,
in its config:

```elixir
config :courses, Datumo.Available,
  enabled: true,        # default false: every screen exactly as without it
  actors: :all,         # or a list, [:student]: only actors the identity says are one
  show_refused: false,  # true: a refused home button stays, greyed, with why
  row_cap: 20           # the most rows of a list that are tried
```

It's read each time a screen asks, so changing it in a running node
(`Application.put_env(:courses, Datumo.Available, enabled: false)` in a
remote console) takes effect at the next page load, until the next restart.
The server below starts with the app only when `enabled` is true at boot.

## Where it shows

With the switch on for the actor:

| Where | What changes |
|---|---|
| A home (`Datumo.Live.Home`): its buttons | Each is tried. Refused and nothing-to-do ones go; available and unknown stay. With `show_refused`, the refused ones are in `@datumo.refused`, each with `says`, and the generated home shows them greyed out with the sentence as a tooltip. Kept up to date while the page is open. |
| A list's rows (`Datumo.Live.Page`: a view's page and a home's sections) | Each of the first `row_cap` rows tries the actions it links to, with what the row fills their form with. A row doesn't offer what would be refused or do nothing there. Tried again when the view changes. |
| HTTP and MCP | The answer to a command has `available`: the actor's home actions, each with its status (`slug`, `status`, `reason`, `says`). |

In Courses, a student at the limit of three courses sees the catalogue's
other courses with no "Enroll student" link, and the courses they're in with
only "Leave course"; leaving one brings the links back without a reload.

Existing templates need no change: rows already ask
`Datumo.Live.offered?/2`, which now also says no for a row whose dry run
refused. Only the greyed buttons need the span the generated home has
(`mix datumo.live.gen.page --home` writes it since datumo_live 0.1.23; an older home can copy it).

## Kept up to date

With the switch on, `Datumo.App` runs one `Datumo.Available.Server` per
actor someone is watching (`Model.watch_available/2`; a home does it when it
connects):

  * it works the list out (the actor's home actions, `Datumo.Available.home_actions/2`)
    and remembers which event types its dry runs read;
  * it subscribes to those types only, waits 50 ms after an event so a burst
    gives one recompute, and tells its watchers only when the list changed;
  * two tabs of the same person share one server; it stops 30 s after its
    last watcher goes. One node only.

Each recompute emits `[:datumo, :available, :recompute]` (`:telemetry`),
with `duration`, `actions` and `folds`, and the model and types as metadata.
To watch it in a remote console:

```elixir
me = self()
:telemetry.attach("peek", [:datumo, :available, :recompute],
  fn _, m, md, _ -> send(me, {m.duration, m.actions, m.folds, md.types}) end, nil)
flush()
:telemetry.detach("peek")
```

## What it costs

Each action tried is one fold of its decider: the same read a real call
does. Two actions with the same decider and query share one fold. A row
multiplies it: 20 rows with 2 actions are up to 40 folds.

Measured on a store the size of a production app with 2,400 events and 80
types: an actor's home actions (17–18) in 24–45 ms; every action an actor
may call (54–63) in 110–135 ms. A decider that reads a large shared stream
for every call (a requirements book, say) dominates: read it once and pass
it in when that starts to show.

## What it doesn't do (yet)

  * **Unknown stays.** An action whose form the person hasn't filled is
    offered even if the decider would refuse it whatever they type. Filling
    the empty fields from the slice's scenarios would tell them apart (an
    idea for later).
  * **Rows follow the view, not every event.** A row is tried again when its
    view changes; an event that only a decider reads doesn't refresh the
    rows until the next change or reload.
  * **No list of its own.** The filter is all there is; a section listing
    what the person can do now is an idea for later.
  * **One node.** The servers are local to the node.

## Reference

  * `Model.try/3`, `Model.available/2`, `Model.watch_available/2` (generated
    on the model); `Datumo.Entry.try/7`, `Datumo.Available`,
    `Datumo.Available.Server`.
  * `Datumo.Live.Home` ("Available now"), `Datumo.Live.try_rows/4`,
    `Datumo.Live.offered?/2` (datumo_live).
  * The transports' `next` and `available`: `Datumo.Transport.loop/5`.
