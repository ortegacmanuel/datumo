# Fifteen minutes

The short version of [Building Courses](building-courses.md): from nothing to
an app answering commands over HTTP and MCP, with an automation, in fifteen
minutes on a clean machine. The clock measures install → first green slice →
the app answering → published.

It assumes Elixir 1.18 and OTP 27.3 or later (OTP 27.2 can't publish to
Hex, and some of its TLS checks fail elsewhere too). Machine times in
brackets were measured on a laptop on 2026-12-11; the rest is talking and
typing.

## Before the clock

Open the guide's code beside the terminal: the scenarios and leaves are
pasted, not typed. What's shown is where each piece goes and that the checks
hold, not typing speed.

## 0:00 · A new app (2 min)

    mix archive.install hex datumo_new
    mix datumo.new courses            # [45 s]
    cd courses && mix setup           # [25 s]
    mix test                          # [40 s, the first compile]

Green, on an empty model. Open `lib/courses/model.ex`: one module, no
chapters yet. That's the program.

## 2:00 · Two slices (1.5 min)

    mix datumo.gen.state_change "Open course" --chapter "Enrollment" \
      --command "OpenCourse course_id:string:generated title:string capacity:integer" \
      --event "CourseOpened course_id:string:tag title:string capacity:integer" \
      --access admin

    mix datumo.gen.state_change "Enroll student" --chapter "Enrollment" \
      --command "EnrollStudent course_id:string student_id:string" \
      --event "StudentEnrolled course_id:string:tag student_id:string:tag" \
      --access student                                       # [2 s both]

Show the model's new entries, then `mix datumo.ide` in a second terminal:
the model drawn, every slice with its state.

## 3:30 · The spec (2 min)

Paste the two scenario files (guide, step 3), commit.

    mix datumo.leaves "Enroll student"

Four functions to write, five scenarios failing: the leaves raise
`Datumo.NotWritten`. Everything else is already written.

## 5:30 · The leaves (3 min)

Paste Open course's `generated/1` and decider, `mix datumo.done "Open course"
--since HEAD`, commit. Then Enroll student's decider: stop on `query/1`, one
query over the course and the student, the DCB point. `mix datumo.done
"Enroll student" --since HEAD`: done. `mix test`: green. (By an agent
instead: the same two commands are its whole contract.)

## 8:30 · An automation (3.5 min)

The four generator calls of the guide's step 6 [7 s], then paste the four
scenario files and commit; paste the leaves, one `done` per slice. Show the
processor: one row in, one command out.

This is the tightest step: rehearse it with the pastes ready.

## 12:00 · Calling it (1.5 min)

    mix phx.server

Over HTTP: open a one-seat course, enroll bo, ana joins the waitlist, bo
leaves; then cy is refused `course_full`, because the automation gave ana the
seat. Then `tools/list` on `/mcp`: the same commands, as tools for an agent.

## 13:30 · Freezing (1 min)

    mix datumo.freeze && git commit -am "Deployed"

Add a field to `CourseOpened`, in the struct and the model, and run `mix
datumo.freeze --check`: the deployed event changed, the build fails, and it
says what to do instead. Undo.

## 14:30 · Published (0.5 min)

Push to a public repository: its CI (`.github/workflows/ci.yml`, from `mix
datumo.new`) runs the scenarios, the rules and the freeze check.

## After the clock

The same app from an Event Modeling board: the
[eventmodelers build kit](https://github.com/ortegacmanuel/eventmodelers-elixir-fact-kit)
generates each slice from the board and has an agent write its leaves.
