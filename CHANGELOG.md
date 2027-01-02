# Changelog

## 0.7.113 (2027-01-02)

  * `:pure_slices`, a new rule (a warning; `strict: [:pure_slices]` makes it
    an error): a decider or a view calls nothing impure, itself or through
    the app's modules. No clock, random value, file, network, process,
    configuration or store, and not an event's metadata. It reads the
    compiled code (`Datumo.Purity`), says the way to the call and what to do
    instead. A library it doesn't know is reported as "can't tell": list it
    under `pure: [{Module, "why"}]` when it's pure. Until now only a
    capability called directly was caught.
  * A read model's `generated/1` (optional): the arguments the server fills,
    as a command's: today's date, above all. Merged over the caller's, who
    can't send them, in `Model.read`, every transport and the IDE's
    inspector; the OpenAPI document and the MCP tools don't ask for them. A
    view with it takes its arguments as a map. Scenarios give the value in
    their `read`, as before.
  * New guide, "Two operations": what Datumo is for and why it has each
    layer.

## 0.7.112 (2026-12-29)

  * An automation's repeat says its to-do row: `todo "View", row: [...]`
    in the repeat's block, the original's to-do view by name. The story
    checks it like the original's: the view shows the row just before the
    step, the processor's `work/1` turns it into the command line, the
    decider into the event lines. Until now a repeat refused `todo`, so an
    automation's repeat was never checked. Another view's name is still
    refused.

## 0.7.111 (2026-12-29)

  * Another outcome on the timeline: a repeat of a state change or an
    automation may write the line of an event its original's lines don't
    show. When a decider chooses between outcomes, each step then shows
    one: the original's line one outcome, a repeat the other, where it
    happens in the story (Adam Dymitruk: no "or" in a slice). The event is
    the slice's like any other (its fields, tags and personal data come
    from that line, markers and all); `Element.outcome_of` names the repeat
    that tells it (in the JSON model too). The story replays the original
    without it and the repeat with it; the left-only rule places it at the
    repeat; the IDE draws it there and the original's command says "can
    also decide: …".
  * A repeat of an automation may carry its command and event lines (until
    now only a state change's or a view's).
  * `Datumo.Rules.ExampleTypes` no longer asks a repeat's line for
    `typed(…)` on a string that looks like a date: a repeat's line has no
    markers, its types are the original's.

## 0.7.110 (2026-12-29)

  * A command line with values keeps its display name: `name: "Open a
    course"`, a plain string among the values, is the words on its sticky
    note (the IDE, the diagrams), as `name:` was before the values. A
    field called `name` says it with a marker (`typed("Ana", :string)`,
    `personal(…)`, `optional(…)`). Until now `name:` on such a line was
    read as a field, and the model refused it against the module.

## 0.7.109 (2026-12-28)

  * The entry point's errors in the app's language, outside the model:
    `config :datumo, words: [forbidden: "…", store_unavailable: "…",
    unknown_slice: "…", retired_slice: "…"]`. Every transport reads them
    (pages, JSON API, MCP), after a slice's words and the old vocabulary,
    before Datumo's English (`Datumo.Vocabulary.defaults/0`). Only those
    four: a refusal's words are its scenario's `says:`. For apps leaving
    the old `vocabulary` before 0.8.0 removes it.

## 0.7.108 (2026-12-28)

  * A refusal can say why: `because:` next to `says:` on a refusal
    scenario (optional), as Adam Dymitruk's error cards give their
    reason:

        expect {:error, :course_full},
          says: "The course is full: join its waitlist.",
          because: "no seat left: as many StudentEnrolled as the course's capacity"

    `says:` is what the person reads; `because:` is for whoever reads the
    model. The JSON model, the static diagram and the IDE's step card
    show it; no screen or transport does. A reason has one `because:` in
    a slice: two different ones fail to compile, as for `says:`.
  * The IDE draws how a step can refuse: a red chip per reason in the
    events lane, under the step's events, on the chapter pages and the
    zoomed-in overview; its `says:` and `because:` on hover. On the step,
    not its repeats.
  * The formatter knows `expect` with options (`expect: 2` in
    `Datumo.Model.locals_without_parens/0` and the exported formatter
    config): `mix format` writes `expect {:error, :reason}, says: "…"`
    without parentheses. Scenarios already written with them keep them.
  * `docs/decisions/`: Datumo's design decisions as records, in the
    repository (not the package). 0001 What goes in model.ex, 0002 A
    refusal: reason, words, because.

## 0.7.107 (2026-12-28)

  * The deploy recipe fetches the asset binaries with curl. For an app with
    `mix assets.deploy`, `mix datumo.gen.deploy` writes
    `deploy/fetch_assets.sh`, and the generated `deploy.yml` runs it right
    before `mix assets.deploy`. It fetches the Tailwind and esbuild binaries
    where the packages look for them, so they don't download them
    themselves. Their download (Erlang's `:httpc`, the tailwind package's
    certificate chain depth of 2) fails on GitHub's runners since
    github.com's chain changed: `{bad_cert, max_path_length_reached}`.
    Versions, targets and paths are the packages', read from
    `config/config.exs` (not `runtime.exs`: no secrets); a binary already
    there stays. An app's own `deploy/before_build.sh` still runs before it.
  * Existing apps: `mix datumo.gen.deploy --check` lists the files that
    differ; `--force` rewrites them.

## 0.7.106 (2026-12-28)

  * Chapter pages: a repeat's top is its original's, as in the overview.
    A repeat without a screen of its own shows its original's (lighter,
    with its wireframe), in its own people's lanes; a repeat of an
    automation shows its processor. Before, a repeat's top was empty, so
    a person at repeats only (Bo, Cy in Courses' Enrollment) got no lane.
  * A screen's "→" arrows point at the step, not at each repeat showing
    its original's screen again (a repeat with a screen of its own still
    gets them).

## 0.7.105 (2026-12-27)

  * People in the story: a lane per person, Event Modeling's users
    (Adam Dymitruk's `Bo (Student)`).
    * `actor :student, "Student", people: ["Ana", "Bo"]` names an actor's
      people; `by "Bo"` in a slice, or `repeats "…", as: "…", by: "Bo"`,
      says who is at a step (a list for a view several people share). On
      an automation, the person it serves.
    * The model refuses a `by` no actor's `people:` names, one on a step
      with no `access`, and a person of another role than the step's
      (a repeat's: its original's). An open step (`:public`,
      `:signed_in`) and an automation take anyone. A new `:people` rule
      warns about a person no step is `by`.
    * The IDE (overview, chapter pages) and `mix datumo.model --format
      html` draw a lane per person right after their role's, the step in
      each of its people's lanes; a step with no `by` stays in its role's
      lane. Lane labels keep their own casing. The system lane is "System
      (Automation)". A step with no `access` no longer gets an access box
      in the static diagram.
    * Notation only: access, the transports and identity don't change.
    * `mix datumo.gen.actor … --person Ana --person Bo` (re-declared
      without `--person`, its people stay); `--by "Bo"` on
      `gen.state_change`, `gen.state_view`, `gen.automation` and
      `gen.repeat`. `by/1` is in the formatter's exports. The JSON model
      (`mix datumo.model`) has an actor's `people` and a step's `by`;
      `mix datumo.validate --reference` compares a step's `by` when the
      reference gives one.
    * Guide «People and sign-in»: People in the story.
  * The 0.7.104 changelog no longer names a hidden module (an ex_doc
    warning).

## 0.7.104 (2026-12-27)

  * The IDE's overview (EM2, item 14): the whole model on one page, where
    the IDE now opens (`#o`, key `o`, an "Overview" row in the tree, a
    breadcrumb in a chapter).
    * Zoomed out, a card per chapter in the model's order with its verify
      dot and every event its steps tell, repeats' too, one after the
      other, each as a chip; a step is as wide as its events need.
    * Zoomed in, Event Modeling's lanes: the screen a person sees (`▭`) in
      a lane per actor, an automation's processor (`⚙`) in the system's;
      commands and views in the central lane, a repeat as `↺` and its
      original with its own title under it; each event a chip in the
      app's lane. A step nobody sees has nothing in the actors' lanes.
    * Arrows inside each chapter: screen → command → events, event → the
      views and deciders that read it (from the nearest step before that
      tells it, along the foot of the events lane, a track each), view →
      its screen, to-do view → its processor.
    * One link per chapter pair with the count of reads in one chapter of
      what the other tells; click it for the reads, each linked to its
      step. A link pointing back (a read of a later chapter: only while
      `pending: [left_only: …]` allows it) is red; a pack's chapters are
      outside that order. Click a card or a step to open its chapter there.
  * Chapter pages: a lane per actor (the model's actors in order, then
    others, then the system's) in place of the one `who` lane; a step
    nobody sees no longer shows an "internal · no access" chip.
  * The events lane is named after the app that tells them (the model's
    name), in the overview, the chapter pages and `mix datumo.model
    --format html`: `Datumo.Model.Diagram.events_lane/1`.
  * Lane names, horizontal and whole, pinned to the canvas's left edge
    while you pan and zoom; a page opens and fits clear of them.
  * Step numbers, derived, never stored: `3.2` is chapter 3's second step,
    in the tree, the overview and `⌘K` (search by number too).
  * The order check EM2 asked for was already there: left-only, an error
    since 0.7.97, over every app chapter in the model's order.

## 0.7.103 (2026-12-27)

  * Order (item 13, O4–O9). `mix datumo.validate` prints `order: …` for
    each chapter whose steps the reference has in another order
    (`Datumo.Model.order_diff/2`: only the steps both have in the chapter;
    a warning, it doesn't fail). `mix datumo.reorder` moves steps and
    chapters in `model.ex`: with no step, each chapter takes the
    reference's order; `"Step" --after/--before "Other"` moves one step in
    its chapter; `--chapter "X" --after/--before "Y"` moves a chapter.
    Each moves with the comment lines above it; the model is compiled and
    left-only checked, and nothing is written when the new order breaks
    either. `--dry-run`. `Datumo.Gen.Reorder`.
  * `--chapter` takes a chapter's name or the start of it (`"3"` for
    `"3 · Returns"`; several matches is an error). A name no chapter has is
    a new chapter at the model's end, and the generator now says so.
    `Datumo.Gen.chapter_named/2`.
  * What lists the model's slices follows its order (chapters as declared,
    steps top to bottom), no longer the name's: MCP `tools/list`, the HTTP
    index, the OpenAPI `paths`, `mix datumo.verify`'s output and its JSON
    `stories`. `Datumo.Transport.ordered/1`, `Datumo.Verify.in_order/2`.

## 0.7.102 (2026-12-27)

  * Screens from the generators (EM3 E3.5). `mix datumo.gen.state_change`
    and `mix datumo.gen.state_view` take `--screen "…"`, written where the
    convention puts it: first in a state change, last in a view. Without
    it, a step with `--access` gets its title as its screen in a screen
    model (`Datumo.Gen.screen_model?/1`: every step a person sees names
    one; a new app is one); `--no-screen` leaves it out. A model whose
    steps don't name screens gets none, and the generator says why: one
    `screen` line would switch datumo_live to screen pages.
  * `Datumo.Model.diff/2` (and `mix datumo.validate`) compares a step's
    `screen` where the reference names one.

## 0.7.101 (2026-12-27)

  * A contract event written with its values (`event Slices.AddBook.BookAdded,
    book_id: tag("b1"), …` in a chapter) has its module derived, as a
    slice's line: no file. `mix datumo.gen.event --chapter … --by` writes it
    so, and the producing slice takes it over as its short line (`event
    BookAdded, …`), the same module. A contract line with `fields:` and its
    module file work as before, named in full when taken over.
    `Datumo.Gen.adopt/2`.

## 0.7.100 (2026-12-27)

  * `mix datumo.gen.story`: a view's rows that are the generators'
    placeholders (`mix datumo.gen.state_view --returns`) are replaced, not
    reported; a row's keys follow the view's field order, and an
    automation's to-do row is typed and ordered as its to-do view's rows.

## 0.7.99 (2026-12-26)

  * `mix datumo.gen.story "<step>"` (`Datumo.Gen.Story`): writes a step's
    example values where the model has none, for a modelling tool's
    translator. Values are JSON (`--command`, `--event Type=JSON`,
    `--rows`, `--row`, `--args`, `--todo-row`, `--reads A,B`), cast to
    each field's type. On the owning step a value replaces only the
    generators' placeholder and keeps its marker, a view's rows go on a
    line without any, and its `reads` narrows when the events taken off
    are read by its repeats. A repeat without lines gets them. Anything
    else that differs is printed (`differs: …`), never changed.
  * `Datumo.Model.diff/2` compares what each view step reads (the owning
    step and each repeat) where the reference says it (`step_reads`).
  * `mix datumo.validate` prints the reference's reads that point forward
    (`the reference: …`, an event read left of the step producing it),
    which the model can't say. `Datumo.Rules.LeftOnly.problems/1` takes a
    model struct.

## 0.7.98 (2026-12-26)

  * Landing from the story (experimental, off by default): with
    `config :my_app, Datumo.Loop, landing: :story`, a state change lands
    on its told result frame, the first view the story shows right after
    its step (a repeat counts as its view, up to the next state change or
    automation) that shows its result, the actor may read and the renderer
    has a page for. Otherwise the derived landing, as before; a page's own
    `landing/2` still wins. Every transport's `"next"` and datumo_live's
    pages follow it, through `Datumo.Loop.landing/4`.
    `Datumo.Loop.result_frames/2`, `story?/1`, and `landing/4`'s `:story`
    option.
  * The IDE marks each view step's change since the view last showed with
    the same args: `+` a new row, `~` a changed row or record field, and
    "− k gone since the last frame". When the app lands on the story, a
    dotted arrow goes from each state change to the frame it lands on.
  * Guide: "Building Courses" says how to turn landing from the story on.

## 0.7.97 (2026-12-26)

  * Order in the story: one rule, the rest is style. `:left_only` (a view
    reads only events told to its left) is an error by default, no longer
    a warning; an app still moving its reads lists the steps in
    `pending: [left_only: [...]]`. A state change needs no such check: its
    given is the events above it. Interleaving (a state change, then the
    view the person sees next) is the convention, not a rule; two state
    changes in a row stay allowed.
  * `mix datumo.gen.state_change`, `gen.state_view` and `gen.automation`
    take `--after "Step"` / `--before "Step"` to place the slice in its
    chapter (a slice or a repeat); without them it goes at the chapter's
    end, as before. `gen.repeat` takes `--after` too.
  * A placed view's step reads only the events told above it; the others
    are named, to read on a later repeat. Its read model and the view's
    `reads` union still cover them all.
  * `gen.state_change` and `gen.automation` take `--show "View"`: a repeat
    of the view right after the new step ("View after Step"), the result
    frame, its lines left to write.
  * `Datumo.Gen.place/4` and `insert_after/4`; `Change.add_repeat/5` takes
    `{:before, step}` or `{:after, step}`.
  * Guides: "Building Courses" tells the catalogue right after a course
    opens, and gains "Order: one rule, the rest is style". `usage-rules.md`
    gains "Order in the story"; the generators' rules and the agents block
    `datumo.new` writes say how to place a slice.

## 0.7.96 (2026-12-26)

  * The IDE tells the story. Each line on the canvas shows its values
    (`course_id  c1`) with its markers as badges (`#` tag, `◆` generated,
    `○` optional, `≡` one of, `※` personal, `ƒ` derived, `←` from, `→`
    next step); a line with no values shows its types and "no story yet".
    A view step shows its args and its record, or its rows: at most 5,
    then "+k more".
  * A repeat is a column of its own, lighter and dashed, with its own lines
    and values; its card says what it retells. A repeat whose original
    isn't placed still jumps to it.
  * Arrows per step: each view step gets one from each event it reads, the
    latest above it; an event told in a chapter before comes through a
    portal ("ch. 1 · Open course"), one told nowhere "from outside the
    story". A step that reads an event told only later in its chapter gets
    a red, dashed arrow.
  * Each step's story runs in the IDE, as `mix datumo.verify` runs it. A
    step whose story fails is drawn red, with a "computed" frame beside it:
    the rows (or events) the code made. The status bar counts steps and
    scenarios. `Datumo.Verify` gains `stories` (`title => :pass | {:fail,
    message, computed}`), `steps_passed`/`steps_failed` in its summary,
    and `"stories"` in its JSON; a failing step fails `ok?/1`.
    `slice_status/2` counts a slice's story with its scenarios: a slice
    with a story and no scenarios is checked, not grey.
    `Datumo.Model.Story.result/2` returns the computed value on a failure.
  * The card (click a slice) lists each line: field, value, type, markers;
    where its module comes from (derived from its line, or the app's own),
    and a derived module's source, as `mix datumo.inspect` prints it. A
    view step's card shows its args and every row; a failing step's card
    says why.
  * The verify panel has "The story" (the failing steps, linked, with
    why) and "Warnings: what's pending" (each warning rule's messages, the
    slice each names linked to it).
  * The model's JSON (`/model.json`, `Datumo.Model.to_map/1`) carries each
    line's story (values, sources, markers; a view's args, rows and marks)
    and a repeat's own lines, step reads and to-do row; `from_map/1` reads
    them back.

## 0.7.95 (2026-12-26)

  * A line is the module. `command OpenCourse, course_id: generated("c1",
    :id), title: "Elixir 101"` and `event CourseOpened, course_id:
    tag("c1")` with a short name make the model derive the command and the
    event when it compiles, named by the slice
    (`Courses.Slices.OpenCourse.OpenCourse`): schema, `generated/1`,
    `@derive` and struct, from the values and their markers. No file holds
    them; `mix datumo.inspect "Slice"` prints them. In a repeat the short
    name is the original's module. A contract event in a chapter keeps its
    full name.
  * `own(Name)` on a line is the app's module, checked against the line as
    before; `mix datumo.eject "Slice" Name` writes the derived module into
    the slice's folder and marks the line. A full name is the form of
    before: it still works, and the new rule `:derived_modules` (a warning)
    lists it.
  * `one_of(v, [...])` on a command's value closes the field to a list: the
    changeset checks it, the transports' schema says it as an `enum`.
    `generated(v)` with no source asks the slice's `Input` module
    (`Input.generated(field, actor)`); `validates_input Input` before the
    command line runs `Input.validate(changeset)` on every command. Both
    are leaves.
  * `use Datumo.StateView` gives a read model a `query/1`: the events the
    view's steps read, from the model. Writing `query/1` still overrides it
    (to narrow by tags).
  * The generators write lines with short names and example values, and no
    command, event or scenarios file: a slice's folder is its decider (or
    processor), its read model, and an `Input` stub when a field is
    `generated`. The happy path is the story's: no draft scenario.
    `mix datumo.done` fails a slice with no story and no scenarios, or
    whose story fails. `gen.fields`, `gen.event` and
    `gen.personal_field` edit a derived slice's lines, its repeats'
    included.
  * `mix datumo.scenarios.covered` lists the scenarios that say only what
    the story says (same given, command or args, and result as the slice's
    step); `--remove` takes them out, and a scenarios file left empty goes.
  * `mix datumo.gen.reads --split "View"` spreads a view's `reads`, written
    all on its owning step, along its steps: each event to the view's first
    step after its producer; one produced only after the view's last step
    stays, and is listed.
  * Fix: an inline `scenarios do … end` may name an event a later line of
    the model derives: inline scenarios compile once the model's body is
    read.
  * The model's JSON carries each element's `origin` (`derived`, `own`) and
    `one_of`, and a slice's `input`.

