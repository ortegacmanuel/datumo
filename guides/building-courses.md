# Building Courses

A small domain, built from an empty app to a running one, the Datumo way
([the doctrine](the-datumo-way.md)). Students enroll in courses. A course has
a number of seats; a student takes at most three courses; a full course has a
waitlist, and when a seat frees up the first student waiting takes it.

Six slices, in two chapters:

| chapter | slice | kind |
|---|---|---|
| Enrollment | Open course | state change |
| Enrollment | Enroll student | state change: one rule over the course *and* the student |
| Enrollment | Leave course | state change |
| Waitlist | Join waitlist | state change |
| Waitlist | Seats to fill | state view: the automation's to-do list |
| Waitlist | Promote from waitlist | automation |

Each step below is a commit; the app's history reads the same way.

## 1. A new app

    mix archive.install hex datumo_new
    mix datumo.new courses
    cd courses
    mix setup
    mix test

`mix datumo.new` makes a Phoenix app with Datumo in it (`--no-phoenix` for
none): the FACT store in the supervision tree, an empty model in
`lib/courses/model.ex`, an identity module (`Courses.Identity`: who's
calling), the scenario and architecture tests, the HTTP and MCP routes, CI,
and Datumo's block in `AGENTS.md`. `mix test` is green on an empty model.

## 2. The first two slices, generated

    mix datumo.gen.state_change "Open course" --chapter "Enrollment" \
      --command "OpenCourse course_id:string:generated title:string capacity:integer" \
      --event "CourseOpened course_id:string:tag title:string capacity:integer" \
      --access admin

    mix datumo.gen.state_change "Enroll student" --chapter "Enrollment" \
      --command "EnrollStudent course_id:string student_id:string" \
      --event "StudentEnrolled course_id:string:tag student_id:string:tag" \
      --access student

A field is `name:type`, then marks: `:tag` on an event's field makes it a tag
(`course_id` → `course:<id>`), the key events are found by; `:generated` on a
command's field is one the server fills. `--access` says who may call the
slice. Each call adds the slice to the model, its lines with example
values to make the story with (section 8b):

```elixir
chapter "Enrollment" do
  state_change "Open course" do
    command OpenCourse,
      course_id: generated("course_id-1"),
      title: "title-1",
      capacity: 1

    event CourseOpened, course_id: tag("course_id-1"), title: "title-1", capacity: 1
    access :admin
  end
  # …
end
```

and writes the slice's folder: the decider with its leaves stubbed, and an
`Input` module when the command has a field the server fills. No file holds
the command or the event: the model derives them from their lines, named by
the slice (`Courses.Slices.OpenCourse.OpenCourse`). `mix datumo.inspect
"Open course"` prints them; `mix datumo.eject "Open course" OpenCourse`
takes one into a file, its line then `command own(OpenCourse), …`, for what
a line can't say. The model doesn't name the decider or the scenarios
either: they're the slice's by its title, `Slices.OpenCourse.Decider` and
`Slices.OpenCourse.Scenarios`. A line `decider …` or `scenarios …` names
another module when one is needed.

## 3. The spec: scenarios

The scenarios say what each slice does, before any of it is written. Given
events, decide a command, expect events or a refusal:

```elixir
defmodule Courses.Slices.EnrollStudent.Scenarios do
  use Datumo.Model.Scenarios, slice: "Enroll student"

  alias Courses.Slices.EnrollStudent.{EnrollStudent, StudentEnrolled}
  alias Courses.Slices.OpenCourse.CourseOpened

  scenario "A student takes a free seat" do
    given [%CourseOpened{course_id: "c1", title: "Elixir 101", capacity: 2}]
    decide %EnrollStudent{course_id: "c1", student_id: "ana"}
    expect {:ok, [%StudentEnrolled{course_id: "c1", student_id: "ana"}]}
  end

  scenario "A full course takes no one else" do
    given [
      %CourseOpened{course_id: "c1", title: "Elixir 101", capacity: 1},
      %StudentEnrolled{course_id: "c1", student_id: "bo"}
    ]

    decide %EnrollStudent{course_id: "c1", student_id: "ana"}
    expect {:error, :course_full}
  end

  scenario "A student takes at most three courses" do
    given [
      %CourseOpened{course_id: "c1", title: "Elixir 101", capacity: 2},
      %StudentEnrolled{course_id: "c2", student_id: "ana"},
      %StudentEnrolled{course_id: "c3", student_id: "ana"},
      %StudentEnrolled{course_id: "c4", student_id: "ana"}
    ]

    decide %EnrollStudent{course_id: "c1", student_id: "ana"}
    expect {:error, :too_many_courses}
  end
end
```