## 0.7.94 (2026-12-25)

  * Views and automations tell their part of the story. A view's line
    shows its rows: `read_model Mod, args: [student_id: "dee"], rows:
    [[course_id: "c1", title: "Elixir 101", status: derived("enrolled")]]`
    (`row:` for one record). The rows are the shape: fields and types from
    the first line of the view that shows a row, owning or repeat, with its
    markers: `derived(v)`, `derived(v, from: […])`, `from(v,
    "Event.field")`, `step("…")` (the row's next step). The line stands for
    `returns:`, `fields:`, `args:` and `next_step:`; a line has rows or
    those, never both.
  * An automation's line says the to-do row it works: `todo "Seats to
    fill", row: [course_id: "c1", student_id: "dee"]`, then its command and
    event lines with values.
  * Each view step says what it `reads`: the owning step what it reads up
    to there, each repeat what's new since the view's previous step. The
    view's `reads` is their union, in order: what processors and watchers
    wake on. A repeat of a view takes `reads` and a `read_model` line with
    its rows and args.
  * The story test checks views and automations: a view step's read model,
    given the event lines above, shows exactly its rows; an automation's
    to-do view shows its row, the processor's `work/1` turns it into the
    command line, the decider that into the event lines.
  * Three new rules, warnings for now: `:left_only` (a step reads only
    events produced above it; events from outside the story are exempt),
    `:reads_once` (a step reads only what's new since the view's previous
    step), `:view_reads` (what the steps read is what the read model's
    queries select while the story is told, both ways). `:stories` covers
    views and automations; `:carry` checks view rows against the events
    above.
  * The model's JSON carries each view step's reads (`step_reads`) and an
    automation's to-do row (`todo_row`).

## 0.7.93 (2026-12-24)

  * Fix: on the server, `Datumo.Release.freeze` writes the deployed lock
    whenever it changed, not only when an event was frozen. Since 0.7.91
    it recorded the field types of events frozen before in memory and
    never wrote them, so the server's lock stayed untyped (no type check
    in production) and the deploy mirrored it back into git without its
    types. The next deploy with 0.7.93 writes them; run
    `mix datumo.freeze` once to put them back in the repository's lock.