Plus "There's no such course" and "A student enrolls in a course once".
Commit the scenarios with the generated code: that commit is the slice's
spec. The happy path needs none: the story on the lines tells it (section
8b), and `mix datumo.scenarios.covered` lists a scenario that only says it
again. `mix datumo.leaves "Enroll student"` now lists
four functions to write and five scenarios failing.

## 4. The leaves

The leaves are the only code left. Open course first: what the server fills,
and the decision. The course's id is a new UUID, and its line says so:
`course_id: generated("c1", :id)`. The derived command fills it, and the
generated `Input` module goes. A value only the app knows stays a leaf:
`Input.generated/2`.

```elixir
# lib/courses/slices/open_course/decider.ex
def query(%OpenCourse{course_id: id}),
  do: Datumo.Query.types(["CourseOpened"]) |> Datumo.Query.tags(["course:#{id}"])

def initial_state, do: :none

def apply_event(_state, %{"event_type" => "CourseOpened"}), do: :opened
def apply_event(state, _event), do: state

def execute(%OpenCourse{capacity: capacity}, _state) when capacity < 1, do: {:error, :no_seats}

def execute(%OpenCourse{} = c, _state),
  do: {:ok, [%CourseOpened{course_id: c.course_id, title: c.title, capacity: c.capacity}]}
```

The id is made before the decision: the decider stays a
function of its inputs, and the scenario passes the id in.

    mix datumo.done "Open course" --since <the spec's commit>

`done` runs the slice's scenarios, checks no leaf is left, that the code has
the generators' shape, and that only the slice's folder changed since the
spec. One slice's leaves per commit.

## 5. One decision over two things

Enrolling depends on the course (is there a seat? is the student already in?)
and on the student (how many courses do they take?). No aggregate holds both.
The decider reads both, in one query:

```elixir
import Datumo.Query

@limit 3

def query(%EnrollStudent{course_id: course, student_id: student}) do
  join([
    types(["CourseOpened", "StudentEnrolled"]) |> tags(["course:#{course}"]),
    types(["StudentEnrolled"]) |> tags(["student:#{student}"])
  ])
end

def initial_state, do: %{capacity: nil, seats: MapSet.new()}

def apply_event(state, %{"event_type" => "CourseOpened", "event_data" => d}),
  do: %{state | capacity: d["capacity"]}

def apply_event(state, %{"event_type" => "StudentEnrolled", "event_data" => d}),
  do: %{state | seats: MapSet.put(state.seats, {d["course_id"], d["student_id"]})}

def apply_event(state, _event), do: state

def execute(%EnrollStudent{course_id: course, student_id: student}, state) do
  seated = Enum.count(state.seats, fn {c, _} -> c == course end)
  taking = Enum.count(state.seats, fn {_, s} -> s == student end)

  cond do
    state.capacity == nil -> {:error, :no_such_course}
    MapSet.member?(state.seats, {course, student}) -> {:error, :already_enrolled}
    seated >= state.capacity -> {:error, :course_full}
    taking >= @limit -> {:error, :too_many_courses}
    true -> {:ok, [%StudentEnrolled{course_id: course, student_id: student}]}
  end
end
```

`join/1` is a composite query: an event matches if it matches either part.
The write is guarded by the same query: if anything it matches is written
between the read and the write (another student taking the last seat, the
same student enrolling elsewhere), Datumo reads again and decides again.
That's a [Dynamic Consistency Boundary](https://dcb.events).

Events come to `apply_event/2` as the store keeps them: string keys, JSON
values (`d["capacity"]`).

## 6. Leaving, and a waitlist

Four more slices, generated the same way:

    mix datumo.gen.state_change "Leave course" --chapter "Enrollment" \
      --command "LeaveCourse course_id:string student_id:string" \
      --event "StudentLeftCourse course_id:string:tag student_id:string:tag" \
      --access student

    mix datumo.gen.state_change "Join waitlist" --chapter "Waitlist" \
      --command "JoinWaitlist course_id:string student_id:string" \
      --event "StudentWaitlisted course_id:string:tag student_id:string:tag" \
      --access student

    mix datumo.gen.state_view "Seats to fill" --chapter "Waitlist" \
      --reads CourseOpened,StudentEnrolled,StudentLeftCourse,StudentWaitlisted

    mix datumo.gen.automation "Promote from waitlist" --chapter "Waitlist" \
      --processor "Waitlist promoter" --todo "Seats to fill" \
      --command "PromoteStudent course_id:string student_id:string" \
      --event "StudentPromoted course_id:string:tag student_id:string:tag"

    mix datumo.gen.reads "Seats to fill" StudentPromoted

The automation needs its to-do view, and the view reads what the automation
produces: the view comes first, and `gen.reads` gives it the automation's
event once that exists.

New facts change old rules. A seat a student left is free again, and a
promoted student holds one; so Enroll student gets two more scenarios, and
its decider reads `StudentLeftCourse` and `StudentPromoted` too. That's a
leaf change in Enroll student's own folder, in its own commit.

## 7. A view: seats to fill

A view folds events into what its reader needs. This one's reader is the
automation: one row per course with a free seat and someone waiting.

```elixir
use Datumo.StateView

def initial_state, do: %{}

def apply_event(state, %{"event_type" => "CourseOpened", "event_data" => d}),
  do: Map.put(state, d["course_id"], %{capacity: d["capacity"], seated: 0, waiting: []})

def apply_event(state, %{"event_type" => "StudentWaitlisted", "event_data" => d}),
  do: update(state, d, &%{&1 | waiting: &1.waiting ++ [d["student_id"]]})

# … one clause per event it reads

def project(state, _args) do
  for {course, %{waiting: [first | _]} = c} <- Enum.sort(state),
      c.seated < c.capacity,
      do: %{course_id: course, student_id: first}
end
```

`use Datumo.StateView` gives it `query/1`: the events its steps read, as
the model says (section 8b); a view that reads otherwise writes its own.
Its scenarios read it after the events: `read nil`, then `expect` what it
returns. `update/3` is a helper: `read_model.ex` holds only the view's
contract, so a helper goes in a module of its own in the slice's folder
(`Courses.Slices.SeatsToFill.Courses`).

## 8. An automation

The processor turns one row into a command:

```elixir
def work(%{course_id: course, student_id: student}),
  do: {:ok, %PromoteStudent{course_id: course, student_id: student}}
```

Datumo runs it: when an event the to-do view reads is appended, and on a slow
sweep. The command goes through the slice's decider like any other; the
`StudentPromoted` it writes takes the row out of the view. The decider checks
the seat again: the row was read a moment ago, and a student may have
enrolled since.

```elixir
scenario "A seat taken meanwhile isn't free any more" do
  given [
    %CourseOpened{course_id: "c1", title: "Elixir 101", capacity: 1},
    %StudentWaitlisted{course_id: "c1", student_id: "ana"},
    %StudentEnrolled{course_id: "c1", student_id: "cy"}
  ]

  decide %PromoteStudent{course_id: "c1", student_id: "ana"}
  expect {:error, :course_full}
end
```

`mix test` runs every scenario of the model; `mix datumo.check` says every
slice is as the generators and the model say.

## 8b. The story: example values on the lines

The generators wrote each line with placeholder values. The board says
more: a sticky note with real ones. Write them on the lines; the shape
comes from them:

```elixir
state_change "Open course" do
  command OpenCourse,
    course_id: generated("c1", :id),
    title: "Elixir 101",
    capacity: 2

  event CourseOpened,
    course_id: tag("c1"),
    title: "Elixir 101",
    capacity: 2

  access :admin
end
```

`2` makes `capacity` an integer, `"Elixir 101"` a string; `generated(v,
:id)` says the server makes the id, `tag(v)` that the field is a tag. The
lines, top to bottom, are one story: Elixir 101 opens with two seats, ana
enrolls and leaves. A step's given is every event line above it, so nobody
writes it, and `mix test` checks each step: given the events above, the
decider turns the command line into exactly the event lines.

A step can be told again later, with other values:

```elixir
repeats "Enroll student", as: "Bo enrolls" do
  command EnrollStudent, course_id: "c1", student_id: "bo"
  event StudentEnrolled, course_id: "c1", student_id: "bo"
end
```

Views show their rows at their place in the story, and say what they read
there. Courses tells the catalogue right after the course opens, before
anyone enrolls: what the person sees once they've acted.

```elixir
state_change "Open course" do
  # …
end

state_view "Course catalogue" do
  reads Slices.OpenCourse.CourseOpened

  read_model Slices.CourseCatalogue.ReadModel,
    rows: [[course_id: "c1", title: "Elixir 101", capacity: 2,
            seated: derived(0), next_step: step("Enroll student")]]
end

state_change "Enroll student" do
  # …
end
```

`derived(0)` says the view counts the seats; `step(…)` that the field is
the row's next step. `mix test` reads the events above with the read
model's own queries and checks it shows exactly these rows. A view shows
again later in a repeat, reading what's new since:

```elixir
repeats "Course catalogue", as: "Elixir 101 is full" do
  reads [Slices.EnrollStudent.StudentEnrolled, Slices.LeaveCourse.StudentLeftCourse]

  read_model Slices.CourseCatalogue.ReadModel,
    rows: [[course_id: "c1", title: "Elixir 101", capacity: 2,
            seated: 2, next_step: "Join waitlist"]]
end
```

The view's `reads` is the union of its steps', what the automation wakes on.
The automation says the row it works:

```elixir
automation "Promote from waitlist" do
  processor Slices.PromoteFromWaitlist.Processor, name: "Waitlist promoter"
  todo "Seats to fill", row: [course_id: "c1", student_id: "dee"]
  command PromoteStudent, course_id: "c1", student_id: "dee"
  event StudentPromoted, course_id: tag("c1"), student_id: tag("dee")
end
```