## 0.7.92 (2026-12-24)

  * A state change's command and event lines take their example values,
    as the board's sticky notes do (`Datumo.Model.Line`):
    `command OpenCourse, course_id: generated("c1", :id), title: "Elixir
    101", capacity: 2`. The values are the shape: their fields, in order,
    and their types, inferred (`"a"` a string, `2` an integer, `~D[…]` a
    date, …). Markers say what a value can't: `generated(v, :id | :now |
    actor: :field)` and `optional(v)` on a command, `tag(v)`,
    `personal(v, …)` and `derived(v)` on an event, `typed(v, type)` on
    either. A line with values stands for `fields:`, `generated:`,
    `optional:`, `tags:` and `personal:`, so its module is checked against
    it as before. A line has values or `fields:`, never both.
  * `name:` on a command goes: the board title is the module's last
    segment. A line without values still accepts it (and ignores it); on a
    line with values `name` is a field.
  * The story (`Datumo.Model.Story`): the told steps in `model.ex` order.
    A step's given is every event line above it, nobody writes it; `mix
    test` checks each told state change: its decider, given that history,
    decides its command line into exactly its event lines.
  * `repeats "…", as: "…" do … end` retells a state change with its own
    values: the original's lines, every field, values only. The story
    checks it like any step.
  * Two new rules, warnings for now: `:stories` (`Datumo.Rules.Stories`):
    every state change of the app writes its lines with values; `:carry`
    (`Datumo.Rules.Carry`): an event value shares the command's of the
    same field, unless it's `derived`. `:example_types` and
    `:example_emails` read the lines too, and `:example_types` names a
    string that looks like a date.
  * Views and automations take values in 0.7.94.

## 0.7.91 (2026-12-24)

  * A scenario's example values are what the store and the screens would
    hold. Two new rules, warnings for now: `:example_types`
    (`Datumo.Rules.ExampleTypes`): every value a scenario writes in a
    command or an event casts exactly to the field's declared type (the
    model's `fields:`, or a command's schema) and, unless the server fills
    it, comes back from JSON as itself; `:example_emails`
    (`Datumo.Rules.ExampleEmails`): every e-mail address a scenario writes
    uses a domain kept for examples (`example.com`, `.test`, …), and the
    message names only the domain. A pack's slices aren't checked: their
    scenarios are the pack's.
  * `strict:` in `config :my_app, Datumo.Rules` makes warning rules errors
    for an app that complies, so it keeps complying:
    `strict: [:example_types, :example_emails]`.
  * The events lock records each event's field types, where the model
    declares them, and a frozen field never changes type, not even to a
    wider one. A lock without types stays valid: the next
    `mix datumo.freeze` records them (nothing else in an entry changes),
    and a type declared for the first time is recorded, not refused.
  * A scenario's `__datumo_scenario__/1` gives its `expect` as a value
    (`expected`) when it is one, and `__datumo_scenarios__/0` the e-mail
    addresses it writes.

## 0.7.90 (2026-12-23)

  * A slice's `access` is who the slice is for (on the board, its lane);
    the `actors` block is the legend of those names: the words a person
    reads, the board's `lanes:`, the order a caller is matched in. The
    words are optional now: `actor :student` reads "Student" (the name
    made readable). Declaring an actor grants nothing; the identity says
    which ones an account is.
  * Where an actor starts is derived, never declared: `Model.menu/2`
    (`Datumo.Menu`) gives the views that need nothing chosen and the state
    changes about no one thing, the actor's own first, then
    `:signed_in`'s, then `:public`'s, each in the model's order, the same
    on a page, the API, MCP and a CLI. `Datumo.Menu.start/2` gives it
    before asking who's calling. "Available now" tries what the start
    offers.
  * An actor's `home:` in the model is retired: it still compiles and is
    still read, by `datumo_live` (0.1.28) as the home page's choice; say
    it in the app's config there (`config :my_app, Datumo.Live.Home,
    homes: [...]`). `mix datumo.gen.actor` takes no words when the name
    says it; `--home-view` and `--home-action` still write `home:`, with
    a notice.

## 0.7.89 (2026-12-23)

  * The words a person reads leave `model.ex`. A refusal's words are its
    scenario's `says:` (0.7.87); a field's label and its values' words are
    each page's (`datumo_live` 0.1.27: `labels:`, `values:` on the page);
    the screens' own words are the app's `datumo_live` config; the entry
    point's errors keep Datumo's. A field nobody names reads as its name
    made readable.
  * The old forms still compile and are still read: `vocabulary` (`label`,
    `message`), a command's or read model's `labels:`/`values:`, a slice's
    `refusals`. Docs call them the old vocabulary («A refusal's words» in
    `Datumo.Model`). `mix datumo.gen.words` is retired: it still writes
    the old vocabulary, and says so.
  * The `:refusal_messages` rule holds once the model says words for any
    refusal (a `says:`, a pack's words), not only once it has a
    `vocabulary`; its hint names `says:`.

## 0.7.88 (2026-12-23)

  * One word for a slice's events: `event`. In a state change or an
    automation, `event Module, fields: …, tags: …` is one event the slice
    produces, one line per event, as on the board; `fields:` and `tags:`
    stay optional. `produces` is its old alias (a module or a list, without
    details): models written with it compile as before. The generators
    already write `event`. Docs, the README and the guides use `event`.

## 0.7.87 (2026-12-23)

  * A slice's decider and scenarios come from its title: the model no longer
    needs `decider …` or `scenarios …`. "Open course" in `Courses.Model` has
    `Courses.Slices.OpenCourse.Decider` and `Courses.Slices.OpenCourse.Scenarios`
    (`Datumo.Model.derived_module/3`, the generators' naming rule). A line still
    names another module, so existing models compile as they are. A slice with
    no scenarios module by its title has no scenarios; a decider missing by
    its title is a `CompileError` that names the module it looked for. The
    generators no longer write the two lines when the title gives them.
  * Inline scenarios: `scenarios do … end` in a slice writes its scenarios in
    the model, for a slice with few or a small app; the slice's command and
    events are aliased. When they grow, they move to the slice's folder as
    they are.
  * `says:` in a refusal scenario: `expect {:error, :course_full}, says: "The
    course is full."` gives the reason its words, for the slice, on every
    screen and transport. It takes the place of `refusals` and of the
    vocabulary's `message` for slice refusals (both still work). One reason,
    one sentence in a slice.
  * `use Datumo.Model.Test` adds "every scenarios module is a slice's": a
    scenarios module under the model's `Slices` that no slice takes (a title
    that changed) fails instead of never running
    (`Datumo.Model.Test.orphan_scenarios/1`).
  * The model's HTML and the IDE show each scenario's data under its row: the
    given events, the command (or the view's args), the expected result, the
    `says:` sentence and the file and line it's written at. A given event
    written the same in more than one scenario of the slice folds to one
    line, opened on demand. A scenario's `says` and `line` are in the
    model's JSON.

## 0.7.86 (2026-12-22)

  * Fix: `screen` is among the words `mix format` writes without
    parentheses (`.formatter.exs`, exported to apps with `import_deps:
    [:datumo]`); 0.7.84 and 0.7.85 left it out, so an app's formatter wrote
    `screen("…")`.
  * Docs: a screen is not a channel. `screen/1`, `Datumo.Transport`,
    `Datumo.MCP` and the README say it: a slice with `access` is served on
    every transport, screen or not, and a screen is a means to understand
    the data flow and the feature, not a technical setting. The convention:
    `screen` first in a state change, last in a view. The old sentence
    ("a slice without screen is served to the API, MCP or automations
    only") was wrong.

## 0.7.85 (2026-12-22)

  * The timeline draws screens (EM3, step 3): in the model's HTML
    (`Datumo.Model.Diagram.html/2`, `mix datumo.model --format html`) and in
    the IDE, a step with `screen` shows a small wireframe in its top lane,
    worked out from the model (`Datumo.Model.Wireframe`): a table with a
    list view's columns, a record's fields, or a form with what the person
    types, the fields the system sets counted, and its button. Not a
    design: only where in the timeline the person reads data and where they
    enter it.
  * From one screen to the next: a view whose screen leads to a command on
    a screen of its own gets the command's button ("Lend →") and an arrow to
    that screen, derived, never declared; when that screen is in another
    chapter, a note names it. A repeat that names a screen is drawn as a
    light column, its screen only, linked to the original's card.
  * `Datumo.Loop.leads_to/1`: which views lead to which commands, from the
    model alone: the view has every id the command takes, among its fields,
    arguments or next step (as row actions, now counting `args:`); `:row` or
    `:subject` (every id an argument: the page's own action).
  * `Datumo.Model.screens/1`: a command's ids handed over by the screen the
    person came from are `:carried` too, not `:typed` (a form on a screen of
    its own knows the book chosen on the list), and each field gets `from:`,
    the views it comes from. Only ids are carried now: another field a view
    also shows is `:typed`, the person can change it. Carried ids aren't
    drawn on forms: as in Adam Dymitruk's notation, they travel with the
    screen.
  * Fix: the model's HTML (`Datumo.Model.Diagram.html/2`) no longer fails on
    a retired slice (a tombstone, no command or view): it draws its events
    only, as the IDE does.

## 0.7.84 (2026-12-22)

  * Screens in the model (EM3, step 1): `screen "…"` in a slice names the
    screen the person sees at that step, Event Modeling's UI element. Slices
    that name the same screen are one screen, wherever they are (a view and
    the commands offered on it; a subject's page with views of several
    chapters). A slice without `screen` has no UI (datumo_live still gives
    every served slice a page for now); an automation can't have one. A repeat names its own: `repeats "…", as: "…", screen: "…"`.
  * `Datumo.Model.screens/1`: each screen with its steps, views, commands
    and actors, and who fills each command field (`:generated`, `:carried`
    from what the screen shows, or `:typed`). No fields, layout or words go
    in `screen`.
  * The `:screens` rule (a warning): the steps on one screen are for one
    actor, and its views that take arguments take the same ones.
  * The `:loop` rule's screen clause (EM3, step 2; a warning): a command
    offered on a screen with views should show its result there (one of
    its views reads what it produces, or leads to it as a next step);
    otherwise it says where the person is taken instead
    (`Datumo.Loop.screen_gaps/2`). A command on a screen of its own (a
    focused page) is closed by where it lands.
  * `screen` goes through the model's JSON (`to_map/1`, `from_map/1`).
    Nothing changes for a model without screens.

## 0.7.83 (2026-12-22)

  * Experimental: what an actor can do now follows its homes.
    `Datumo.Available.home_actions/2` gives the actions of every home the
    actor has (`Datumo.Menu`, each `as:`), together. The actor's server
    (`Model.watch_available/2`) and the `available` key of MCP and HTTP
    answers try only those: what a person finds on a home. The ones about
    one record are reached through a view's rows. `Model.available/2`
    still tries every state change access allows when asked without
    `only:`.

## 0.7.82 (2026-12-21)

  * The default home (`Datumo.Menu`, an actor without `home:`) offers
    `:public` state changes only on the public home: someone signed in is
    no longer offered to register, accept an invitation or reset a
    password. A `home:` that lists one keeps it, and public views stay on
    every home. On datumo_live's default home, a signed-in actor's actions
    may get shorter; nothing else changes for apps.

## 0.7.81 (2026-12-21)

  * Experimental: what an actor can do now, kept up to date.
    `Model.watch_available(actor)` (`Datumo.Available.watch/3`) answers
    `{:ok, list}` and then sends the caller `{:datumo_available, list}`
    each time the list changes. Behind it, one `Datumo.Available.Server`
    per actor, however many watch: it waits for the event types its dry
    runs read (and only those), works the list out again after a burst of
    them (50 ms of quiet), and stops 30 s after its last watcher is gone.
    One node only. `Datumo.App` starts its registry and supervisor only
    when the app's `Datumo.Available` switch is on; with it off, nothing
    changes and `watch_available` answers `{:error, :disabled}`.
  * Each recompute emits `[:datumo, :available, :recompute]` (telemetry:
    `duration`, `actions`, `folds`; `model`, `types`). Within a recompute,
    state changes with the same decider and query share one fold.
    `Datumo.Available.compute/5` returns the list with the types read and
    the folds run. Datumo now declares `:telemetry` (it already came with
    Ecto).
  * `Datumo.Entry.try/7` takes a `fold:` option (the default is
    `Datumo.Decide.fold/3`).

## 0.7.80 (2026-12-21)

  * MCP, HTTP and the CLI return the loop after a command: the answer to a
    state change that went through now says, besides its `events`, where
    the person goes next (`next`: the view `Datumo.Loop.landing/4` lands on,
    as `{"view", "title", "args"}`, or `{"home": true}`) and, when the app
    has the `Datumo.Available` switch on for the caller, what they can do
    now (`available`: every state change with its `slug`, `status`,
    `reason` and `says`). `Datumo.Transport.loop/5` builds both, the same on
    every transport; the CLI shows what HTTP answers. The OpenAPI document
    describes the new keys. Both are additions: existing clients keep
    working.

## 0.7.79 (2026-12-21)

  * Experimental: what an actor can do now, headless, with no screen yet.
    `Model.try(title, params, actor)` (`Datumo.Entry.try/6`) runs a state
    change's decider without writing anything: `:available`,
    `:nothing_to_do` (it accepts and writes nothing), `{:refused, reason}`,
    `:unknown` (required fields the person hasn't said yet and the decider
    didn't accept, or a decider or `generated/1` that raised, logged), or
    `execute`'s errors. Uniqueness, personal-data protection and races are
    only checked by the real run, so the answer is advice.
  * `Model.available(actor, opts)` (`Datumo.Available.list/5`): every state
    change the actor's access allows, in `model.ex` order, each tried with
    what the actor provides, as `%{title:, status:, reason:, says:}`
    (`says` is the model's words for a refusal, when it has some). `values:`
    tries them with a row's values, `only:` limits the titles. Every status
    is returned; each renderer chooses what to show.
  * The switch, off by default: `config :app, Datumo.Available, enabled:,
    actors:, show_refused:, row_cap:`, read with `Datumo.Available.config/1`
    and `on?/2`. Nothing reads it yet; nothing changes for apps.

## 0.7.78 (2026-12-21)

  * The loop's row check moves to the model: `mix datumo.verify`'s `:loop`
    rule (a warning) now also reports a view whose rows offer a state
    change that comes back to it but whose result the view doesn't show
    (`Datumo.Loop.blind_rows/2`). Until now `mix datumo.live.check` said
    it, and only for views with a page; it holds for apps without pages
    too. Views whose fields the model says (`fields:` on the read model).
  * `Datumo.Loop.row_actions/4`: the state changes a view's rows lead to
    (their ids are on the row; a next step's are offered on its rows), for
    an actor. datumo_live's `Datumo.Live.actions/5` uses it and adds labels
    and paths. Nothing changes for apps.

## 0.7.77 (2026-12-21)

  * The landing rule moves to core: `Datumo.Loop.landing/4` says where a
    person goes after a state change went through, as a place in the model
    (`:origin`, `{:view, title, values}` or `:home`), in the order datumo_live
    has always used: where they came from when it shows the change, the
    first outcome view the actor may read, the first one the action can
    give the caller a role to read, where they came from anyway, the home.
    The renderer (datumo_live, and later MCP, HTTP and the CLI) says which
    views it can show (`shows?:`) and which ones the place the person came
    from shows (`origin:`), and turns the place into its own address.
    `Datumo.Loop.landing_views/2` gives the outcome views, the action's own
    chapter first; `Datumo.Loop.values/2` the values a place is filled from
    (the command's params, the events' fields on top). Nothing changes for
    apps.

## 0.7.76 (2026-12-21)

  * Fix: a decision that reads follow-up queries (`next_query/1`) could
    miss a concurrent write. If another writer appended an event for the
    first query and then one for a follow-up between Decide's two reads,
    the append condition was anchored past the first event, which was
    neither folded nor caught: the decision was made on stale state and
    written (a lost update). Now each round reads every query item so far
    in one read and folds it from scratch, so the state and the anchor come
    from a single read of everything the condition watches. No extra read,
    and no change for deciders without `next_query/1`.

## 0.7.75 (2026-12-18)

  * Repeats: a step that shows an existing slice again, later in the story,
    as the board draws the same command or view twice.
    `repeats "Lend a book", as: "Lend a book from an action"` goes in a
    chapter, in its place. It has a title and nothing else: the slice
    keeps its code, access, scenarios and transports, so there's one MCP
    tool, one HTTP action and one page per slice, never per repeat. The
    model checks that a repeat names a live slice (not a retired one, not
    another repeat) under a title no other step has, and not in a retired
    chapter (one of only tombstones): that chapter records what was taken
    out, with no story left to repeat a step in.
  * `Datumo.Model.steps/1` lists the timeline: slices, tombstones and
    repeats, in order. `repeats/1` lists the repeats. `slices/1` and
    `all_slices/1` leave repeats out, so nothing that runs or checks code
    sees them.
  * The model's JSON carries a repeat in its chapter's `slices`
    (`"type": "repeat"`, `"repeats"`), and `Datumo.Model.diff/2` compares
    them, so a reference model (`:reference_model`, `mix datumo.validate`)
    can say which steps are repeats.
  * The IDE draws a repeat as its own column with one ↻ node; a click
    goes to the original. The diagram leaves repeats out.
  * `mix datumo.gen.repeat "Original" --as "Step" --chapter "…"
    [--before "Step"]` writes the line. `mix datumo.retire` refuses a slice
    that still has repeats.

## 0.7.74 (2026-12-18)

  * `mix datumo.verify` (and the IDE's verification) runs a scenario as the
    model's tests do: a value the model declares `unique: true` that
    another subject holds in the `given` refuses the decision, as the store
    would on append. Before, verify ran the decision without it, so a
    scenario such as datumo_auth's "An email another account holds is
    taken" failed there while `mix test` passed it. `mix datumo.leaves`
    had the same gap.
  * So nothing can forget it again, the scenario check takes the model:
    `Datumo.Model.Test.check(model, slice, name, opts)` and `run/4` (the
    model's module or `%Datumo.Model{}`), and work out the unique values
    themselves; the `personal:` option is gone. `use Datumo.Model.Test`
    is unchanged. An app that called `check/3` or `run/3` itself passes
    the model first.

## 0.7.73 (2026-12-18)

  * The loop, read off the model: `Datumo.Loop.outcomes/2` gives the views
    that show what a state change did (they read an event it produces,
    directly or through the automations it sets going), and
    `Datumo.Loop.blind/1` the state changes a person may call whose result
    no view they may read shows. Nothing new in `model.ex`.
  * A new rule, `:loop`, reports those blind actions. It is a **warning**:
    rules can now say `severity/0` (`:error` by default, or `:warning`); a
    warning rule's breaches are printed by the rules test and
    `mix datumo.verify` and fail neither. `Datumo.Verify` keeps them in
    `warnings`, apart from `rules`, and counts them in `summary/1`; the
    JSON report has `"warnings"`. Pending entries work as for any rule.

## 0.7.72 (2026-12-18)

  * A view's shape (`returns: :list, fields: …`) fits a list that mixes
    kinds of rows: a field a row doesn't have is `nil`, as if it held it
    (a person has `usuario_id`, an invitation `invitacion_id`, in the same
    list). Before, its scenarios failed with "row 1: no invitacion_id", and
    a read model had to put every key in every row. Each field a row has is
    still checked for its type, and a row with none of the shape's fields
    still fails.

## 0.7.71 (2026-12-17)

  * The generators take a name as Elixir writes it unquoted, in any script:
    `mix datumo.gen.words message direccion_ya_añadida "…"` and
    `mix datumo.gen.actor` with an accented access name. Before, only ASCII
    letters passed, though the model and its deciders already used such
    names. The tags' paths in the pack lock read them the same way.

## 0.7.70 (2026-12-16)

  * `:slice_isolation` recognises a slice's own modules when its title has
    a word in capitals. The generators name the module from the title
    (`TODO · Invitaciones` → `TODOInvitaciones`) and the folder from the
    module (`todo_invitaciones`); the rule rebuilt the name from the folder
    (`TodoInvitaciones`), so it reported the slice's own read model as
    another slice's code. It now matches the folder against the module's
    underscored name.

## 0.7.69 (2026-12-16)

  * The guard that keeps personal data out of a store that doesn't protect
    it (`:personal_data_unprotected`) now loads the event's implementation
    before asking whether it has personal fields. In dev and test, where a
    module loads when first used, the first such event of a run could be
    written in the clear to a plain store. A release loads every module at
    start, and an app writes through `Datumo.Store.Personal`, so production
    wasn't affected. `mix datumo.check` loads the model the same way before
    checking its capabilities.

## 0.7.68 (2026-12-16)

  * `mix datumo.check`: a served view whose read model has `scope/1` no
    longer asks for `args/1`. The scope gives it its arguments from the
    caller, whatever the request carries, so the warning was a false
    alarm (NAMU had ten), and the real ones were lost among them.

## 0.7.67 (2026-12-15)

  * `mix datumo.capability.install`: other apps' config (`also:`, e.g.
    Swoosh's HTTP client) lands before `import_config` again in a
    `config/config.exs` with accents or other non-ASCII text above it.
    Before, a byte offset was used as a character count, and the line was
    put in the middle of the text a few characters later.
  * datumo_auth 0.1.6: Change password refuses a wrong current password
    even within 20 minutes of signing in (`:wrong_password`).

## 0.7.66 (2026-12-15)

  * `mix datumo.pack.install --access "Title=role"` (repeatable): serves
    a pack's slices from the start, as `access:` on the pack line
    (`--access "Register account=public"` for open sign-up). A title the
    pack's version doesn't have is refused.
  * datumo_live 0.1.7: `datumo.live.check` counts the slices the account
    pages serve.
  * «People and sign-in»: open sign-up in Courses, and what a new account
    may do (the app's identity).

## 0.7.65 (2026-12-15)

  * `datumo_new` 0.7.65: an app starts with pages. With Phoenix,
    `mix datumo.new` adds datumo_live and runs `mix datumo.live.install`
    (`--no-live` to leave them out). `--auth admin,member` starts it with
    sign-in too: datumo_auth (model version 2, these roles) and datumo_mail,
    the account pages, the slices they call served, and only the hooks
    that are the app's left to write (`mix datumo.check` names them).
  * «People and sign-in»: signing up, version 2's pages, and starting
    with `--auth`.

## 0.7.64 (2026-12-15)

  * A view may say a row's **next step**: `next_step: :field` on its read
    model, a string field holding the title of the slice the row leads to
    now (a full course's row: "Join waitlist"; the others: "Enroll
    student"). What may be done depends on state, which `access` doesn't
    know: the view says it and its scenarios show it, each value checked to
    be a slice of the model. `Model.next_steps/2` (and `model.next_steps/1`)
    are the slices its scenarios name. «Its next step» in `read_model/2`.
  * `mix datumo.gen.state_view` and `mix datumo.gen.shape` take
    `--next-step field`.
  * `datumo_new` 0.7.64: depends on Datumo 0.7.64.

## 0.7.63 (2026-12-15)

  * An actor is an account from the first day: `mix datumo.new` writes an
    identity on `%{account_id:, roles:}` (datumo_auth's shape). An account
    may call its roles' slices, the `:signed_in` and the `:public` ones; the
    API token is the "api" account, which may call any. With datumo_auth in
    the app, the identity finds its sessions and API keys with no change.
  * Keeping personal data sets up where it's kept: `mix datumo.pack.install`
    and `mix datumo.gen.personal_field` write the vault's config for
    development and the tests, and `personal:` on `Datumo.App`, when the app
    has none (production's is `mix datumo.gen.deploy`'s).
  * The generators compile the model they changed: run after the task's
    first compile, the second was skipped.
  * A new guide, «People and sign-in»: who may call what, pages with fake
    accounts, then sign-in with datumo_auth, nothing else changing. «The
    Datumo Way» says why the actor is an account.
  * `datumo_new` 0.7.63: depends on Datumo 0.7.63; the identity above.

## 0.7.62 (2026-12-15)

  * `mix datumo.pack.install`: the `pack` line goes after the model's
    `use` and `alias` lines, never above its `@moduledoc` (where `pack`
    isn't defined yet); a list setting takes comma-separated atoms
    (`--set roles=admin,student`), no longer a string; and the purposes the
    pack's events keep personal data for are declared when the model
    doesn't have them (`purpose :account, erase: :on_request`, the rule
    yours to change).

## 0.7.61 (2026-12-15)

  * Actors in the model: `actors do actor :student, "Student", lanes: […],
    home: [views: […], actions: […]] end` names who each `access` is, in a
    person's words, with the board's lanes it stands for and, optionally,
    what its home shows. `Model.actors/0`; `Datumo.Model.Actor`. In the
    model's JSON (`to_map/1`) as `actors`.
  * `Model.menu(actor, as: …)` (`Datumo.Menu`): what an actor finds on its
    home, headless. The actor is matched as the first declared actor it is
    (the identity's `allowed?/2`), with its other homes listed; nobody gets
    the `:public` home. The home is the model's `home:`, or the default: the
    actor's views that need nothing from the caller (or that `scope/1` fills)
    and its state changes about no one thing (no id field to fill), only
    those it may call.
  * `mix datumo.gen.actor NAME "Words" [--lane …] [--home-view …]
    [--home-action …]` writes an actor in the `actors` block.
  * The `:actors` rule: once the model declares actors, every slice's
    `access` is one of them, and each of them some slice's.

## 0.7.60 (2026-12-15)

- `mix datumo.dev` (the app's `mix dev`): the app as a named node and the
  IDE attached to it, in one command; `iex -S mix dev` for a shell too.
  `mix datumo.ide --exit-with-node` stops the IDE when the app stops. New
  apps get the `dev` alias (`datumo.new`, `datumo.install`).
- The formatter rules Datumo exports (`import_deps: [:datumo]`) have the
  vocabulary's words (`vocabulary`, `label`, `message`, `refusals`) and
  `personal_adopted`: `mix format` no longer puts them in parentheses.

## 0.7.59 (2026-12-15)

What a screen needs from the model, in core and without Phoenix: the
model's words (labels, values, refusal messages), what each view returns,
and `can?`, `validate` and `watch` on the entry point. No app has to
change: every option is new and optional.

- `vocabulary do … end` in the model: `label :field, "Words"` (with
  `values: [value: "Words"]` for an enum field) and `message :reason,
  "Words"`. A command or a read model may say its own with `labels:` and
  `values:`; a slice its own refusals with `refusals reason: "Words"`, each
  a reason its scenarios expect (checked when the model compiles).
- `Datumo.Vocabulary.label/3`, `value/4`, `values/3` and `message/3`: the
  slice's words, then the vocabulary's, then Datumo's English for the entry
  point's errors, then the name made readable. A pack's words are its
  defaults; the app's vocabulary says them in its language.
- The web API's and MCP's errors carry `"message"` next to `"error"`.
- The `:refusal_messages` rule: once the model has a vocabulary, every
  refusal a state change's scenarios expect has its words (pending: slice
  names).
- `mix datumo.gen.words label|message|refusal …` writes them into
  `model.ex`.
- `to_map/1` and `from_map/1` carry the vocabulary, elements' `labels` and
  `values`, and slices' `refusals`. `Datumo.Model.expected_refusals/1`.
- A read model's shape: `read_model …, returns: :list | :one, fields: […],
  args: […]`. Each scenario of the view checks its result against it (every
  field there, of its type or `nil`). OpenAPI gives the view's answer and
  query parameters from it, MCP the view tool's input schema
  (`Datumo.Transport.view_schema/1`, `args_schema/1`).
- `mix datumo.gen.state_view … --returns list --fields "…" --args "…"`, and
  `mix datumo.gen.shape "View" …` for a view that exists.
- On the model, for screens: `can?(slice, actor)` (the entry point's
  access check without running anything; `Datumo.Entry.allowed?/3` is now
  the one check `execute`, `read` and the transports share),
  `validate(slice, params)` (a form's changeset without the generated
  fields or their errors, `action: :validate`) and `watch(view, actor)`
  (the caller hears `{:datumo_view_changed, view}` after a burst of events
  the view reads; it works through the personal-data store too).
- `Datumo.Vocabulary.errors/3`: a changeset's errors in the model's words
  (`message :required, "…"`, with `%{count}` bindings), else Ecto's. The
  web API's 422 and MCP's `invalid_params` use it.
- The `:slice_titles` rule: every literal slice title the app's code calls
  (`Model.execute("…")`, `read`, `can?`, `validate`, `watch`) names a live
  slice of the right kind (pending: files).

## 0.7.58 (2026-12-14)

The deploy recipe knows the app's capabilities and packs.

- `mix datumo.deploy.setup` adds to the server's `.env` every variable it's
  missing that the app's capabilities and packs need (`Datumo.Deploy.env/2`;
  a pack's carry the app's name, `SHOP_TOKEN_SECRET`), and the erasure
  ledger's `LEDGER_*` when the model has personal fields. Generated secrets
  are made once; values to fill in are added commented out, and listed at
  the end. A line that's there, set or commented out, is never touched.
- `mix datumo.gen.deploy` writes each used capability's production config
  in `config/runtime.exs` when it has none; the restore drill sets each
  one's `drill:` variables (mail off) and throwaway generated secrets.
- `mix datumo.deploy.check [USER@SERVER] [--send-to ADDRESS]` runs
  `Datumo.Capability.check/2` in the running app over `rpc`.
- `Datumo.Capability.check/2` prints a capability's `instructions/1` when
  one of its checks fails or is skipped.
- A capability's spec takes `also:`: other apps' config the installer
  writes, per file (`datumo_mail` sets Swoosh's HTTP client). In
  `config/config.exs` it goes before `import_config`, so the environment's
  files still override it.

## 0.7.57 (2026-12-14)

Capabilities: what an app's code uses to reach outside the app (mail,
files, SMS…), installable and shareable like packs, but never in the model.
See the guide "Capabilities".

- `use Datumo.Capability`: a capability's spec (name, contract, config
  keys and types, the server's variables, dev/test/prod config, drill
  values) and optional callbacks (`preflight/1`, `live?/1`, `status/1`,
  `checks/2`, `children/1`…).
- Nothing in `model.ex`: Datumo works out what an app uses from the calls
  in its code (each module's imports) and from its packs' `requires:`.
  `Datumo.Capability.used/1`; `mix datumo.capabilities` lists them.
- Config lives in the app's env, `config :<app>, <Capability>`, secrets as
  `{:env, "NAME"}`. `mix datumo.capability.install <Capability>` writes it
  for dev, test and prod.
- `mix datumo.check` fails when a capability is used and not configured in
  this environment, when a decider or a view calls one, and when a pack
  requires a contract the installed capability doesn't have.
- Preflight refuses a used capability without config or with a variable
  unset; one configured off only warns. `Datumo.Health.status/1` shows each
  one's status; `/up` checks those with `live?/1`. `Datumo.App` starts their
  `children/1`. `Datumo.Capability.check/2` runs their network checks for an
  operator.
- Pack versions take `requires:` and `env:` (`Datumo.Pack.requires/2`,
  `Datumo.Pack.env/2`).

## 0.7.56 (2026-12-14)

The erasure ledger's mirror, tried against DigitalOcean Spaces from a
release.

- Datumo declares `:inets` and `:ssl`: the mirror's S3 client (`:httpc`)
  needs them, and a release left them out, so an app with `LEDGER_BUCKET`
  set crashed at start (`inets.app` not found). Mix and the tests have every
  OTP application, so they didn't show it.
- The S3 client sends `te: trailers`: `:httpc` sends an empty `te:` header
  otherwise, and Spaces' proxy answers 503 to it.
- `bin/activate` counts only the restarts after its own: systemd's
  `NRestarts` counts since the unit was loaded, so an earlier failed deploy
  made the next one give up at once.

## 0.7.55 (2026-12-14)

Fixes from moving NAMU onto the recipe.

- `Datumo.Drill` puts the store at the path FACT recorded and, when the
  app's `:fact_path` is another one (a symlink on the server), makes the
  same symlink. Before, a store reached through a symlink failed the drill.
- `mix datumo.deploy.setup` names the repo for `gh` (`-R owner/repo`, from
  `GH_REPO` or the `origin` remote): `gh` can't tell it from a remote that
  uses an ssh host alias (`git@github-work:owner/repo.git`), and setup
  crashed. A `gh` failure now says what failed.

## 0.7.54 (2026-12-14)

One deploy user per app.

- `mix datumo.deploy.setup` makes `<app>-deploy` (was one `deploy` user for
  every app on a server), allowed only that app's `bin/activate`; its CI key
  is `restrict`ed (no shell, no forwarding). With the shared user, one app's
  CI key could deploy another app on the same server.
- Run on a server set up by 0.7.51 to 0.7.53, setup moves the app's CI key
  (comment `<app> deploy (CI)`) from `deploy` to `<app>-deploy`, leaving
  other apps' keys where they are. The deploy workflow connects as
  `<app>-deploy`: run `mix datumo.gen.deploy --force` (or `--check`), then
  setup, then push.
- `deploy/before_build.sh`, when the app's repo has one, runs before the
  release is built, in the deploy and in the drill workflow: the app's own
  build steps (fetching binaries, files for `rel/overlays/`).

## 0.7.53 (2026-12-14)

The restore drill and pruning: backups proven every week, and kept in
bounds.

- `Datumo.Drill.run/2` (and `run!/2` for `bin/app eval`): checks a backup
  cut against its manifest, puts the store where the app keeps it, opens it
  with FACT, waits for the indexes and compares the event count with the
  manifest's. It refuses a machine that already holds the app's store.
- `mix datumo.gen.deploy` adds `.github/workflows/drill.yml`: every Monday
  (or by hand) a GitHub runner restores the latest restic snapshot to the
  server's paths, runs the drill, starts the app on it and waits for `/up`
  (not for models with personal fields: the ledger and the vault's secret
  aren't in a backup), then `restic forget --prune` with a retention
  (7 daily, 4 weekly, 12 monthly by default). The server isn't touched.
- `mix datumo.deploy.setup` sets the drill's GitHub secrets from the
  server's `backup.env` (asking first), piping them from ssh into `gh`.
- The release's `env.sh` adds `+fnu`: file names are UTF-8 even where the
  machine has no locale.

Tried against a real backup in DigitalOcean Spaces: restored, checked,
started.

## 0.7.52 (2026-12-14)

Fixes from the first real deploy (Ubuntu 25.10, nginx, certbot).

- The deploy user's sudo rule has no argument pattern (`activate`, not
  `activate *`): sudo-rs, Ubuntu's sudo from 25.10, refused every call with
  the trailing `*`. Setup now checks, as the deploy user, that
  `sudo -n bin/activate --list` works, and stops if it doesn't.
- A server's first deploy starts from the events lock the release carries
  (`priv/datumo/events.lock.json`), so events keep the dates they were
  first frozen; before, the server froze them all again with that day's
  date.

To pick these up on a server prepared with 0.7.51, update Datumo and run
`mix datumo.deploy.setup` again.

## 0.7.51 (2026-12-13)

The deploy recipe, end to end: an app made with `mix datumo.new` goes to a
VPS with one command, then every push to `main` deploys.

- `mix datumo.gen.deploy` (run by `mix datumo.new`, `--no-deploy` to
  skip; Phoenix apps for now) adds `rel/env.sh.eex` (the node on loopback),
  `.github/workflows/deploy.yml`, `deploy/README.md`, `plug Datumo.Health`
  in the endpoint, the endpoint listening on 127.0.0.1, and, when the model
  declares personal fields, the production `:personal` config (vault,
  ledger, `Datumo.Ledger.Mirror` when `LEDGER_BUCKET` is set, secret).
  `--check` says whether the files match this Datumo; `--force` rewrites
  them.
- `mix datumo.deploy.setup USER@SERVER --domain D` prepares a server
  (Ubuntu 24.04 or newer) over your `ssh`, safely again and again: a user
  and `/opt/<app>`, `.env` with a free port and new secrets (once), the
  systemd service (`ExecStartPre`: `Datumo.Release.setup` and `preflight`),
  `bin/activate`, `bin/backup` and its nightly timer, a `deploy` user
  allowed only `bin/activate`, with a new key for CI. The proxy is
  detected: nginx (a site with the WebSocket headers, then certbot) when
  the server runs it, Caddy when nothing listens on 80 and 443. Writes
  `deploy/server.env` and sets the GitHub secrets with `gh` (asking first).
- `bin/activate` (what CI runs): unpacks into `releases/`, checks the
  deployed events lock, switches `current`, restarts, waits for `/up` (90 s,
  or three failed starts), rolls back and shows the log on failure, freezes
  the new events when up, keeps five releases. Also `--rollback`, `--list`,
  `--lock`.
- `bin/backup`: `Datumo.Backup.run/2` in the running node, then restic to
  S3-compatible storage (`backup.env`), with an optional Healthchecks ping.
- `Datumo.Deploy` renders all of it from `priv/templates/deploy`; every
  file carries the Datumo version that wrote it.

Tested on Ubuntu 24.04 containers with systemd, one running nginx and one
empty (Caddy): setup, a deploy, a release that fails at start rolled back
in about 20 s, and a backup.

## 0.7.50 (2026-12-13)

The erasure ledger off the machine: losing the machine no longer loses the
record of who asked to be erased.

- `Datumo.Ledger.Mirror`: a ledger kept locally (any adapter, `local:`) and
  mirrored to S3-compatible storage (`remote:`). An erasure is written
  locally first and never waits for the network; the whole ledger then goes
  up as one object, one upload at a time, retried with backoff while the
  remote is down. It never uploads fewer entries than the remote holds: if
  the remote has more when it starts, it refuses to start (the local
  ledger was lost or restored from an old copy). `fetch/1` brings the local
  one back from the mirror; `status/1` says how far behind the mirror is.
- `Datumo.Ledger.S3`: put and get one object with AWS Signature Version 4,
  path-style, on `:httpc` and `:crypto` (no new dependency; checked against
  AWS's published example).
- `Datumo.Health.status/1` shows the mirror's status (`ledger_mirror:`);
  `/up` doesn't check it. The backup manifest records `erasures_mirrored`.
- `Datumo.Restore` refuses a ledger behind its mirror, and reads a mirrored
  ledger's local file; `Datumo.Release.preflight/2` checks the local file's
  place too.

## 0.7.49 (2026-12-13)

Backups that restore: a consistent cut of a running app, checked against a
manifest, and a restore that refuses what would break the app or bring back
erased people.

- `Datumo.Backup.run/2`, inside the running node
  (`bin/shop rpc 'Datumo.Backup.run(:shop, to: "/opt/shop/backup/cut")'`):
  holds every write for a moment, copies the store (without its indexes or
  lock; event records hard-linked), the vault and the folders in `config
  :shop, Datumo.Backup, folders: […]`, and writes `manifest.json`: event
  count, a digest of each part, the erasure ledger's entries at the cut. The
  ledger itself stays out of the cut. Refuses a store opened away from
  where FACT recorded it.
- `Datumo.Backup.verify/1`: checks a cut (wherever restic put it back)
  against its manifest.
- `Datumo.Restore.run/2`, with the app stopped: refuses a cut that doesn't
  verify, a store created at another path, a store whose lock is held, and
  an erasure ledger missing or with fewer entries than at the cut; then
  moves what's there aside (`<path>.before-restore-<time>`) and copies the
  cut in.
- `Datumo.Store.Fence`: every append (`Datumo.Store.append/3`) and every
  change to the vault (`Datumo.Vault`) passes through it; a backup holds it
  while it copies. Re-entrant, so a personal append (vault put, append,
  commit) is never cut in half. A write waiting over 30 s gets `{:error,
  :retry}`, which `Datumo.Decide` repeats. `Datumo.App` creates it.
- `Datumo.App` waits, before anything else starts, for FACT's indexes to
  hold every event (`:index_wait`, 60 s): FACT rebuilds them in the
  background on open, all of them after a restore, and a query before then
  misses events (seen in testing: 5 of 10 right after a restore). Also
  `Datumo.Store.Fact.await_indexes/2`.
- `mix datumo.store.copy` refuses a source store opened away from where
  FACT recorded it.

## 0.7.48 (2026-12-13)

The first part of the deploy recipe: what a deploy runs on the server, from
the app's release, without Mix.

- `Datumo.Release`: `setup/2` creates the store at the app's `:fact_path`
  unless it's there; `preflight/2` refuses to start when the store's path is
  relative, doesn't end in `/fact_db` or is too long for FACT's lock socket,
  when there's no store, when FACT recorded the store somewhere else than
  where the app opens it (a symlink to it is fine), and, when the model
  declares personal fields, when the personal layer isn't configured, its
  secret is missing or under 32 bytes, the ledger is inside the store's data
  folder, or the vault holds values with no ledger. `freeze_check/2` and
  `freeze/2` check and update a deployed events lock (`against:`, `to:`).
  Each raises listing every problem, so `bin/app eval` exits non-zero:

      bin/shop eval "Datumo.Release.preflight(:shop)"

- `Datumo.Health`: a Plug answering `GET /up` with `200 ok`, or `503` and
  the first thing missing (`store`, `runtime`, `personal`); nothing else in
  the body, `cache-control: no-store`. In the endpoint, before the router:
  `plug Datumo.Health, model: Shop.Model`. `Datumo.Health.status/1` gives
  each check as a map.
- `Datumo.App.whereis/1`: the running runtime of a model.
- `Datumo.Store.Fact.create/1` creates a store without Mix (`mix
  datumo.setup` and `mix datumo.store.copy` use it), and
  `Datumo.Store.Fact.recorded_path/1` reads where FACT recorded a store.

## 0.7.47 (2026-12-13)

What NAMU's one-time copy taught (its first in production).

- `mix datumo.store.copy` refuses a `--to` whose folder isn't named like
  `--from`'s database: FACT names a database after its folder, and the app
  opens it by that name, so a copy at `data/fact_db_2` would never be found
  (`--from data/fact_db --to data/copy/fact_db`). Its docs and closing
  message say FACT records the copy's absolute path: point the app at it
  (`:fact_path`, or a symlink), don't move or rename it.
- `Datumo.Store.Copy.with_fact/3`: opens the source, creates the target and
  closes both when the copy returns or raises (the task used to exit with
  both open).
- With `--adopt-personal`, the copy also records `personal_adopted` for the
  deployed types that became personal and have no events in the store
  (`Datumo.Freeze.unadopted/2`): nothing in the clear to move, but the
  freeze check asked for them. The report lists them under
  `"adopted_without_events"`.
- `Datumo.Store.Fact.database_id!/2` takes a database whose registry is
  named but has no table yet as "not ready" and waits, instead of crashing
  the caller (a processor crashed once at NAMU's boot).

## 0.7.46 (2026-12-13)

Personal values in retired events, and in events that hold a person's
value but not their id: both can now be adopted by the one-time copy.

- `retired` takes `event/2`'s `fields:`, `tags:` and `personal:`, so the
  personal values of a retired event's old records move into the vault
  (`mix datumo.store.copy --adopt-personal`) and read back like any
  other's. With its struct kept, they're checked against it and its
  `@derive`; a type string says its `fields:` and `tags:`, and
  `mix datumo.freeze --check` compares them with the lock (it had no shape
  to check before). A retired slice that produces the event says them
  there instead, once.
- A subject found by the value: `personal: [approved_by: [subject:
  {:account_id, :email}, purpose: :account]]`. When an event holds who
  acted by email but not their id, `Datumo.Store.Personal` looks the value
  up among the unique `email` claims of `account_id` when the event is
  appended (the same append's claims included), and keeps it under that
  subject, so erasing the account forgets it too. A value nobody holds is
  forgotten on the spot: the event stores the field's `forgotten:` value.
  The model checks some event declares that field unique for that subject.
- `personal_adopted` takes `fields:`, written by the copy: each field it
  moved into the vault must stay personal (its records hold a reference).
- The copy refuses to adopt a type whose tags the model doesn't know
  (`{:tags_unknown, types}`) instead of dropping them all, reads a
  chapter's type-string contract events' declared tags, and reports the
  values it forgot because nobody held them (`"forgotten_unheld"`).
- `Datumo.Freeze.contracts/1` no longer calls `spec/0` on a type string a
  retired slice produces.
- `mix datumo.gen.personal_field --adopt` declares a field of a frozen
  event personal: a live one, a retired slice's (a `produces` gives the
  event up for an `event` entry) or a `retired` line. A tag built from the
  field is dropped, as the copy drops it. When the model doesn't declare
  the event's fields, they're written from its struct (or the lock, for a
  type string), typed by the reference model or `--type field:type`.
  `--subject account_id.email` finds the subject by the value; `--type`
  takes `array:string` for `{:array, :string}`.
- `mix datumo.freeze --check`: a deployed type that gains a personal field
  and drops the tag built from it is told to adopt it (the copy drops the
  tag), not to retire it.
- Not changed: `Datumo.Store.Personal.erase/3` keys a subject as given,
  without the trim and downcase `lookup/3` applies to values. Subjects are
  ids; normalising them would re-key existing vaults.

## 0.7.45 (2026-12-12)

The one-time copy: a store into a new one, and personal values deployed
in the clear moved into the vault.

- `mix datumo.store.copy --from PATH --to PATH` copies every event of a
  FACT store into a new one, in order, with the app stopped, and checks
  the copy event by event. Each event keeps its old id and position in its
  metadata (`"copied_from"`), and its time (`"recorded_at"`, from the old
  store's when it had none). FACT's own genesis event isn't copied. The
  report (`<to>.copy.json`) holds no personal data. `Datumo.Store.Copy`
  does it against the `Datumo.Store` contract.
- `--adopt-personal` (with `--vault`, `--ledger`, `--secret-env`): the
  personal values old records hold in the clear go to the vault through
  `Datumo.Store.Personal` (unique ones claimed; two holders of one stop
  it), those events lose the tags the model no longer gives their type,
  erasures and restrictions in the ledger are applied again, and the model
  records `personal_adopted "Type", on: <date>`. Without it, a value in the
  clear stops the copy.
- The events lock records each type's personal fields (`"personal"`, for
  types frozen from now on; an entry without it had none).
  `mix datumo.freeze --check` refuses a deployed type that gains personal
  fields unless it's `personal_adopted` (which may then drop the tags on
  them), and one that loses a personal field.
- `personal_adopted` is checked (a type with personal fields, once, `on:`
  a date) and carried in the JSON model; a removed pack's `retired:` is
  now carried there too.
- `Datumo.Store.Personal` leaves a value that is a vault reference as it
  is, and gains `reapply/1` (the ledger again).
- `datumo_new` 0.7.45: depends on Datumo 0.7.45.

## 0.7.44 (2026-12-12)

Living with a pack: what a new version changes, taking a slice over,
removing it, and holding a pack's releases still.

- `mix datumo.pack.diff Pack [--to N]`: the slices a newer model version
  adds, removes or changes, the hooks it asks for, and the slices the app
  took over that it must port by hand.
- `mix datumo.pack.eject Pack "Slice"`: the slice becomes the app's. Its
  entry joins `model.ex` with its name kept (nothing served or stored
  changes), its `access:` moves with it, its leaves are copied into the
  app (`<App>.<Pack>.…`), and the `pack` line gets it in `except:`. Its
  events stay the pack's. It names the copied calls to the pack.
- `mix datumo.pack.remove Pack`: the `pack` line gets `retired: <date>`.
  Its slices become tombstones, nothing of it runs, no hook is asked for,
  and the app's views of its events still check and read.
- For pack authors: `mix datumo.pack.lock` writes `priv/datumo/` (each
  released model version as apps see it, and its event types, as
  `Datumo.Freeze` does); `mix datumo.pack.check` fails when one changed or
  is gone. `datumo_erasure`'s CI runs it.
- A model version may ask for its own hooks: `{2, Model.V2, hooks: [...]}`.
  An app on an older version isn't asked for them.
- `datumo_new` 0.7.44: depends on Datumo 0.7.44.

## 0.7.43 (2026-12-12)

Restricted personal data: kept, but read only for its purpose.

- `Datumo.Store.Personal.restrict(model, subject, purpose)` (GDPR Art.
  18): until erased, the subject's values for the purpose read as
  forgotten to every decider, processor, subscription and view, except the
  read models that declare the purpose: `read_model Mod, reads_purposes:
  [:contracts]`. Through the model, `Datumo.Entry`, the processors' to-do
  views and the inspector. Unique claims hold while restricted.
- With a ledger, a restriction is recorded there too and applied again
  when the layer starts, like an erasure; erasing ends it.
- `Datumo.Vault` gains `restrict/3` and `restrictions/1` (Files keeps them
  in `restricted/<subject_key>`, Memory in its process). A third-party
  vault adapter must add them.
- `reads_purposes:` is checked against `personal_purposes`, and carried in
  the JSON model.
- `datumo_erasure` 0.2: model version 2 restricts each deferral
  ("Restrictions to apply", "Restrict", `ErasureRestricted`). Version 1
  doesn't change: an app restricts when it raises `version: 2`.
- `datumo_new` 0.7.43: depends on Datumo 0.7.43.

## 0.7.42 (2026-12-12)

Erasure, kept through restores; the first pack, `datumo_erasure` 0.1.

- `Datumo.Ledger`, with `Datumo.Ledger.Files` (JSON lines, synced before
  it returns) and `Datumo.Ledger.Memory`. With `personal: [ledger: …]`,
  `Datumo.Store.Personal.erase/3` records each erasure there first, and the
  layer erases every entry again when it starts, before `Datumo.App`
  starts anything else: a vault restored from an older backup can't bring
  a forgotten person back. Keep the ledger off the backups.
- Every event Datumo writes records when (`"recorded_at"` in its
  metadata): a retention period may run from it.
- A purpose may say why the data is kept: `purpose :eudr, retain: {5,
  :years}, ground: "EUDR Art. 12"`.
- Packs: a pack's automation names its to-do view in the namespace (its
  read model and processor names are namespaced too); a pack module may
  define `problems/2`, its own checks of the app's model for `mix
  datumo.check`; `Datumo.Pack.model/1`, `app_model/1` and `audit/2`.
  `Datumo.Model.Test`, `datumo.check` and `Datumo.Verify` register the
  model's packs, so their scenarios run in the app.
- A scenario's `given` map may carry `metadata:`.
- `datumo_erasure` 0.1 (in this repo, `packs/erasure`): request, extend,
  refuse, the to-do list, the erasing automation and the record, as a
  pack. Deferrals end when the purpose's period does, read from the app's
  events. See its README for what stays with the app.
- Restricting deferred data to the read models that declare its purpose
  moves to 0.7.43.
- `datumo_new` 0.7.42: depends on Datumo 0.7.42.

## 0.7.41 (2026-12-12)

Packs: a whole capability brought into an app's model by one line. Nothing
changes for an app that uses none.

- `use Datumo.Pack` declares a pack: its `namespace:` (`owner.pack`), its
  model `versions:` (each a model module, `use Datumo.Model`), the
  `options:` an app may set, and the `hooks:` the app writes.
- `pack Mod, version:, hooks:, labels:, access:, except:, <settings>` in
  the app's model: the pack's chapters join the model when it compiles,
  its slices named `<namespace>/<name>` and marked with `pack` and the
  app's `label`. The line is checked: the version, the settings and their
  types, the hooks module and its functions, what `labels:`, `access:`
  and `except:` name, and one namespace per pack.
- A pack's event types and tags must start with its namespace.
- `Datumo.App` registers the packs: `Datumo.Pack.settings/1`,
  `Datumo.Pack.hook/3`.
- `mix datumo.check` names the hooks still raising `Datumo.NotWritten`; a
  pack's slices aren't shape-checked in the app (they're the pack's code)
  and `datumo.validate` doesn't ask the board for them.
- The JSON model carries `packs`, and each pack chapter, slice and element
  its `pack` mark and `label`.
- `mix datumo.pack.install Pack --set name=value [--version N] [--hooks M]`
  writes the `pack` line and a hooks module with each hook unwritten, and
  prints what's left to do.
- `Datumo.Store.Conformance` checks dotted (namespaced) types and tags.
- `usage-rules/packs.md`.
- The erasure chapter is the first pack, `datumo_erasure`, in 0.7.42.
- `datumo_new` 0.7.41: depends on Datumo 0.7.41.

## 0.7.40 (2026-12-12)

Personal values kept out of the events. Nothing changes for an app that
declares no `personal:` field.

- `Datumo.Store.Personal` wraps the app's store: a declared personal value
  goes to a vault and the event holds `%{"$personal" => ref}`; reads and
  subscriptions put it back, and an erased one reads as its `forgotten:`
  value. Start it with `Datumo.App`'s `personal: [vault: …, secret: …]`
  (required once the model declares a personal field); the model's
  `execute/3`, `read/3` and the processors use it with no other change.
- `Datumo.Vault`, with `Datumo.Vault.Memory` and `Datumo.Vault.Files` (a
  directory of files named by keyed hashes, written atomically). Values are
  written pending and committed after the append; a sweeper drops what a
  failed append left, and the first sweep after a start commits what a
  crash left behind.
- `unique: true`: the value is claimed for its subject (per subject and
  field: `user_id.email`) before the append; another subject's claim
  refuses it with `{:error, :email_taken}`. `Model.lookup(:email, value)`
  finds the holder. `Datumo.Scenario.decide/4` and the model's scenarios
  refuse the same way, from the `given`.
- `Datumo.Store.Personal.erase(model, subject, purpose)` forgets a subject's
  values for a purpose and frees its claims. The erasure chapter that calls
  it, and re-applies erasures after a restore, is 0.7.41.
- `Datumo.Decide` refuses (`{:error, :personal_data_unprotected}`) to write
  an event with personal fields to a store that doesn't keep them out.
- `Datumo.Store.Conformance` runs through the layer too.
- `datumo_new` 0.7.40: depends on Datumo 0.7.40.

## 0.7.39 (2026-12-12)

A served view whose scenarios pass while its endpoint answers wrongly is
refused.

- A view with `access` is read over HTTP and MCP with the request's params
  (a map of strings, or `nil`). When one of its scenarios reads it with
  anything else (`read "m1"`, a date, atom keys) and its read model has no
  `args/1`, `mix datumo.done` and `mix datumo.check` say so, with the
  `args/1` to write (`Datumo.Gen.Status.served_args/1`). To-do views
  (no `access`) aren't served and aren't checked.
- The IDE's inspector reads `key=value` without `args/1` as the web does:
  string keys and values (it made atom keys).
- `usage-rules/slices.md`: served views and `args/1`, with its clause for
  no params.
- `datumo_new` 0.7.39: depends on Datumo 0.7.39.

## 0.7.38 (2026-12-12)

Personal data in the model, and the store contract fixed. Nothing in your
app has to change until it declares personal fields.

- `event … personal: [email: [subject: :user_id, purpose: :account,
  unique: true]]`: which fields hold a person's data, whose, why, and
  (`forgotten:`) what they read as once erased. `personal_purposes do
  purpose :account, erase: :on_request; purpose :eudr, retain: {5, :years}
  end` declares the purposes. The model checks the subject is a
  non-personal field, every purpose is declared, a non-string field says
  its forgotten value, `unique:` is on a string, and **no tag is built from
  a personal field**. `Datumo.Model.personal/1`; the JSON model and
  `Model.diff/2` carry them. Keeping the values out of the store is 0.7.39.
- `@derive {Datumo.Event, …, personal: [...]}` keeps those fields out of
  `inspect/1`; the model checks it agrees with `personal:`.
- `mix datumo.gen.personal_field UserRegistered email --subject user_id
  --purpose account [--unique] [--forgotten v] [--erase-on-request |
  --retain 5:years [--from field]]`. A frozen event or a tagged field
  refuses.
- `Datumo.Store`'s contract is fixed and tested: `Datumo.Store.Conformance`
  (`use` it in an ExUnit module with `store: …`) runs against FACT and
  Memory, and is what another adapter (UmaDB, a Postgres store) passes.
- `usage-rules/events.md`: personal data.
- `datumo_new` 0.7.38: depends on Datumo 0.7.38.

## 0.7.37 (2026-12-12)

Guidance only. Nothing in your app has to change.

- `usage-rules/slices.md`, from building a library app slice by slice with
  an agent: a joined query's decider folds by the entity's id and picks in
  `execute/2`; a list view's state is a list of row maps from `[]`, changed
  by id through a helper module; an argument the tags can't narrow by
  (`today`) is filtered in `project/2`.
- `datumo_new` 0.7.37: depends on Datumo 0.7.37.

## 0.7.36 (2026-12-11)

Events before their producer. Nothing in your app has to change.

- An `event` in a chapter, outside any slice, is an event of the model whose
  producing slice isn't built yet: part of the contract like any other.
  Scenarios may be given it and views may read it, so slices can be built in
  any order. With a module (`Slices.AddBook.BookAdded`, in its future
  producer's folder) its `fields:` and `tags:` are checked against the
  struct; a type string is an event brainstormed before its producer is
  known. Each is said once, and never also produced, `produced_elsewhere` or
  `retired`. It isn't frozen: it was never written.
- `mix datumo.gen.event --chapter "Lending" "BookAdded …" [--by "Add book"]`
  puts one in the contract, or changes it while no slice produces it.
- `gen.state_change`/`gen.automation`: a slice that produces an event of the
  contract takes it over: the entry moves into the slice, the module and its
  file stay. Other fields, tags or module are refused.
- `gen.state_view --reads` finds the module of an event of the contract.
- `Datumo.Model.contract_events/1`; the JSON model carries a chapter's
  `events`; `Datumo.Model.diff/2` compares them with the reference; the
  inspector, `mix datumo.verify` and the IDE's status bar list them.
- `datumo_new` 0.7.36: depends on Datumo 0.7.36.

## 0.7.35 (2026-12-11)

Guides. Nothing in your app has to change.

- Three guides on HexDocs: **The Datumo Way** (the doctrine), **Building
  Courses** (a domain with a rule over two things, a waitlist and an
  automation, from `mix datumo.new` to HTTP, MCP and a frozen event) and
  **Fifteen minutes** (the timed tour).
- Usage rules: a decision over two things reads both with `join/1`; a
  decider or view adds an `apply_event/2` clause for each other slice's event
  it reads.
- `datumo_new` 0.7.35: depends on Datumo 0.7.35.

## 0.7.34 (2026-12-11)

A command's fields the server fills, in the model. Nothing in your app has
to change.

- The model says which of a command's fields the server fills and which may
  be left out, as an event says its tags:
  `command M, fields: [...], generated: [:loan_id, :lent_at], optional: [:note]`.
  The model checks them against the command's `use Datumo.Command,
  generated: …, optional: …`, the JSON carries them, and `Model.diff/2`
  compares them with a reference that says them.
- Generators: a command field marked `:generated` or `:optional`
  (`loan_id:string:generated`) goes into the model and the command, and a
  generated field gives the command a `generated/1` leaf, listed by `mix
  datumo.leaves`. `mix datumo.gen.fields` takes the same marks. A `:tag` on a
  command, or `:generated` on an event, is refused.
- `datumo_new` 0.7.34: depends on Datumo 0.7.34.

## 0.7.33 (2026-12-11)

Guidance for agents, pinned by `mix.lock`. Nothing in your app has to change.

- `usage-rules.md` and `usage-rules/*.md` ship in the package: who writes
  what (the generators, a person, the agent: only the leaves), the three
  kinds of slice and their leaves, scenarios, generators, and why a deployed
  event never changes. In an app they're in `deps/datumo/`, at the locked
  version. They follow the `usage_rules` package's layout.
- `mix datumo.agents` writes Datumo's block in `AGENTS.md`, inside the
  `usage-rules` region Phoenix writes, or in a new file; run again, it
  replaces only the block. `--check` fails while the block is out of date.
  `mix datumo.install` writes it too.
- `datumo_new` 0.7.33: `AGENTS.md` with the block. With Phoenix it goes into
  the file `mix phx.new` writes; without, `AGENTS.md` is Datumo's alone.
  `--no-agents` leaves both out (it passes `--no-agents-md` to `phx.new`).
- A slice module that fails to compile now shows its own error. Before, the
  model stopped the build first with "X doesn't exist" and the real error
  (an unaliased struct in a decider, say) never printed. When a module the
  model names is in the build but can't finish compiling, the model steps
  aside and checks again once everything has compiled. A module that truly
  doesn't exist is still the model's error.

## 0.7.32 (2026-12-11)

A new app in one command. Nothing in your app has to change.

- `datumo_new`, a Mix archive released with Datumo (same version):
  `mix archive.install hex datumo_new`, then `mix datumo.new library`. The
  app has the FACT store, an empty model, an identity to start from, the
  scenarios and the architecture rules as tests, an empty events lock, the
  aliases, CI (`mix test`, `mix datumo.check`, `mix datumo.freeze --check`),
  and Phoenix with `Datumo.Web` at `/api` and `Datumo.MCP` at `/mcp`.
  Phoenix's own files come from `mix phx.new … --no-ecto --no-mailer
  --no-dashboard`. `--no-phoenix` makes a supervised app serving the
  transports with Bandit; `--no-web`, `--no-mcp`, `--no-ci` leave them out.
  The made app compiles without warnings and its tests pass, with Phoenix,
  without, and without transports (the archive's integration tests).
- `mix datumo.install` adds what it lacked: `model:` in the rules config,
  `test/<app>/model_test.exs`, an empty events lock, and the store in the
  model.
- The first slice generated into a model without `alias <App>.Slices` adds
  it (after the `use`), so a new app's empty model has no unused alias.
- A slice generated without `--access` says no transport serves it.
- Datumo compiles as a dependency without warnings when the app has no
  Bandit, or doesn't start `:public_key`.

## 0.7.31 (2026-12-11)

Changing a slice that exists, through generators. Nothing in your app has to
change.

- `mix datumo.gen.event "Lend book" "LoanRefused …"`: another event a state
  change or an automation produces, in the model and its module.
- `mix datumo.gen.fields LendBook due_on:date`: fields for a command (its
  `embedded_schema`) or an event (its `defstruct`, and `@derive` for `:tag`
  fields), in the model too. A frozen event refuses: a new fact is a new
  event type.
- `mix datumo.gen.reads "Loans" LoanRefused`: another event a view reads, with
  an `apply_event/2` clause for it that raises `Datumo.NotWritten`.
- `mix datumo.gen.scenario "Lend book" "…"`: a draft scenario with the
  command's example values, to write.
- `mix datumo.deprecate` writes `status :deprecated` (dates); `mix
  datumo.retire` makes the slice a tombstone, declares `retired` the events
  no live slice produces (`--because`), and deletes its files but its
  events'. A view an automation works can't be retired first.
- They edit the files in place, the way `mix format` prints them (comments
  and leaves kept), and write nothing unless every check holds.
- The shape check counts a command's `generated/1` (the fields the server
  fills) as a leaf, like `changeset`.
- Golden files of the generators' output (`test/fixtures/gen`). The lending
  library app, rebuilt from nine generator calls, has the same files as the
  hand-written one, the same events, and the same commands but for the
  server-filled fields; its hand-written code passes `mix datumo.check`.

## 0.7.30 (2026-12-11)

Slice generators. The generators write everything about a slice that can be
derived; what can't is left to write, and checked. Nothing in your app has to
change.

- `mix datumo.gen.state_change`, `mix datumo.gen.state_view` and
  `mix datumo.gen.automation` add a slice to the model (fields and tags
  included, in its chapter or a new one) and write its files: command,
  events, decider, read model, processor, scenarios. Elements are given as
  `"BookLent loan_id:string book_id:string:tag"`. They write nothing when the
  slice's name, an event type or a file exists, or a read or to-do list
  isn't in the model.
- What can't be derived raises `Datumo.NotWritten` (new): a decider's, a read
  model's and a processor's functions.
- `scenario "…", draft: true do`: a scenario nobody has approved. The
  generators write the happy path that way, guessed from the fields. It runs
  like any scenario; the model and its JSON carry `draft`.
- `mix datumo.leaves [slice] [--json]`: the leaves left and each scenario's
  result.
- `mix datumo.done slice [--since REF]`: scenarios (none a draft) pass, no
  leaf left, the generators' shape apart from the leaves (`Datumo.Gen.Shape`),
  the rules in its folder; with `--since`, nothing changed outside the
  slice's folder, nor the model, nor the scenarios.
- `mix datumo.check`: drafts, unwritten leaves and shape for every slice, for
  CI. Slices without fields in the model are listed, not checked.
- `.formatter.exs` exports `scenario/3`.

## 0.7.29 (2026-12-11)

Fields in the model, the first step of phase F (generators). Nothing in your
app has to change: a model without fields behaves and prints as before.

- `command Module, fields: [book_id: :string, …]` and a new
  `event Module, fields: […], tags: […]` inside a slice (it adds the event
  to `produces`, which still works).
- Declared fields and tags are the truth and the code must follow, checked
  when the model compiles: a command's schema fields and their types (names
  only for a plain struct), an event's struct keys, its `@derive
  {Datumo.Event, tags: …}`. Unknown options, unknown types, fields that
  aren't a keyword list and fields declared twice are errors too.
- Types are Ecto's: `:string`, `:integer`, `:float`, `:boolean`,
  `:decimal`, `:date`, `:time`, `:utc_datetime`, `:naive_datetime`, `:map`
  and `{:array, type}`.
- The model JSON: a model with fields is version 2 (`"fields"`: a list of
  `{"name", "type"}`, arrays as `"array:string"`); one without stays version
  1. `from_map/1` reads both, and refuses fields in a version 1 file.
- `Datumo.Model.diff/2` compares fields when both the model and the
  reference declare them.
- `produces` adds to a slice's events instead of replacing them.
- `.formatter.exs` exports `event`.

## 0.7.28 (2026-12-10)

Deprecated and retired slices. Nothing in your app has to change: a slice
without `status` behaves as before.

- `status :deprecated, since: ~D[…], sunset: ~D[…]` (dates optional): the
  slice runs as before and is marked wherever it's seen: `Deprecation` and
  `Sunset` headers on the web, `deprecated: true` in OpenAPI, the MCP tool's
  description, a log warning on its first call after boot, a badge in the
  IDE, and `mix datumo.verify`, which warns once `sunset` has passed.
- `status :retired, since: ~D[…]` makes the slice a tombstone in its
  chapter: its name, kind and `produces`, nothing else (anything more is a
  compile error).
  - `Datumo.Model.slices/1` leaves tombstones out, so they aren't served,
    started or verified. `tombstones/1` and `all_slices/1` are new.
  - A call to one gets `{:error, :retired_slice}`: 410 on the web, "retired
    tool" on MCP. An unknown name is still `:unknown_slice`, 404.
  - Its name is reserved: no other slice may take it.
  - Each event it produced is produced by a live slice or declared
    `retired "X", because: …`, so its struct can't be deleted.
- `Datumo.Processor.automation/2` carries the model (`model:`), and a
  processor refuses to start, wherever it's started from, for a retired
  slice (`{:retired_slice, name}`) or an automation map that doesn't carry
  its model (`{:no_model, name}`).
- The freeze check compares the full shape of every retired event whose
  struct is kept (`retired Module, …`, or produced by a tombstone). Only
  string types stay name-only.
- New rule `:retired_slices`: a tombstone's folder keeps only its events.
- `Datumo.Model.diff/2` doesn't compare tombstones, and says "retired in the
  model, still to be built in the reference" for a retired name the reference
  still has.
- `mix datumo.verify` (and `Datumo.Verify.lifecycle/2`, the JSON's
  `lifecycle`) lists deprecated and retired slices, which live views still
  read each retired event, and the views that read only retired events.
  None of it fails the run.
- The IDE greys tombstones (events only) and tags deprecated slices.
- `.formatter.exs` exports `status` and `retired` (missing since 0.7.25), so
  `import_deps: [:datumo]` formats them without parentheses.

## 0.7.27 (2026-12-10)

Docs and package metadata only; nothing in your app changes.

- The package description and the README's opening now say what Datumo is
  for: an Elixir framework for building information systems, with Event
  Modeling and event sourcing built in. The README lists what 1.0 stands for.

## 0.7.26 (2026-12-09)

- `retired "X", because: :dropped`: an event whose behaviour was taken out
  with nothing in its place (its slice is gone, and no new event records that
  fact). `mix datumo.freeze --report` counts them apart from `:fields`,
  `:tags` and `:meaning`, so those still say how often a deployed event had
  to give way to a new one.
- `mix datumo.freeze` gives its shape to a type frozen by name only (in
  `produced_elsewhere` when it was frozen) once a slice produces it. Before,
  the entry kept no shape and the check never covered the type.

## 0.7.25 (2026-12-09)

- `replaced "Old", by: "New", because: …` becomes `retired "Old", because:
  :fields | :tags | :meaning`: a deployed event no slice produces any more,
  and why. Which event took its place isn't recorded in the model (that's
  the board's to show, where the new one is designed), so there's no `by:`.
  `Datumo.Model.Replacement` is now `Datumo.Model.Retirement`, the model's
  `replaced` is `retired` (also in `to_map/1`), and `mix datumo.freeze
  --report` counts retired events. `replaced` was published a few hours
  earlier, in 0.7.24, and nothing used it.

## 0.7.24 (2026-12-09)

- **Deployed events are frozen.** `mix datumo.freeze` writes the events
  lock (`priv/datumo/events.lock.json`, `Datumo.Freeze`): for each event
  type, its field names (the union of every struct with that type) and its
  tags with their paths. The new rule `:frozen_events`
  (`Datumo.Rules.FrozenEvents`) fails on any change to a frozen event: a
  field removed, renamed or added, a tag added, removed or taken from another
  path, a frozen type the model no longer knows. Its message gives two ways
  out: undo the change, or add a new event. It can't be `pending` or `off`.
  Without a lock it passes: an app takes it on by freezing once.
- `mix datumo.freeze --check [--against <lock>]`, a deploy gate: compares the
  code with the lock of the commit that's running. `--report` counts the
  replacements.
- `replaced "Old", by: "New", because: :fields | :tags | :meaning` in the
  model: a record of which event took a deployed one's place, and why. The
  old type stays known to the model, like `produced_elsewhere` (views may read
  it by name). It doesn't widen any query.
- `Datumo.Event`'s `spec/0` also returns each tag's path (`paths`).
- `freeze_lock:` in `Datumo.Rules`' config, for another lock path.

## 0.7.23 (2026-12-09)

- **A request limit for `Datumo.Web` and `Datumo.MCP.Plug`:**
  `rate_limit: [per_minute: 120, anonymous_per_minute: 30]`. A caller with
  an actor is counted by who it is (its `audit/1`), wherever it calls from;
  one without, by `conn.remote_ip`. Over the limit: 429 with `Retry-After`
  (`{"error": "rate_limited"}`, or JSON-RPC error -32002 over MCP). MCP
  counts a request before it gets its 401, so trying tokens is limited too.
  Without the option nothing changes.
- `Datumo.RateLimit`: the counts, one minute at a time, in memory on the
  node. `Datumo.App` starts it; an app that serves the model without
  `Datumo.App` adds it to its supervision tree. Behind a proxy,
  `remote_ip` is the proxy's unless the app sets the real one, so all
  anonymous callers share one count: limit each address at the proxy too.
- `Datumo.Web` asks `identify/1` once per request, for every route.

## 0.7.22 (2026-12-08)

- **The IDE's Inspect lens.** With `mix datumo.ide --node`, select a view
  (or pick one from the chapter's list) and read it as the running app
  serves it now, with the arguments you give: query params when its read
  model has `args/1` (as its web route takes them), otherwise an id, a
  `key=value` map, or nothing. It reads as the system, so no actor's scope
  applies, and shows the arguments it used and how long the read took.
- `Datumo.Inspector.view/3`: the read behind it. Of the app's code it runs
  only the view's read model, a pure fold.

## 0.7.21 (2026-12-08)

- **The IDE's Live lens.** `mix datumo.ide --node app` (and `--cookie`)
  attaches the IDE to the running app: each event on the canvas shows how
  many of its type the store holds, each processor its to-do list, rows in
  flight, rows waiting and rows it gave up on (a processor in the middle of a
  long pass shows as busy, not waited for); selecting an event lists the
  last ones of its type. The status bar says which node it's attached to.
- `Datumo.Inspector`, what the IDE calls on the app's node over
  distribution: `snapshot/1` and `events/3`. It only reads, and runs none of
  the app's code: counts come from FACT's type index without reading the
  events; an automation's numbers from its processor's last pass.
- `Datumo.Processor.status/2`: what a processor saw on its last pass (to-do
  rows and when), with its rows in flight, waiting and parked.

## 0.7.20 (2026-12-08)

- **The IDE as a canvas.** `mix datumo.ide` now shows each chapter as a page
  you pan and zoom (wheel, drag, `F` to fit), laid out from the model: a
  column per slice over the who / information flow /
  events lanes; commands, events, views and processors as cards with their
  fields (a command's types from its schema, `#` an event's tags, `◆` the
  fields the server fills); far out, names only. A chapters → slices tree on
  the left; a lens rail on the right (**Model**, **Verify**); a status bar
  with the verification. Selecting a node or a slice dims all but it and its
  neighbours and opens its card. An event a view reads from another chapter
  is a portal that goes there. `⌘K` searches chapters, slices, commands,
  events and views. The URL keeps the chapter, the selection and the lens.
  Rendered in Elixir with one hand-written script and
  stylesheet in `priv/ide` (no framework, no build step). It never edits.
- Running a task that needs a model inside Datumo itself says so.

## 0.7.19 (2026-12-08)

- **`Datumo.Verify`: the code checked against the model**, the source of
  truth. Runs every slice's scenarios in memory through the production
  queries (each passes or fails with why), lists the slices without
  scenarios, and runs the architecture rules when given their
  configuration. `summary/1`, `ok?/1`, `to_map/1` for JSON.
- `mix datumo.verify [--json]`: fails when a scenario fails or a rule is
  broken; slices without scenarios are listed, not failed. Comparing with a
  reference model stays optional (`:reference_model`, `mix datumo.validate`).
- **`mix datumo.ide`: the IDE that ships with Datumo** (`Datumo.IDE`, a
  Plug): views, verifies and inspects the model, never edits it. The model's
  page with the verification on top (slices green, red or grey; failing
  scenarios with why; a verification page with the rules and the slices
  without scenarios), served on `127.0.0.1` with a one-time token (a cookie
  after the first visit) and only to requests addressed to localhost. It
  doesn't start the app. The page polls; polling recompiles what changed,
  and the page reloads when the model or the verification differ. A compile
  error shows until it's fixed. `/model.json` and `/verify.json` for tools.
- `Datumo.Model.Diagram.html/2` takes `verification:` (a `Datumo.Verify`
  report) and `head:`; a link to a slice's card opens its chapter.
- `Datumo.Model.Test.check` (arity 2 then; it takes the model first since 0.7.74): one scenario's outcome without raising.

## 0.7.18 (2026-12-08)

- **The model as pictures** (`Datumo.Model.Diagram`), computed from the
  model, never drawn: `html/2`, one self-contained page (no server, no
  JavaScript) with an index of the chapters and a page per chapter laid out
  as an event model (a column per slice over three lanes: who, the
  information flow, the events; arrows from a command to its events, from an
  event to the views that read it, from a view to the automation that works
  its to-do list), and each slice's card with its modules, where the events
  it reads come from, and its scenarios as given → when → then; and
  `mermaid/2`, a `flowchart` with a subgraph per chapter and slice. Both
  take `chapter:` (a name or a position).
- `mix datumo.model --format json|html|mermaid [--chapter …]`; JSON stays
  the default.
- `notebooks/model.livemd`: the same pictures in Livebook, from a running
  node, and its views read through the model as an actor.

## 0.7.17 (2026-12-08)

- **`datumo`, the command line** (`Datumo.CLI`, an escript: `mix
  escript.install hex datumo`). A client of a Datumo app's HTTP API and MCP
  server, with only Erlang: `datumo list` (the commands and views, and who
  may call each), `datumo call <command> key=value key:=json…`, `datumo read
  <view> key=value…`, answers as JSON on stdout. The app's URL and key come
  from `DATUMO_URL` and `DATUMO_TOKEN`, never from a flag. Exit status: 0
  done, 1 refused (409/422/404), 2 not allowed (401/403), 3 the app can't be
  reached or failed, 64 a wrong command line. TLS certificates are checked
  against the system's CAs.
- `datumo mcp`: a stdio MCP server for clients that only start local ones,
  each JSON-RPC line bridged to the app's MCP endpoint (`DATUMO_MCP_URL`, or
  `mcp` next to `DATUMO_URL`) with the token.

## 0.7.16 (2026-12-08)

- **`Datumo.MCP`: the model as an MCP server.** Each command and each view
  with an `access` is a tool named by its slug: a command's input is its
  fields (without the ones the server fills), its result the events
  written; a view is read-only, its input the read model's args, its
  result `{"view": …}`. `tools/list` gives only the tools the caller may
  call. A refusal, bad params, a forbidden call or an unreachable store is a
  tool error with `{"error": reason}`, so an agent can read it and try
  again. Every call goes through the model's entry, as a screen's does.
- `Datumo.MCP.Plug` serves it over Streamable HTTP, stateless: one JSON-RPC
  message per POST, answered as JSON (202 for a notification; no sessions,
  no server-sent events). The actor comes from `identify(conn)`, as in
  `Datumo.Web`; `require_actor: true` answers 401 with `WWW-Authenticate:
  Bearer` when there is none. A request with an `Origin` from another host
  (not in `origins:`) gets 403.
- `Datumo.Transport`: what the transports share (slugs, the slices that can
  be called, a command's JSON Schema, a view's args, events and errors as
  JSON). `Datumo.Web` and `Datumo.Web.OpenAPI` use it; nothing changes for
  them.

## 0.7.15 (2026-12-06)

- A read model can declare `visible?(view, actor)`: for a view of one record
  read by its id (a lot from the URL), whether the actor may see it. When
  false, the model's `read/3` returns `nil`, as for a record that doesn't
  exist, so nothing about it is revealed; `:system` sees everything.
  `Datumo.Web` answers 404 for a view that reads `nil`. The
  `:slice_contract` rule allows `visible?`.

## 0.7.14 (2026-12-06)

- A read model's `scope(actor)` works with args that aren't a map: merged
  over a map of args as before, it replaces anything else (a read model keyed
  by one id returns that id). Before, a scope on such a read model crashed.
- `access` is exported to the formatter (`import_deps: [:datumo]`), so the
  model writes `access :exportador` without parentheses.

## 0.7.13 (2026-12-06)

- **Fix (since 0.7.9): a view's `scope/1` could be skipped on its first
  read.** Optional callbacks were checked with `function_exported?/3`, which
  doesn't load the module; in an app started interactively (dev, test) the
  first read of a view whose read model wasn't loaded yet used the caller's
  args unscoped. The same check could miss `identify/1`, `audit/1`, a
  command's `generated/1` or `generated:` fields, `args/1`, and processor
  callbacks. Every optional callback is now checked after loading its module.
  Releases preload every module, so they were less exposed; upgrade anyway.
- `Datumo.Web` serves `GET /docs` with `docs: true`: a page (Scalar, pinned
  and checked with its SRI hash, loaded from jsDelivr) to read the OpenAPI and
  send requests to the running system. Off by default. Requests go straight
  to the API: Scalar's proxy, telemetry, cloud toolbar, AI agent and MCP are
  off, so a token typed in the page reaches only this server.

## 0.7.12 (2026-12-06)

- `Datumo.Web.OpenAPI`: the OpenAPI 3.1 description of a model's routes,
  built from the model, served by `Datumo.Web` at `GET /openapi.json`. A
  command's body is its fields with their Ecto types, required unless
  `optional:`, without the fields the server fills; its 200 lists the events
  its slice produces; its 409 lists the reasons its scenarios expect. Each
  operation says its `access` (`x-datumo-access`); `openapi:
  [security_schemes: …]` on `Datumo.Web` puts the schemes on every
  non-public operation. A view's query and answer are free-form.
- `Datumo.Command` exports its `optional:` fields (`__datumo_optional__/0`).

## 0.7.11 (2026-12-06)

- `Datumo.Web`: the model over HTTP, as JSON. A Plug, forwarded to from a
  Phoenix router (`forward "/api", Datumo.Web, model: MyApp.Model`) or served
  by Bandit (`{Datumo.Web, model: MyApp.Model, port: 4001}`). `GET /` lists
  the callable slices, each command with the fields a caller may send;
  `POST /commands/<slug>` and `GET /views/<slug>` go through the model's
  entry point, so a request is checked as a screen is. Slices without
  `access` aren't exposed. `plug` and `bandit` are optional dependencies:
  without `plug` the module isn't compiled.
- `Datumo.Identity` gains the optional `identify(conn)`: the actor from a
  request, or `nil` (only `:public` slices answer). A request is never
  `:system`.
- `Datumo.StateView` declares the optional `scope/1` and `args/1` (a request's
  query params as the read model's args); the `:slice_contract` rule allows
  `args`. A read model that defines `scope/1` with other `@impl true`
  callbacks now wants `@impl true` on it too.

## 0.7.10 (2026-12-06)

- `Model.execute/3` and `Model.read/3` return `{:error, :store_unavailable}`
  (and log why) when the store can't be reached: the model's `store:` raises
  while resolving it (FACT still booting), or the store's process exits
  during the call. Before, the caller crashed. A decider or read model that
  raises still raises.

## 0.7.9 (2026-12-06)

### Added

- The model is the app's entry point. `use Datumo.Model, store: …,
  identity: …` gives the model `execute(slice, params, actor)` and
  `read(view, args, actor)` (`Datumo.Entry`): find the slice by its board
  title, check its access, build the command, decide or read. A screen calls
  the model the way a transport will, and both are checked alike.
- `access` in the model: who may call a slice through the entry point
  (`access :member`, `access :public`). A slice without it can't be called
  that way. `mix datumo.validate` compares it with the reference when the
  reference has it. Automations act as `:system`, which passes every check.
- `Datumo.Identity`: the app's answer to "may this actor call this?"
  (`allowed?/2`) and "what do the events say about who caused them?"
  (`audit/1`). Datumo still doesn't authenticate.
- `use Datumo.Command, generated: [...]` and the command's
  `generated(actor)`: fields the server fills (ids, instants, the caller's
  own id). Through the entry point they're never taken from the params.
- A read model's `scope(actor)`: arguments that come from the caller and
  override the request's. `:slice_contract` allows it.
- `Datumo.Decide.execute/4` takes `metadata:`, stored with each event
  (`"event_metadata"`). The entry point writes the actor (`audit/1`), the
  slice and a correlation id; `Datumo.Processor` writes `"system"` and its
  automation. `Datumo.Store.Memory` keeps metadata as FACT does.

Nothing to change in an app: without `access`, `store:` or `identity:`
everything works as before.

## 0.7.8 (2026-12-04)

### Changed

- `Datumo.Model`: a processor runs one automation. Two automations naming
  the same processor module no longer compile. A processor that picks which
  of several commands to send is judging, and judging is a decider's: make it
  one command whose decider chooses between the outcome events. `Datumo.App`
  could not have started such a processor anyway (one process per module).

## 0.7.7 (2026-12-04)

### Added

- `Datumo.Processor`: a retry limit. A failed row is tried again after one
  sweep, then two, four… up to `:max_backoff` (default one hour). After
  `:max_attempts` failures (default 10; `:infinity` never gives up) the row
  is parked: logged as an error and not tried again until
  `Datumo.Processor.retry/2` or a restart. `Datumo.Processor.parked/1` lists
  the parked rows. A parked row stays in the to-do view, and nothing is
  written to the store: a failure the business must act on belongs on the
  board, as a fact the decider writes.

### Changed

- `Datumo.Processor`: a failed row is no longer tried again at every sweep.
  It waits longer each time, and with the defaults it is parked after ten
  failures (after about four hours with the default one-minute sweep).
  Set `max_attempts: :infinity` to keep retrying.

## 0.7.6 (2026-12-04)

### Fixed

- `Datumo.Processor`: the `pass/0` value lasts while the processor is busy.
  In 0.7.5 it was computed again every time a row ended and the next one
  started, so with `max_in_flight: 1` it ran once per row. Now it is
  computed when rows start and there is no value at hand, given to every
  row started while there is work in flight, and dropped when nothing is in
  flight and at every sweep.

## 0.7.5 (2026-12-04)

### Added

- `Datumo.Processor`: what every row of a pass shares. A processor may
  define `pass/0` and `work/2` instead of `work/1`; Datumo calls `pass/0`
  once per pass, only when there are rows to start, and hands its value to
  `work(row, pass)` for each of them (and once per `run_once/2`). For a
  costly input every row needs, such as a whole view to compare each row
  against. A processor that defines `work/1` and `work/2`, neither, or one of
  `pass/0` and `work/2` without the other no longer compiles.

## 0.7.4 (2026-12-04)

### Changed

- `mix datumo.install` sets an app up for `Datumo.App`: it creates an empty
  `lib/<app>/model.ex` (unless there is one), adds `Datumo.App` after
  `Fact.Supervisor` with that model and `fact_db/0`, and keeps it idle in
  tests (`config :<app>, Datumo.App, start?: false`). It no longer adds a
  `TaskSupervisor`: automations run as `Datumo.Processor`s. An app that has
  one keeps it.

## 0.7.3 (2026-12-04)

The runtime from the model, first part: automations. Nothing changes for an
app that doesn't use it.

### Added

- `Datumo.Store.subscribe/2`: the calling process hears of every event a
  query selects, appended after the call (`{:datumo_event, record}`). On FACT
  (a catch-up subscription from the end) and on `Datumo.Store.Memory`.
- `Datumo.Processor`: an automation slice writes `work(row)`, which does the
  effect and returns the command; Datumo reads the to-do view the model
  names, wakes on the events that view reads plus a slow sweep, limits the
  rows in flight, never runs a row twice at once, parks a failed row until
  the next sweep and logs its failure once, and decides the command with the
  model's decider. Optional `todo_args/0` and `key/1`.
  `Datumo.Processor.run_once/2` runs one synchronous pass, for tests.
- `Datumo.App`: a supervisor that starts a `Datumo.Processor` for every
  automation of the model whose processor uses it (`model:`, `store:`,
  per-slice `config:`, `start?:`). Hand-written processors are left alone, so
  an app moves them over one at a time.

## 0.7.2 (2026-12-02)

### Fixed

- `Datumo.Model.Test` keeps each test's name within the 255 bytes an atom
  holds: a longer scenario title (accents count two) is cut, with a hash of
  the whole title to keep it unique. The failure prints the full title.
- `:slice_isolation` also leaves out `<slice>_scenarios.ex`: the scenarios of
  a slice that shares its folder with another (one read model on two
  screens).

## 0.7.1 (2026-12-02)

A slice's scenarios become part of the model. Nothing changes for an app that
doesn't use them.

### Added

- `Datumo.Model.Scenarios`: a slice's scenarios in its folder (`scenario "…"
  do given / decide | read / expect end`), and `scenarios Module` in the
  model's slice. The model checks them when it compiles: the action fits the
  slice's kind, a decision is the slice's own command, `expect` names events
  the slice produces, `given` names events some slice of the model produces
  (or `produced_elsewhere`), names are unique.
- `Datumo.Model.Test`: `use Datumo.Model.Test, model: MyApp.Model` runs every
  scenario as a test, one `describe` per slice, through `Datumo.Scenario`.
- `%Datumo.Model.Scenario{}` (name, given, when, then, error) in
  `__datumo_model__/0` and in JSON (`"scenarios"`, `"scenarios_module"`);
  `diff/2` compares a slice's scenarios with the reference's when the code
  has them.
- The formatter knows `scenarios`, `scenario`, `given`, `decide`, `read` and
  `expect` (`import_deps: [:datumo]`).

### Changed

- `:slice_isolation` doesn't look at a slice's `scenarios.ex`: a scenario's
  `given` holds other slices' events, and the model checks them.

## 0.7.0 (2026-12-02)

Datumo knows only its own model, not the tool the model is drawn in. What
read eventmodelers.ai's `slice.json` moves to the build kit, which translates
that board into Datumo's model; another kit can translate another tool.
**Apps must change their config** (below), hence the minor version.

### Added

- `Datumo.Model.diff/2`: a model in code against a **reference model** (the
  same JSON, written by a translator), slice by slice, and the tags of each
  event the reference knows them for.
- Events in the model carry their `tags` (`Datumo.Event`'s names, sorted), in
  `__datumo_model__/0` and in JSON.
- The `:reference_model` rule and `reference:` in `config :my_app,
  Datumo.Rules`: the model in code matches the reference model. Without the
  file it passes. `mix datumo.validate` compares with the same reference
  (`--reference` overrides the config).

### Removed

- `Datumo.Model.Board`, `Datumo.Model.Generate`, `mix datumo.gen.model` and
  `mix datumo.model --board`: reading eventmodelers.ai's board and generating
  the model from it is the build kit's job.
- The rules `:board_model`, `:event_spec` and `:board_scenarios`, and the
  `board:` option. `:reference_model` does `:board_model`'s job and, with the
  tags, `:event_spec`'s; the kit checks the scenarios until they're part of
  the model.
- `copy_of` on elements and `status` on slices: board notions.

### Upgrading

In `config :my_app, Datumo.Rules`: drop `board:`; rename `pending:` and
`off:` entries for `:board_model` to `:reference_model`; drop those for
`:event_spec` and `:board_scenarios` (they're the kit's now); add
`reference:` with the path of the reference model the kit writes.

## 0.6.3 (2026-12-02)

### Added

- An automation the system starts. `todo :none` declares an automation with
  no to-do list: the system starts it (a seeder that runs when the app
  boots). Leaving `todo` out is still an error, so it's said, not
  forgotten. In JSON it's `"todo": false`. The board draws such an
  automation with no read model feeding its processor, and
  `mix datumo.gen.model` writes `todo :none` for it. On NAMU, «Registrar el
  riesgo del país» goes in: 151 of 152 built slices.

### Fixed

- "an automation needs …", not "a automation needs …".

## 0.6.2 (2026-12-02)

### Added

- One actor, one process. Processors the board draws under the same title in
  several automation slices are one actor: `mix datumo.gen.model` gives an
  automation with no `…Processor` of its own the one found in another slice
  with a processor of that title. On NAMU the Importador de Ficheros
  GeoJSON, the Normalizador de Geometría and the Comprobador de
  Geolocalización each run two or three slices; the model goes from 134 to
  138 of 153 built slices.

## 0.6.1 (2026-12-02)

### Added

- Copies on the board. An element drawn as a copy of one in another slice
  (`elementCopy: true`: the same read model on another screen, the same
  command from another page) keeps its original's slice title in the new
  `Datumo.Model.Element` field `copy_of`, and `mix datumo.gen.model` finds
  its code in that slice's folder. A copied read model drawn without its
  events reads what its original reads.
- Event types with no struct. A view may read a type no struct carries (the
  events of a retired slice, still folded; a slice not built yet) as a
  string, declared once in `produced_elsewhere`. The model refuses a type
  string not declared there. `mix datumo.gen.model` accepts one when the
  read model's source names the type, and declares it in
  `produced_elsewhere`; when the code doesn't name it the slice is skipped
  with the reason.
  On NAMU the generated model goes from 117 to 134 of 153 built slices; the
  19 left are code named differently from the board, and board drift.

## 0.6.0 (2026-12-02)

### Added

- `mix datumo.gen.model`: writes the app's `Datumo.Model` module from the
  board (`Datumo.Model.Generate`). Every slice the board has as `Done` whose
  modules are found by the build kit's conventions, and that passes the
  model's checks, is declared; the others are listed with the reason (a
  module that doesn't exist, an event type no struct carries, an
  automation whose to-do view was left out) and printed as the
  `:board_model` pending list. Events a modelled view reads whose producing
  slice was left out go in `produced_elsewhere`. `--dry-run` prints instead
  of writing.
  The conventions: a slice's folder is its title without accents,
  lowercased, other characters as `_` (`Datumo.Model.Generate.folder/1`); a
  command's module is the board's title when it's one CamelCase word, else
  its words joined (`"Abrir Lote"` → `AbrirLote`, `segment/1`).
  On the lending library it writes the model that was written by hand, slice
  for slice. On NAMU (153 built slices) it declares 117 and names the 36 that
  have drifted from the board.
- Datumo exports the model DSL's `locals_without_parens`, and
  `mix igniter.install datumo` adds `:datumo` to the app's `import_deps`, so
  `mix format` writes `state_change "Lend book" do`, not
  `state_change("Lend book") do`.

### Fixed

- `mix datumo.validate` counted every board slice; it now counts the built
  ones, the ones it compares.

## 0.5.1 (2026-12-02)

### Fixed

- The board comparison (`mix datumo.validate`, `:board_model`) expected every
  slice on the board, built or not. It now expects the slices the board has
  as `Done` (or with no status): a `Created` slice isn't built yet and an
  `Informational` one never will be. A slice the model declares that the board
  has under another status says so ("the board has it as Created, not Done").
  The same slice drawn twice, once `Done` and once `Created` in an older
  chapter, now counts once. Found trying the comparison on NAMU's board (261
  slices: 153 Done, 49 Created, 60 Informational).
- Board slices keep their `status` in the model (`%Slice{status: …}`, and in
  `to_map/1`).

## 0.5.0 (2026-12-02)

The event model moves into code: the first step of declaring an app by its
model rather than by conventions checked after the fact.

### Added

- `use Datumo.Model`: the app's event model in code, in the board's
  vocabulary: `chapter`, and `state_change` (`command`, `decider`,
  `produces`), `state_view` (`read_model`, `reads`) and `automation`
  (`processor`, `todo`, `command`, `decider`, `produces`) slices, named with
  the board's titles. Checked when it compiles, every problem at once with its
  chapter and slice: each module exists and is what its place says (a decider
  is a `Datumo.StateChange`, a read model a `Datumo.StateView`, an event
  derives `Datumo.Event`, a command is a struct); each slice has the parts its
  kind needs and none it doesn't; slice names are unique; every event a view
  reads is produced by a slice of the model or listed in `produced_elsewhere`;
  an automation's `todo` is a state view of the model.
- The model is data: `__datumo_model__/0` returns a `%Datumo.Model{}`;
  `Datumo.Model.to_map/1` and `from_map/1` give its JSON shape and back
  (`from_map/1` refuses unknown keys).
- `Datumo.Model.Board`: reads the board's `slice.json` files into a model
  (produced events, events read and to-do lists come from each element's
  dependencies) and `diff/2` compares it with the code's, slice by slice.
- `mix datumo.validate`: compiles the app and compares its model with the
  board; any difference not pending fails. `mix datumo.model` prints the model
  (or, with `--board`, the board's) as JSON.
- The `:board_model` rule (the tenth): the model declares every board slice
  as the board draws it. Configured with `model:` in `config :app,
  Datumo.Rules`; without it, it passes. Pending entries are slice names, so an
  app can move into the model slice by slice.

## 0.4.2 (2026-11-30)

### Fixed

- `Datumo.Store.Fact` read every event twice when FACT's tag or type index
  had duplicate lines, and a fold applied it twice. An indexer whose
  checkpoint was lost (a kill mid-write can leave it empty) or lagged behind
  its lines when the BEAM died re-indexes from there and appends lines it
  already had. FACT's own scan uses the index only as a set of ids and was
  immune; the adapter reads the index directly. It now keeps each event id
  once, in store order. Found studying FACT's recovery (NAMU's study notes,
  K8).

## 0.4.1 (2026-11-30)

### Fixed

- `mix datumo.setup` and `mix datumo.reset` read `:fact_path` from
  `config/runtime.exs` too. A mix task doesn't load `runtime.exs` (only
  `mix run` and the app's start do), and production sets the path there, so
  `MIX_ENV=prod mix datumo.setup` on a server used the relative default
  instead of `FACT_PATH`. It only worked when the deploy ran from the
  directory the default happened to point at. Nothing is put into the app's
  env: only the path is read.
- `mix datumo.setup` stops when `:fact_path` doesn't end in `/fact_db`.
  `fact.create --path P --name fact_db` writes into `P` only when `P` ends in
  `fact_db`; otherwise into `P/fact_db`, one folder deeper than the app
  opens, and the app would never find the store.

## 0.4.0 (2026-11-30)

An app gets Datumo with one command.

### Added

- `mix igniter.install datumo` (or `mix datumo.install`): adds FACT and a
  `TaskSupervisor` to the app's supervision tree, `fact_db/0`, `:fact_path`
  per environment, the aliases, `config :app, Datumo.Rules`,
  `test/<app>/rules_test.exs` and `/data/` in `.gitignore`. Idempotent.
  Igniter is an optional dependency; without it the task says how to get it.
- `mix datumo.setup` creates the FACT store at `:fact_path` if it isn't
  there; `mix datumo.reset` deletes it, only in `:test` and only a path
  containing `test`. They replace the `fact_setup/1` and `fact_reset/1`
  functions each app kept in `mix.exs`.
- `Datumo.Store.Fact.database_id!/1`: the FACT database id once the ledger
  can take an append. Replaces the ~40-line `fact_db/0` each app kept;
  `def fact_db, do: Datumo.Store.Fact.database_id!("fact_db")`.

Nothing changes for an app that keeps its own; moving over is optional.

## 0.3.0 (2026-11-30)

The architecture guards become rules in Datumo, configured by the app.

### Added

- `Datumo.Rules`, nine rules that were test files copied into every app:
  `:slice_isolation`, `:domain_purity`, `:slice_contract`, `:context_api`,
  `:automation_queue`, `:no_persistence`, `:event_spec`, `:board_scenarios`,
  `:scenario_shape`.
- `use Datumo.Rules.Test, app: :my_app`: one ExUnit test per rule.
- Configuration in `config :my_app, Datumo.Rules`: the declared `domain`
  modules, `pending` entries per rule (they must still breach the rule, so
  the list only shrinks), rules switched `off`, the queue's names
  (`queue_function`, `queue_alias`) for apps that don't use `pending/0` and
  `Queue`, and the `board` path. Unknown options and rule names raise.

### Migrating from the copied guards

Delete `test/<app>/{slice_isolation,slice_contract,context_api,automation_queue,
no_persistence_ecto,event_spec,scenario_tests}_test.exs`, add the one test
file, and move each `@domain` and `@pendientes`-style list into `config`.

### Changed from the copied guards

- `:slice_isolation` no longer allows `<App>.Decide`, `<App>.Reader` and the
  other framework names (they're `Datumo.*` now); `:shared` lists what is
  allowed, `Application` and `TaskSupervisor` by default.
- `:event_spec` only looks at events under the app's namespace.
- `:board_scenarios` skips a `slice.json` without `specifications` (the
  loop's summary), as NAMU's copy already did.
- `:domain_purity` reports a declared module whose file doesn't exist, and
  counts `Datumo.Store` as reading the store.

## 0.2.0 (2026-11-30)

Slices stop naming the store.

### Changed (touches your slices)

- **Queries are `Datumo.Query`**, not `Fact.QueryItem`. The functions are the
  same (`types/1,2`, `tags/1,2`, `data/1,2`, `join/1`), so it's a rename in
  every `query/1`, `next_query/1` and `append_condition/1`:

      sed -i 's/Fact\.QueryItem\./Datumo.Query./g' $(grep -rl 'Fact\.QueryItem\.' lib test)

- **Stores.** Everything that took a FACT database id still does; it now goes
  through `Datumo.Store`, with `Datumo.Store.Fact` serving it. `Datumo.Reader`
  is a thin facade over the store and `Datumo.Query.selects?/2`.

### Added

- `Datumo.Store`, the (unstable) behaviour behind every read and append, and
  `Datumo.Store.Memory`, a store in memory with the same contract, for tests.

### Not yet

- Subscriptions. An automation that pushes with `Fact.subscribe/3` still
  builds its query with `Fact.QueryItem`; `Datumo.Store` will get `subscribe`
  when it moves over.

### Fixed

- `selects?/2` with several values for one data key
  (`data(color: ["red", "blue"])`) never matched; it now matches any of them,
  as FACT does.
- A data query no longer fails with `{:error, :invalid_indexer_module}` the
  first time in a VM (a FACT issue: the indexer module wasn't loaded before
  `function_exported?/3`).

## 0.1.0 (2026-11-30)

The framework of the Elixir FACT build kit, as a library: `Decide`,
`StateChange`, `StateView`, `Event`, `Command`, `Reader`, `Scenario`.