Courses tells it whole: ana enrolls and sees her courses, leaves and sees
them empty; bo and cy fill the seats and the catalogue shows it full, dee joins the waitlist,
bo leaves, the automation gives dee the seat, and every view shows each
change. `strict: [:stories, :carry, :left_only, :reads_once, :view_reads]`
keeps it so: every step tells its part; values carry from command to
event to row unless `derived`; a step reads only what happened above it,
and only what's new; and what the steps read is what the code reads.

### Order: one rule, the rest is style

One rule of order is checked: **a view reads only what's told to its
left** (above it in `model.ex`). `:left_only` is an error since 0.7.97. A
state change needs no such check: its given is the events above it, by
construction.

The rest is how the story reads, not a rule. Datumo's convention, which
the generators follow when told where:

- After a state change, tell the view the person sees next: its result.
  Other views only when they show something new.
- A view's own block sits where it first shows; later showings are
  repeats.
- Two state changes in a row are fine (a person acts twice, an automation
  reacts).

`--after "Step"` or `--before "Step"` place a slice (without them it goes
at the chapter's end). A placed view writes only the reads told above it
and names the rest, for a repeat after the step that tells them.
`mix datumo.gen.state_change … --show "My courses"` adds the result frame
right after the new step, a repeat whose lines are left to write.

To move a step afterwards, `mix datumo.reorder "Leave course" --before
"My courses"` (since 0.7.103) moves its lines, with the comment above it,
and compiles the model; if the new order breaks it (a view reading an event
told only later), the file is put back and nothing changes. `--chapter
"Waitlist" --before "Enrollment"` moves a chapter: chapter order is the
order `model.ex` declares them in. `--chapter` takes a chapter's name or
its start (`--chapter "Wait"`), here and in the generators; a name no
chapter has starts a new chapter at the model's end, and the generator says
so.

The story can also say where a person lands (since 0.7.98, experimental).
With

```elixir
config :courses, Datumo.Loop, landing: :story
```

a state change lands on the view told right after it (the first the
person may read and the app has a page for); without one, on the model's
derived landing, as before. A page's own `landing/2` still wins. In
Courses, enrolling lands on My courses instead of the catalogue. `mix
datumo.ide` draws each landing as a dotted arrow, and marks in each view
step what changed since the view last showed.

## 9. Calling it

`mix phx.server`, and the model is served, checked as any caller is
(`Courses.Identity`). Over HTTP (`/api/docs` in development):

    curl -X POST localhost:4000/api/commands/open-course \
      -H "authorization: Bearer dev-token" -H "content-type: application/json" \
      -d '{"title": "Elixir 101", "capacity": 1}'

    {"events":[{"type":"CourseOpened","data":{"course_id":"f01a…","title":"Elixir 101","capacity":1}}],
     "next":{"view":"course-catalogue","title":"Course catalogue","args":{}}}

`next` is where the person goes now, as a screen would take them: the view
that shows what the command did. With `config :courses, Datumo.Available,
enabled: true` the answer also says what they can do now (`available`),
each state change with its status.

Enroll bo, put ana on the waitlist, and have bo leave: the automation
promotes ana, so enrolling cy now answers `{"error":"course_full"}`. The same
commands are MCP tools at `/mcp` (`open-course`, `enroll-student`, …), for an
agent to call.

Calling it is also how the first version of this app was found wrong: joining
the waitlist of a course that doesn't exist was accepted. The fix started
where every change starts, with a scenario ("There's no such course to wait
for"), committed, then the leaf.

## 10. Deploying: events freeze

    mix datumo.freeze           # at each deploy: the events in production
    mix datumo.freeze --check   # in CI: did the code change one?

Once deployed, `CourseOpened` is a fact on disk with exactly its fields.
`mix datumo.gen.fields CourseOpened starts_on:date` refuses; a hand-made
change fails the check:

    CourseOpened … field :room added
    Either undo the change, or record the new fact as a new event …
    ** (Mix) 1 deployed event(s) changed

A new fact is a new event type, and the old one is retired in the model when
nothing produces it any more.

## 11. People, pages and sign-in

Courses so far is called over HTTP and MCP. Who its people are (students,
an administrator, visitors), what each one's home shows, its pages, and
signing in come next, each when the app is ready for it: [People and
sign-in](people-and-sign-in.md).

## From a board

The same app can start from an [Event Modeling](https://eventmodeling.org)
board instead of the command line: the
[eventmodelers build kit](https://github.com/ortegacmanuel/eventmodelers-elixir-fact-kit)
turns each slice on an eventmodelers.ai board into these generator calls and
its scenarios into `scenarios.ex`, and has an agent write the leaves, one
slice at a time, under `mix datumo.done --since`.
