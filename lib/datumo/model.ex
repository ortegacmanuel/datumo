defmodule Datumo.Model do
  @moduledoc """
  The app's event model, declared in code and checked when it compiles.

      defmodule Library.Model do
        use Datumo.Model, name: "Lending library"

        alias Library.Slices.{AddBook, Catalogue, LendBook}

        chapter "Lending library" do
          state_change "Lend book" do
            command LendBook.LendBook,
              fields: [loan_id: :string, book_id: :string, member_id: :string]

            event LendBook.BookLent,
              fields: [loan_id: :string, book_id: :string, member_id: :string],
              tags: [:book_id, :member_id]
          end

          state_view "Catalogue" do
            read_model Catalogue.ReadModel
            reads [AddBook.BookAdded, LendBook.BookLent]
          end

          automation "Send reminder" do
            processor SendReminder.Processor, name: "Reminder sender"
            todo "Overdue loans to remind"
            command SendReminder.SendReminder
            event SendReminder.ReminderSent
          end
        end
      end

  A slice's decider and scenarios aren't written here: they're the slice's
  by its title (since 0.7.87, `derived_module/3`), "Lend book" →
  `Library.Slices.LendBook.Decider` and `….Scenarios`. A `decider` or
  `scenarios` line names another module; `scenarios do … end` writes them in
  the slice.

  The three slice kinds are the board's: a **state change** (a command, its
  decider, the events it produces), a **state view** (a read model and the
  events it reads) and an **automation** (a processor that works a read
  model's to-do list and issues a command). Names are the board's titles: a
  slice's name, a command's (the module's last segment unless `name:` says
  otherwise), an event's (its `Datumo.Event` type), a read model's (the slice's
  name unless `name:`), a processor's (`name:`).

  When the module compiles, every slice is checked:

    * each module exists and is what its place says: a decider uses
      `Datumo.StateChange`, a read model `Datumo.StateView`, an event derives
      `Datumo.Event`, a command is a struct;
    * each slice has the parts its kind needs;
    * slice names are unique;
    * every event a view reads is produced by some slice of the model, or is
      listed in `produced_elsewhere` (events from slices not modelled yet: the
      list should only shrink);
    * an automation's `todo` names a state view of the model, or is `:none`
      for one the system starts with no to-do list (a seeder that runs when
      the app boots). Leaving `todo` out is an error: `:none` is said, not
      forgotten;
    * a processor runs one automation: two automations naming the same
      processor module is an error. A processor that picks which of several
      commands to send is judging, and judging is a decider's: the remodel is
      one command whose decider chooses between outcome events;
    * a slice's scenarios (`scenarios Module`, see `Datumo.Model.Scenarios`)
      fit the slice: a view's `read`, the others `decide` the slice's command,
      `expect` names events the slice produces, `given` events some slice
      produces (or `produced_elsewhere`), each name once;
    * each `retired` entry names an event no slice produces any more, and
      why: `:fields`, `:tags`, `:meaning` or `:dropped`;
    * where the model declares a command's or an event's `fields` (and an
      event's `tags`), the code has the same: the command's schema fields and
      their types (names only for a plain struct), the event's struct keys,
      the tags its `@derive {Datumo.Event, tags: …}` names. The model is the
      truth; the code follows it.

  ## Fields

  Fields are optional, and so are an event's tags. Declared, they make the
  model the whole description of a slice's data, which is what `mix
  datumo.gen.*` writes code from. The types are Ecto's: `:string`,
  `:integer`, `:float`, `:boolean`, `:decimal`, `:date`, `:time`,
  `:utc_datetime`, `:naive_datetime`, `:map` and `{:array, type}`. An event's
  struct has no types, so for events only the names are checked.

  A command with fields also says which of them the server fills
  (`generated:`, ids, instants, who's calling) and which may be left out
  (`optional:`), as an event says its `tags:`:

      command Slices.LendBook.LendBook,
        fields: [loan_id: :string, book_id: :string, note: :string, lent_at: :utc_datetime],
        generated: [:loan_id, :lent_at],
        optional: [:note]

  The command's `use Datumo.Command, generated: …, optional: …` must say the
  same (`Datumo.Command`). Left out, they're none.

  ## The entry point

  Declared with a store and an identity, the model is how the app runs its
  slices from outside them:

      use Datumo.Model,
        name: "Lending library",
        store: {Library.Application, :fact_db, []},
        identity: Library.Identity

      Library.Model.execute("Lend book", params, member)
      Library.Model.read("Catalogue", args, member)

  Each slice says who may call it with `access` (`access :member`,
  `access :public`); a slice without `access` can't be called this way. See
  `Datumo.Entry` and `Datumo.Identity`.

  ## A refusal's words

  What a person is told when a state change refuses is its scenario's
  `says:` (since 0.7.87), next to the rule that refuses:

      expect {:error, :book_already_lent}, says: "Someone has this book already."

  Why it refuses can sit beside it, as `because:` (since 0.7.108; optional):
  the facts the command was checked against, in the model's words, as Adam
  Dymitruk's error cards give their reason. The IDE and the diagram show it;
  no screen does:

      expect {:error, :course_full},
        says: "The course is full: join its waitlist.",
        because: "no seat left: as many StudentEnrolled as the course's capacity"

  Every screen, transport and tool reads `says:` (`Datumo.Vocabulary`): the
  API's 409, MCP, `datumo_live`. Once the model says words for any refusal,
  the `:refusal_messages` rule (`Datumo.Rules`) holds that every reason a
  scenario expects has them.

  The other words a person reads aren't the model's (since 0.7.89). A
  field's label and its values' words are each page's (`labels:` and
  `values:` on a `datumo_live` page), else the field's name made readable
  (`due_on` → "Due on"); the screens' own words ("done", "yes", "nothing
  here") are the app's `datumo_live` config; the entry point's errors
  (`:store_unavailable`, `:forbidden`, `:unknown_slice`, `:retired_slice`)
  are the app's `config :datumo, words: [...]` (since 0.7.109), else
  Datumo's (`Datumo.Vocabulary.defaults/0`).

  ### The old vocabulary

  Before 0.7.89 the model said those words itself, and a model that still
  does keeps working: a `vocabulary` block (`label :due_on, "Due date",
  values: […]`, `message :reason, "…"`), a command's or read model's
  `labels:` and `values:`, a slice's `refusals`. They come after a
  scenario's `says:` and before Datumo's own. An app moves them out when it
  can: refusal words to `says:`, labels to its pages, the screens' words to
  config; `mix datumo.live.gen.page` copies a model's labels onto a new page.

  ## Actors

  Who a slice is for is its `access` (on the board, the lane it sits in):
  `access :student`. That name is what every transport checks, deny by
  default (`Datumo.Entry`), against the caller the app's identity knows
  (an account, `allowed?(account, :student)`). The model can add a legend
  of those names (since 0.7.61):

      actors do
        actor :member, lanes: ["Member"]
        actor :librarian, "Librarian"
        actor :public, "Visitor"
      end

  Each actor says the name in the words a person reads (without them, the
  name made readable: `:member` is "Member"), and `lanes:` records the
  board's lanes it stands for. The order is the order a caller is matched
  in. `:public` is nobody signed in; `:system` can't be declared.
  `Model.actors/0` lists them. Once the model declares actors, the
  `:actors` rule (`Datumo.Rules`) holds that every slice's `access` is one
  of them, and each of them some slice's.

  Where an actor starts is derived, not declared (since 0.7.90):
  `Model.menu(actor)` (`Datumo.Menu`) gives the views it reads and the
  state changes it may start that need nothing chosen first, its own first,
  then `:signed_in`'s, then `:public`'s, the same on a page, the API, MCP
  or a CLI. A home page may show fewer of them (`datumo_live`'s config);
  an actor's `home:` here (before 0.7.90) is read only as that.

  Every problem is reported at once, with its chapter and slice, as a
  `CompileError`: a model that breaks them doesn't compile.

  The model is data: `Library.Model.__datumo_model__/0` returns a
  `%Datumo.Model{}`, `to_map/1` and `from_map/1` turn it into JSON's shape and
  back, `mix datumo.model` prints it, and `diff/2` compares it with a
  **reference model**: the same JSON, written by whatever translates a modelling
  tool's board into Datumo's model (the build kit does it for eventmodelers.ai).
  Datumo knows only its own model; `mix datumo.validate` and the
  `:reference_model` rule compare the code with that reference.
  """

  defstruct name: nil,
            chapters: [],
            produced_elsewhere: [],
            retired: [],
            purposes: [],
            packs: [],
            personal_adopted: [],
            vocabulary: %Datumo.Model.Vocabulary{},
            actors: []

  @type t :: %__MODULE__{
          name: String.t(),
          chapters: [Datumo.Model.Chapter.t()],
          produced_elsewhere: [String.t()],
          retired: [Datumo.Model.Retirement.t()],
          purposes: [Datumo.Model.Purpose.t()],
          packs: [Datumo.Pack.Use.t()],
          personal_adopted: [%{type: String.t(), on: Date.t(), fields: [atom()] | nil}],
          vocabulary: Datumo.Model.Vocabulary.t(),
          actors: [Datumo.Model.Actor.t()]
        }

  defmodule Purpose do
    @moduledoc """
    Why personal data is kept (`personal_purposes`), and for how long:
    `erase: :on_request` (erased when the person asks), or `retain: {5,
    :years}` (kept that long, then erased; a request meanwhile is recorded and
    refused). `from` names the date field the period runs from; `nil` is the
    append time of the latest event holding the person's data for the purpose.
    `ground` (optional) says why the data is kept, in words a person asking
    to be forgotten is given (`"EUDR Art. 12: 5 years"`).
    """
    defstruct name: nil, erase: nil, retain: nil, from: nil, ground: nil

    @type t :: %__MODULE__{
            name: atom(),
            erase: :on_request | nil,
            retain: {pos_integer(), :days | :months | :years} | nil,
            from: atom() | nil,
            ground: String.t() | nil
          }
  end

  defmodule Retirement do
    @moduledoc """
    A deployed event no slice produces any more (`retired/2`): its type and
    why (`because`: `:fields`, `:tags`, `:meaning` or `:dropped`). Read by `mix
    datumo.freeze --report`. What took its place is the board's to show, not
    the model's.

    Since 0.7.46 it may say what its old records hold (`fields`, `tags` as
    names, `paths` as `{tag, path}`, `personal`), so their personal values
    can be adopted (`mix datumo.store.copy --adopt-personal`) and read back.
    """
    defstruct type: nil,
              because: nil,
              module: nil,
              fields: nil,
              tags: nil,
              paths: [],
              personal: nil

    @type t :: %__MODULE__{
            type: String.t(),
            because: atom(),
            module: module() | nil,
            fields: [{atom(), atom()}] | nil,
            tags: [atom()] | nil,
            paths: [{atom(), list()}],
            personal: [{atom(), map()}] | nil
          }
  end

  defmodule Chapter do
    @moduledoc """
    A chapter of the model: a name, its slices in order, and its `events`: the
    events of the contract no slice produces yet (`Datumo.Model.event/2` in a
    chapter), as `Datumo.Model.Element`s, `module` `nil` for a type only. A
    pack's chapter (`Datumo.Pack`) carries `pack` (`%{name:, version:}`) and
    the app's `label`.
    """
    defstruct name: nil, slices: [], events: [], pack: nil, label: nil

    @type t :: %__MODULE__{
            name: String.t(),
            slices: [Datumo.Model.Slice.t()],
            events: [Datumo.Model.Element.t()]
          }
  end

  defmodule Element do
    @moduledoc """
    A model element bound to code: its name in the model and its module (`nil`
    in a reference model). An event also carries its `tags` (as
    `Datumo.Event` names them: `plot_id` → `"plot"`), unique and sorted; `nil` when not
    known. A command or an event may carry its `fields`, as the model declares
    them (`[{name, type}]`, in order); `nil` when the model doesn't say. A
    command with fields also carries which the server fills (`generated`) and
    which may be left out (`optional`), `[]` when none. An event with fields
    may carry its `personal` fields (`[{field, %{subject:, purpose:, forgotten:,
    unique:}}]`, in order); `nil` when it has none. A pack's element may carry
    the app's `label`. A command or a read model may carry its fields'
    `labels` (`[{field, text}]`) and its enum fields' `values`
    (`[{field, [{value, text}]}]`), where it says them; `nil` otherwise. A
    read model may carry its shape: `returns` (`:list` or `:one`), its
    `fields` and the `args` a caller sends (`[{name, type}]`); `nil` when
    it doesn't say. A command or an event written with its example values
    (since 0.7.92, `Datumo.Model.Line`) carries its `story`: `%{values:,
    sources:, derived:, typed:}`; `nil` when the line has no values.
    A command's `one_of` (since 0.7.95) are its closed lists (`[{field,
    [value]}]`), `nil` when none. `origin` (since 0.7.95) is `:derived`
    when the model derives the module from the line, `:own` when the line
    says `own(…)`, `nil` for the form of before (`Datumo.Model.Derive`).
    `outcome_of` (since 0.7.111) is the title of the repeat whose line tells
    this event: another outcome of the slice's decider, on the timeline
    where it happens, not on the original's step; `nil` otherwise.
    """
    defstruct name: nil,
              label: nil,
              module: nil,
              tags: nil,
              fields: nil,
              generated: nil,
              optional: nil,
              personal: nil,
              labels: nil,
              values: nil,
              returns: nil,
              args: nil,
              next_step: nil,
              story: nil,
              one_of: nil,
              origin: nil,
              outcome_of: nil

    @type t :: %__MODULE__{
            name: String.t(),
            module: module() | nil,
            tags: [String.t()] | nil,
            fields: [{atom(), Datumo.Model.field_type()}] | nil,
            generated: [atom()] | nil,
            optional: [atom()] | nil,
            personal: [{atom(), map()}] | nil
          }
  end

  defmodule Slice do
    @moduledoc """
    One slice. `type` is `:state_change`, `:state_view` or `:automation`; the
    other fields are filled as the kind needs (`nil` / `[]` otherwise).
    `status` is `nil` (live), `:deprecated` or `:retired` (a tombstone, see
    `Datumo.Model.status/2`), with its `since` and `sunset` dates. A pack's
    slice (`Datumo.Pack`) carries `pack` (`%{name:, version:}`) and the app's
    `label`. `reads_purposes` names the purposes whose restricted values
    its read model may read (`Datumo.Store.Personal.restrict/3`).
    `refusals` are the words for the reasons its decider refuses with
    (`[{reason, text}]`, see `Datumo.Model.expected_refusals/1`).

    `screen` (since 0.7.84) names the screen the person sees at this step,
    `nil` for a step with no UI (see `Datumo.Model.screen/1`).

    `by` (since 0.7.105) names the people at this step (Event Modeling's
    users, Adam's USR): who acts, who sees a view, whom an automation
    serves. `[]` when the step doesn't say: its role's lane.

    A **repeat** (since 0.7.75, `Datumo.Model.repeats/2`) is a step that shows
    another slice again: `type` `:repeat`, its title in `name` and the
    original slice's title in `repeats`, and its own `screen`; nothing else.

    `story` (since 0.7.94) is what the step itself says on the timeline: a
    view's `%{reads: [type]}`, the events this step reads (`reads` is the
    union over the view's steps), and an automation's `%{todo_row: row}`,
    the to-do row it works.

    `input` (since 0.7.95) is the module whose `validate/1` a derived
    command's changeset passes through (`validates_input`), `nil` when none.
    """
    defstruct name: nil,
              repeats: nil,
              label: nil,
              pack: nil,
              reads_purposes: [],
              type: nil,
              command: nil,
              decider: nil,
              produces: [],
              read_model: nil,
              reads: [],
              processor: nil,
              todo: nil,
              scenarios: nil,
              scenarios_module: nil,
              access: nil,
              screen: nil,
              by: [],
              status: nil,
              since: nil,
              sunset: nil,
              refusals: [],
              derived: [],
              story: nil,
              input: nil,
              origins: %{}

    @type t :: %__MODULE__{}
  end

  defmodule Scenario do
    @moduledoc """
    A slice's scenario, as the model knows it: its name, the events it's
    `given` (their names; `nil` when not known), the command it decides
    (`when`, `nil` for a view), the events it expects (`then`, `nil` when it
    expects no `{:ok, events}`), the error it expects (`error`, the reason
    of `{:error, reason}`) with its words (`says`) and why the step refuses
    (`because`, since 0.7.108), and whether it's still a `draft`. See
    `Datumo.Model.Scenarios`.
    """
    defstruct name: nil,
              given: nil,
              when: nil,
              then: nil,
              error: nil,
              says: nil,
              because: nil,
              line: nil,
              draft: false

    @type t :: %__MODULE__{
            name: String.t(),
            given: [String.t()] | nil,
            when: String.t() | nil,
            then: [String.t()] | nil,
            error: String.t() | nil,
            says: String.t() | nil,
            because: String.t() | nil,
            line: pos_integer() | nil,
            draft: boolean()
          }
  end

  @kinds [:state_change, :state_view, :automation]

  @field_types [
    :string,
    :integer,
    :float,
    :boolean,
    :decimal,
    :date,
    :time,
    :utc_datetime,
    :naive_datetime,
    :map
  ]

  @typedoc "A field's type in the model: one of Ecto's, or `{:array, type}`."
  @type field_type :: atom() | {:array, field_type()}

  @locals_without_parens [
    chapter: 2,
    state_change: 2,
    state_view: 2,
    automation: 2,
    repeats: 2,
    repeats: 3,
    command: 1,
    command: 2,
    validates_input: 1,
    decider: 1,
    produces: 1,
    event: 1,
    event: 2,
    read_model: 1,
    read_model: 2,
    reads: 1,
    processor: 2,
    todo: 1,
    todo: 2,
    scenarios: 1,
    access: 1,
    screen: 1,
    by: 1,
    status: 1,
    status: 2,
    produced_elsewhere: 1,
    retired: 2,
    personal_adopted: 2,
    personal_purposes: 1,
    purpose: 2,
    pack: 1,
    pack: 2,
    vocabulary: 1,
    label: 2,
    label: 3,
    message: 2,
    refusals: 1,
    actors: 1,
    actor: 2,
    actor: 3,
    # Datumo.Model.Scenarios
    scenario: 2,
    scenario: 3,
    given: 1,
    decide: 1,
    read: 1,
    expect: 1,
    expect: 2
  ]

  @doc """
  The DSL's words, for the formatter. Datumo exports them, so an app whose
  `.formatter.exs` has `import_deps: [:datumo]` formats the model without
  parentheses.
  """
  def locals_without_parens, do: @locals_without_parens

  @doc """
  The next steps of the view `title` of the model `module`: the slices its
  scenarios name in its `next_step:` field (`read_model/2`, «Its next
  step»), in the order they first appear; `[]` when it has none. The
  scenarios run once, in memory (they're pure), and the answer is kept.
  """
  def next_steps(module, title) when is_atom(module) do
    key = {__MODULE__, :next_steps, module, title}

    case :persistent_term.get(key, :none) do
      :none ->
        steps = find_next_steps(module, title)
        :persistent_term.put(key, steps)
        steps

      steps ->
        steps
    end
  end

  defp find_next_steps(module, title) do
    case Enum.find(slices(module.__datumo_model__()), fn {_, s} -> s.name == title end) do
      {_, %Slice{read_model: %Element{next_step: field} = read_model} = slice}
      when field != nil and slice.scenarios_module != nil ->
        for scenario <- slice.scenarios,
            {:ok, value} <- [Datumo.Model.Test.check(module, slice, scenario.name)],
            step <- Datumo.Model.Shape.next_steps(read_model, value),
            uniq: true,
            do: step

      _ ->
        []
    end
  end

  @doc """
  The live slices of a model, flattened, each with its chapter name: every
  slice but the retired ones (see `tombstones/1`). Everything that runs or
  checks slices goes through here, so a tombstone is skipped everywhere.
  """
  def slices(%__MODULE__{} = model) do
    for {_, slice} = pair <- all_slices(model), slice.status != :retired, do: pair
  end

  @doc """
  The events of the contract no slice produces yet (`event` in a chapter),
  each with its chapter name.
  """
  def contract_events(%__MODULE__{chapters: chapters}) do
    for chapter <- chapters, event <- chapter.events, do: {chapter.name, event}
  end

  # Each type said once: in one chapter, and not also produced, produced
  # elsewhere or retired.
  defp contract_problems(model, slices) do
    events = contract_events(model)
    types = Enum.map(events, fn {_, e} -> e.name end)
    producers = for {_, s} <- slices, e <- s.produces, into: %{}, do: {e.name, s.name}
    elsewhere = MapSet.new(model.produced_elsewhere ++ Enum.map(model.retired, & &1.type))

    Enum.map(
      Enum.uniq(types -- Enum.uniq(types)),
      &"event #{&1} is in the contract twice (`event` in a chapter)"
    ) ++
      for {chapter, %Element{name: type}} <- events,
          problem <-
            if(Map.has_key?(producers, type),
              do: [
                "#{inspect(producers[type])} produces it: take it out of the chapter " <>
                  "(the slice has it now)"
              ],
              else: []
            ) ++
              if(MapSet.member?(elsewhere, type),
                do: ["it's also `produced_elsewhere` or `retired`; it's one of them"],
                else: []
              ),
          do: "#{chapter} / event #{type}: #{problem}"
  end

  @doc "The retired slices (tombstones), each with its chapter name."
  def tombstones(%__MODULE__{} = model) do
    for {_, slice} = pair <- all_slices(model), slice.status == :retired, do: pair
  end

  @doc "Every slice, live or retired, each with its chapter name. Repeats aren't slices (`steps/1`)."
  def all_slices(%__MODULE__{chapters: chapters}) do
    for chapter <- chapters,
        %Slice{type: type} = slice <- chapter.slices,
        type != :repeat,
        do: {chapter.name, slice}
  end

  @doc """
  The steps of the model's timeline, in order, each with its chapter name:
  the slices (live and retired) and the repeats (`repeats/2`), where each
  stands in its chapter. What ordering reads; everything that runs or
  checks code reads `slices/1`.
  """
  def steps(%__MODULE__{chapters: chapters}) do
    for chapter <- chapters, slice <- chapter.slices, do: {chapter.name, slice}
  end

  @doc "The repeats (`repeats/2`), each with its chapter name, in order."
  def repeats(%__MODULE__{} = model) do
    for {_, %Slice{type: :repeat}} = pair <- steps(model), do: pair
  end

  @doc """
  The model's screens (since 0.7.84): every name some step gives with
  `screen/1`, in the order it first appears, with what it's made of.

      [%{name: "Course catalogue",
         steps: [%{chapter: "Enrollment", slice: "Course catalogue", type: :state_view, repeat: false},
                 %{chapter: "Enrollment", slice: "Enroll student", type: :state_change, repeat: false}],
         views: ["Course catalogue"],
         commands: [%{title: "Enroll student",
                      fields: [%{name: :course_id, type: :string, origin: :carried, optional: false,
                                 from: ["Course catalogue"]},
                               %{name: :student_id, type: :string, origin: :generated, optional: false,
                                 from: []}]}],
         access: [:student]}]

  A repeat counts as its original slice (its views or command) on the screen
  it names. Retired slices are left out.

  Each command field's `origin` says who fills it: `:generated` (the
  command's `generated:`, the system or the caller's identity),
  `:carried` (an id handed over by a view: one on the screen, the row or
  record the person is looking at, or one on the screen they came from,
  `Datumo.Loop.leads_to/1`), or `:typed` (the person). `from` lists the
  views a carried id comes from (`[]` otherwise). Only ids are carried
  (since 0.7.85): another field a view also shows may be filled in for the
  person, who can still change it, so it is `:typed`. `fields` is `nil`
  when the command doesn't declare its fields.
  """
  def screens(%__MODULE__{} = model) do
    by_name = for {_, s} <- slices(model), into: %{}, do: {s.name, s}

    # `Map.get`: a pack's slices may come from a module built before 0.7.84.
    steps =
      for {chapter, step} <- steps(model),
          screen = Map.get(step, :screen),
          screen != nil,
          step.status != :retired,
          slice = if(step.type == :repeat, do: by_name[step.repeats], else: step),
          slice != nil,
          do: {screen, chapter, step, slice}

    # command → [{view, ids}]: the views whose screen leads to it
    leads =
      Enum.group_by(Datumo.Loop.leads_to(model), & &1.command, &{&1.view, &1.ids})

    steps
    |> Enum.map(&elem(&1, 0))
    |> Enum.uniq()
    |> Enum.map(fn name ->
      mine = for {^name, chapter, step, slice} <- steps, do: {chapter, step, slice}
      views = for({_, _, %Slice{type: :state_view} = v} <- mine, do: v) |> Enum.uniq_by(& &1.name)

      commands =
        for({_, _, %Slice{type: :state_change} = c} <- mine, do: c) |> Enum.uniq_by(& &1.name)

      # id → the views that hand it over: the screen's own, then those
      # leading here from elsewhere (`Datumo.Loop.leads_to/1`)
      shown =
        for v <- views,
            v.read_model,
            f <- (v.read_model.fields || []) ++ (v.read_model.args || []),
            reduce: %{} do
          acc -> Map.update(acc, elem(f, 0), [v.name], &Enum.uniq(&1 ++ [v.name]))
        end

      %{
        name: name,
        steps:
          for {chapter, step, slice} <- mine do
            %{chapter: chapter, slice: step.name, type: slice.type, repeat: step.type == :repeat}
          end,
        views: Enum.map(views, & &1.name),
        commands:
          for(c <- commands, do: %{title: c.name, fields: screen_fields(c, shown, leads[c.name])}),
        access: mine |> Enum.map(&elem(&1, 2).access) |> Enum.reject(&is_nil/1) |> Enum.uniq()
      }
    end)
  end

  defp screen_fields(%Slice{command: %Element{fields: fields} = command}, shown, leads)
       when is_list(fields) do
    generated = command.generated || []
    optional = command.optional || []

    for {name, type} <- fields do
      from =
        if Datumo.Menu.id?(name) and name not in generated do
          Enum.uniq(
            Map.get(shown, name, []) ++
              for({view, ids} <- leads || [], name in ids, do: view)
          )
        else
          []
        end

      origin =
        cond do
          name in generated -> :generated
          from != [] -> :carried
          true -> :typed
        end

      %{name: name, type: type, origin: origin, optional: name in optional, from: from}
    end
  end

  defp screen_fields(_slice, _shown, _leads), do: nil

  ## The DSL

  defmacro __using__(opts) do
    quote do
      import Datumo.Model,
        only: [
          chapter: 2,
          state_change: 2,
          state_view: 2,
          automation: 2,
          repeats: 2,
          repeats: 3,
          command: 1,
          command: 2,
          validates_input: 1,
          decider: 1,
          produces: 1,
          event: 1,
          event: 2,
          read_model: 1,
          read_model: 2,
          reads: 1,
          processor: 2,
          todo: 1,
          todo: 2,
          scenarios: 1,
          access: 1,
          screen: 1,
          by: 1,
          status: 1,
          status: 2,
          produced_elsewhere: 1,
          retired: 2,
          personal_adopted: 2,
          personal_purposes: 1,
          purpose: 2,
          pack: 1,
          pack: 2,
          vocabulary: 1,
          label: 2,
          label: 3,
          message: 2,
          refusals: 1,
          actors: 1,
          actor: 2,
          actor: 3
        ]

      @datumo_name Keyword.fetch!(unquote(opts), :name)
      @datumo_store Keyword.get(unquote(opts), :store)
      @datumo_identity Keyword.get(unquote(opts), :identity)
      Module.register_attribute(__MODULE__, :datumo_chapters, accumulate: true)
      Module.register_attribute(__MODULE__, :datumo_inline_scenarios, accumulate: true)
      Module.register_attribute(__MODULE__, :datumo_slices, accumulate: true)
      Module.register_attribute(__MODULE__, :datumo_retired, accumulate: true)
      Module.register_attribute(__MODULE__, :datumo_chapter_events, accumulate: true)
      Module.register_attribute(__MODULE__, :datumo_purposes, accumulate: true)
      Module.register_attribute(__MODULE__, :datumo_packs, accumulate: true)
      Module.register_attribute(__MODULE__, :datumo_adopted, accumulate: true)
      Module.register_attribute(__MODULE__, :datumo_vocabulary, accumulate: true)
      Module.register_attribute(__MODULE__, :datumo_actors, accumulate: true)
      @datumo_in_vocabulary false
      @datumo_in_actors false
      @datumo_chapter nil
      @datumo_slice nil
      @datumo_produced_elsewhere []
      @before_compile Datumo.Model
    end
  end

  @doc "A chapter: a name and a block of slices."
  defmacro chapter(name, do: block) do
    quote do
      if @datumo_chapter,
        do: raise(ArgumentError, "chapter #{inspect(unquote(name))} inside another chapter")

      @datumo_chapter unquote(name)
      Module.delete_attribute(__MODULE__, :datumo_slices)
      Module.register_attribute(__MODULE__, :datumo_slices, accumulate: true)
      Module.delete_attribute(__MODULE__, :datumo_chapter_events)
      Module.register_attribute(__MODULE__, :datumo_chapter_events, accumulate: true)
      unquote(block)

      @datumo_chapters {unquote(name), Enum.reverse(@datumo_slices),
                        Enum.reverse(@datumo_chapter_events)}

      @datumo_chapter nil
    end
  end

  for kind <- @kinds do
    @doc "A #{kind |> to_string() |> String.replace("_", " ")} slice."
    defmacro unquote(kind)(name, do: block) do
      kind = unquote(kind)

      quote do
        unless @datumo_chapter,
          do: raise(ArgumentError, "slice #{inspect(unquote(name))} outside a chapter")

        @datumo_slice %Datumo.Model.Slice{name: unquote(name), type: unquote(kind)}
        unquote(block)
        @datumo_slices Datumo.Model.__derive__(__MODULE__, @datumo_slice)
        @datumo_slice nil
      end
    end
  end

  @doc """
  A step that shows an existing slice again (since 0.7.75): the board draws
  the same command or view a second time, later on the timeline, to tell the
  story whole.

      chapter "16 · The focused action" do
        repeats "Lend a book", as: "Lend a book from an action"
      end

  The slice stays the unit of code: its command or view, decider, scenarios,
  access and transports are the original's, said once. A repeat has a title
  (`as:`) and its place in the chapter's order, nothing else: no page, no
  tool, no access, no scenarios, no `reads`. A step that needs any of those
  of its own is a different slice. `steps/1` lists repeats with the slices;
  `slices/1` leaves them out.

  A repeat of a view (since 0.7.94) shows the view again later: its
  `reads`, the events new since the view's previous step, and its read
  model line with its rows (and `args:`), values only unless it's the
  view's first line that shows a row:

      repeats "Seats to fill", as: "Nothing left to fill" do
        reads Slices.PromoteFromWaitlist.StudentPromoted
        read_model Slices.SeatsToFill.ReadModel, rows: []
      end

  A repeat of a state change may retell its step with its own values
  (since 0.7.92): the original's command and event lines, every field
  written, no markers (they are the original's), each value of the
  original's type. The story test checks it like any step
  (`Datumo.Model.Story`).

      repeats "Enroll student", as: "Bo enrolls" do
        command Slices.EnrollStudent.EnrollStudent, course_id: "c1", student_id: "bo"
        event Slices.EnrollStudent.StudentEnrolled, course_id: "c1", student_id: "bo"
      end

  A repeat may tell **another outcome** of its slice (since 0.7.111): when
  the decider chooses between events (one command, one decision, one of
  several facts), each step shows one of them, as Adam Dymitruk's timeline
  has no "or". The original's lines show one outcome; a repeat, where the
  other happens in the story, writes the other event's line in full
  (markers and all: it is that event's line). The event is the slice's like
  the original's (`Element.outcome_of` names the repeat that tells it); the
  story replays each step against its own lines. A repeat of an automation
  may carry lines too, and its to-do row (since 0.7.112): `todo "View",
  row: [...]`, the original's to-do view by name, with the row this step
  works.

      repeats "Enroll student", as: "Enroll student · course full" do
        command Slices.EnrollStudent.EnrollStudent, course_id: "c1", student_id: "cy"
        event Slices.EnrollStudent.StudentWaitlisted, course_id: tag("c1"), student_id: "cy"
      end
  """
  defmacro repeats(original, opts, do: block), do: repeat(original, opts, block)

  defmacro repeats(original, opts) do
    {block, opts} =
      if Keyword.keyword?(opts), do: Keyword.pop(opts, :do), else: {nil, opts}

    repeat(original, opts, block)
  end

  defp repeat(original, opts, block) do
    quote do
      unless @datumo_chapter,
        do: raise(ArgumentError, "repeats #{inspect(unquote(original))} outside a chapter")

      if @datumo_slice,
        do:
          raise(
            ArgumentError,
            "repeats #{inspect(unquote(original))} inside a slice: a repeat is a step of the chapter"
          )

      @datumo_slice Datumo.Model.__repeat__(unquote(original), unquote(opts))
      unquote(block)
      @datumo_slices @datumo_slice
      @datumo_slice nil
    end
  end

  @doc """
  The module a slice's part has by the title (since 0.7.87): the model's
  namespace, `Slices`, the title as a module name (`Datumo.Gen.module_name/1`)
  and the part. `Courses.Model`'s "Open course" decider is
  `Courses.Slices.OpenCourse.Decider`.
  """
  def derived_module(model_module, title, part) do
    namespace = model_module |> Module.split() |> Enum.drop(-1)
    Module.concat(namespace ++ ["Slices", Datumo.Gen.module_name(title), part])
  end

  # A slice that doesn't name its decider or its scenarios has them by its
  # title: a state change's or an automation's decider, any slice's
  # scenarios. A retired slice has neither.
  @doc false
  def __derive__(model_module, %Slice{} = slice) do
    retired? = match?({:retired, _}, slice.status)

    {slice, derived} =
      if slice.type in [:state_change, :automation] and slice.decider == nil and not retired?,
        do: {%{slice | decider: derived_module(model_module, slice.name, "Decider")}, [:decider]},
        else: {slice, []}

    if slice.scenarios_module == nil and not retired?,
      do: %{
        slice
        | scenarios_module: derived_module(model_module, slice.name, "Scenarios"),
          derived: derived ++ [:scenarios_module]
      },
      else: %{slice | derived: derived}
  end

  @doc false
  def __repeat__(original, opts) do
    unless is_binary(original),
      do:
        raise(ArgumentError, "repeats takes the original slice's title, not #{inspect(original)}")

    unless Keyword.keyword?(opts) and Keyword.keys(opts) -- [:as, :screen, :by] == [] and
             is_binary(opts[:as]) and screen_name?(Keyword.get(opts, :screen, "x")),
           do:
             raise(
               ArgumentError,
               "repeats #{inspect(original)}: give the step's title (as: \"…\") and, when it has a UI, " <>
                 "its screen (screen: \"…\") and its people (by: \"…\"), not #{inspect(opts)}"
             )

    %Slice{
      type: :repeat,
      name: opts[:as],
      repeats: original,
      screen: opts[:screen],
      by: by!(Keyword.get(opts, :by, []), opts[:as])
    }
  end

  @doc """
  The slice's command struct, with its example values (since 0.7.92,
  `Datumo.Model.Line`):

      command OpenCourse,
        course_id: generated("c1", :id), title: "Elixir 101", capacity: 2

  The values are its fields, in order, typed by their values; checked
  against the command's schema. A line without values (`command Mod`, or
  the options of before: `fields:` its fields, `generated:`, `optional:`)
  still compiles; `name:` there is still accepted and means nothing (the
  board title is the module's last segment). On a line with values, `name`
  is a field.

  ## Derived from its line (since 0.7.95)

  A short name is a module the model derives, named by the slice
  (`Library.Slices.OpenCourse.OpenCourse`): its schema, its `generated/1`
  and its checks come from the line, and no file holds it (`mix
  datumo.inspect` prints it).

      command OpenCourse, course_id: generated("c1", :id), title: "Elixir 101"

  `one_of(v, [...])` closes a field to a list (an enum in the transports'
  schema); `generated(v)` with no source asks the slice's `Input` module
  (`Input.generated(field, actor)`); `validates_input Input` before the
  line runs `Input.validate(changeset)` too. `own(OpenCourse)` is the app's
  own module, checked against the line (`mix datumo.eject` writes it). A
  full name is the form of before, and `Datumo.Rules.DerivedModules` warns.
  """
  defmacro command(module, opts \\ []) do
    opts = Datumo.Model.Line.markers(opts)

    case Datumo.Model.Derive.name(module, __CALLER__) do
      {module, nil} -> put(:command, element(module, opts))
      {short, origin} -> derived_line(:command, short, origin, opts)
    end
  end

  # A line naming its module short (since 0.7.95, `Datumo.Model.Derive`):
  # the module by the slice's namespace, derived from the line unless it
  # says `own(…)`. In a repeat, the original slice's.
  defp derived_line(kind, short, origin, opts) do
    quote do
      unless @datumo_slice,
        do:
          raise(
            ArgumentError,
            "#{unquote(kind)} #{unquote(short) |> inspect() |> String.replace_prefix("Elixir.", "")}: " <>
              "a short name goes in a slice (a contract event in a chapter takes its full module name)"
          )

      datumo_opts = unquote(opts)

      datumo_module =
        Datumo.Model.derived_module(
          __MODULE__,
          @datumo_slice.repeats || @datumo_slice.name,
          unquote(short)
        )

      @datumo_slice Datumo.Model.__line__(
                      @datumo_slice,
                      unquote(kind),
                      {:element, datumo_module, datumo_opts},
                      unquote(origin)
                    )

      if @datumo_slice.type != :repeat and unquote(origin) == :derived,
        do:
          Datumo.Model.Derive.define(
            unquote(kind),
            datumo_module,
            datumo_opts,
            {Datumo.Model.derived_module(__MODULE__, @datumo_slice.name, "Input"),
             @datumo_slice.input != nil},
            __ENV__
          )
    end
  end

  @doc false
  def __line__(%Slice{} = slice, kind, {:element, module, _} = element, origin) do
    slice =
      case kind do
        :command -> %{slice | command: element}
        :event -> %{slice | produces: List.wrap(slice.produces) ++ [element]}
      end

    if slice.type == :repeat,
      do: slice,
      else: %{slice | origins: Map.put(slice.origins, module, origin)}
  end

  @doc """
  The slice's input check (since 0.7.95): a derived command's changeset
  passes through `validate/1` of the slice's `Input` module, the app's
  leaf, last. The module must exist (`mix datumo.gen.state_change` writes
  it, raising `Datumo.NotWritten`). It goes before the command line.

      state_change "Open course" do
        validates_input Input
        command OpenCourse, course_id: generated("c1", :id), title: "Elixir 101", capacity: 2
        …
      end

  `Input` is `<Slice>.Input` (`Courses.Slices.OpenCourse.Input`). A
  field written `generated(v)`, with no source, is that module's too: its
  `generated(field, actor)`. A command the app writes itself (`own(…)` or
  the form of before) checks its input in its own `changeset/2`.
  """
  defmacro validates_input({:__aliases__, _, [:Input]}) do
    quote do
      if @datumo_slice && @datumo_slice.command,
        do:
          raise(
            ArgumentError,
            "#{@datumo_slice.name}: validates_input goes before the command line"
          )

      unquote(
        put(
          :input,
          quote(do: Datumo.Model.derived_module(__MODULE__, @datumo_slice.name, "Input"))
        )
      )
    end
  end

  defmacro validates_input(other),
    do:
      raise(
        ArgumentError,
        "validates_input takes Input (the slice's Input module), not #{Macro.to_string(other)}"
      )

  @doc "The slice's decider (`use Datumo.StateChange`)."
  defmacro decider(module), do: put(:decider, module)

  @doc """
  The old word for `event/2` (since 0.7.88): the event(s) the slice produces,
  a module or a list, without details. Models written with it still compile;
  write `event` instead, one line per event, as on the board.
  """
  defmacro produces(modules), do: add(:produces, quote(do: List.wrap(unquote(modules))))

  @doc """
  An event the slice produces, one line per event, with its fields and tags
  (both optional): what follows the command in a state change is what it
  produces. `event` is the word since 0.7.88; `produces/1` is its old alias.


      event Slices.LendBook.BookLent,
        fields: [loan_id: :string, book_id: :string, member_id: :string],
        tags: [:book_id, :member_id]

  Both options are optional. Given, they must match the event's struct and
  its `@derive {Datumo.Event, tags: …}` (same syntax: `region: [:address,
  "regionId"]` for a nested tag).

  ## Personal fields

  `personal:` (since 0.7.38) says which fields hold a person's data, whose
  (`subject:`, a field that's an id) and why they're kept (`purpose:`, one
  of `personal_purposes/1`):

      event Slices.Register.UserRegistered,
        fields: [user_id: :string, email: :string, born_on: :date],
        tags: [:user_id],
        personal: [
          email: [subject: :user_id, purpose: :account, unique: true],
          born_on: [subject: :user_id, purpose: :account, forgotten: nil]
        ]

  `forgotten:` is what the field reads as once erased (`""` for a string;
  any other type says it). `unique: true`: no two subjects hold the same
  value. The model refuses a tag built from a personal field, and checks the
  struct's `@derive {Datumo.Event, personal: …}` lists the same fields.

  ### A subject found by the value (since 0.7.46)

  When the event holds a person's value but not their id (who acted, by
  email), the subject is whoever holds that value as their unique field:

      event Slices.ApprovePlan.PlanApproved,
        fields: [plan_id: :string, approved_by: :string],
        personal: [approved_by: [subject: {:account_id, :email}, purpose: :account]]

  `{:account_id, :email}` names a unique personal field the model declares
  (`email: [subject: :account_id, unique: true]` on some event). The
  personal-data layer looks the value up in the vault when the event is
  appended, and keeps it under that subject: erasing the account forgets it
  too. A value nobody holds (an account never registered, or erased) is
  forgotten on the spot: the event stores the field's `forgotten:` value.

  ## With its example values (since 0.7.92)

  In a state change, the event line says its values, as the sticky note
  on the board does (`Datumo.Model.Line`):

      event CourseOpened,
        course_id: tag("c1"), title: "Elixir 101", capacity: 2

  The values are its fields and types; `tag(v)` a tag, `personal(v, …)` a
  personal field, `derived(v)` a value the decider computes (not the
  command's carried over: `Datumo.Rules.Carry`). The options above
  (`fields:`, `tags:`, `personal:`) are the line without values; a line has
  one or the other.

  A short name is derived from the line (since 0.7.95), as a command's is
  (`command/2`): `event CourseOpened, course_id: tag("c1")` is
  `<App>.Slices.OpenCourse.CourseOpened`, `own(CourseOpened)` the app's. A
  contract event in a chapter takes its full name; written with its values
  (since 0.7.101) its module is derived there too.

  ## In a chapter: the contract before its producer

  Outside any slice, in a chapter, `event` says an event of the system whose
  producing slice isn't built yet. It's part of the contract like any other:
  slices may be given it in their scenarios, views may read it, and its
  `fields:` and `tags:` are checked against its struct.

      chapter "Lending" do
        event Slices.AddBook.BookAdded,
          fields: [book_id: :string, title: :string],
          tags: [:book_id]

        event "BookReserved", fields: [book_id: :string, member_id: :string]

        state_change "Lend book" do
          # … its scenarios are given BookAdded
        end
      end

  Written with its values (since 0.7.101), the model derives its module at
  that name, as a slice's line, and no file is needed:

      event Slices.AddBook.BookAdded, book_id: tag("b1"), title: "Dune"

  Its module lives in the folder of the slice that will produce it, so it
  never moves: when that slice is generated, it takes the event over (`mix
  datumo.gen.state_change` moves the entry into the slice, as its short line
  when the model derives it, named in full when its module is a file). Brainstormed
  before its producer is known, an event is a type string with no module;
  it gets one (`mix datumo.gen.event --chapter … --by "Add book"`) before a
  slice uses it. Nothing runs for an event no slice produces, and it isn't
  frozen: it was never written.
  """
  defmacro event(module, opts \\ []) do
    opts = Datumo.Model.Line.markers(opts)

    case Datumo.Model.Derive.name(module, __CALLER__) do
      {module, nil} -> event_line(module, opts)
      {short, origin} -> derived_line(:event, short, origin, opts)
    end
  end

  defp event_line(module, opts) do
    quote do
      cond do
        @datumo_slice ->
          @datumo_slice Map.update!(
                          @datumo_slice,
                          :produces,
                          &(List.wrap(&1) ++ [{:element, unquote(module), unquote(opts)}])
                        )

        @datumo_chapter ->
          # A contract event written with its values (since 0.7.101): the
          # model derives its module, as a slice's line, at the full name
          # (the folder of the slice that will produce it).
          if Datumo.Model.Line.values?(:event, unquote(opts)),
            do:
              Datumo.Model.Derive.define(
                :event,
                unquote(module),
                unquote(opts),
                {nil, false},
                __ENV__
              )

          @datumo_chapter_events {:element, unquote(module), unquote(opts)}

        true ->
          raise ArgumentError, "event #{inspect(unquote(module))} outside a chapter"
      end
    end
  end

  @doc """
  The slice's read model (`Datumo.StateView`). `name:` is its board title
  (default: the slice's). `reads_purposes: [:contracts]`: the purposes whose
  restricted values it may read (`Datumo.Store.Personal.restrict/3`).

  ## Its shape

  Since 0.7.59 a read model may say what it returns, so a screen, OpenAPI
  and MCP know it without running it:

      read_model Catalogue.ReadModel,
        returns: :list,
        fields: [book_id: :string, title: :string, lent: :boolean],
        args: [member_id: :string]

  `returns:` is `:list` (rows) or `:one` (one record, or `nil`); `fields:`
  the fields of a row or of the record (the types are a command's); `args:`
  the parameters a caller sends, which `args/1` turns into the read model's
  arguments (none when `scope/1` fills them). Each scenario of the view
  checks its result against the shape: each declared field a row has
  (atom or string keys) holds a value of its type or `nil`, and one it
  doesn't have is `nil` (since 0.7.72: a list may mix kinds of rows, a
  person and an invitation, each with its own fields); a row with none of
  them fails. A row may hold more than the shape says; the shape is what
  may be shown.

  ## Its next step

  Since 0.7.64 a view may say which of its fields is a row's **next step**:
  the title of the slice the row leads to now, given its state, or `nil`.

      read_model CourseCatalogue.ReadModel,
        returns: :list,
        fields: [course_id: :string, title: :string, next_step: :string],
        next_step: :next_step

  A full course's row leads to "Join waitlist", the others' to "Enroll
  student": what may be done depends on state, which `access` doesn't know,
  so the view says it, and its scenarios show it (each value is checked to
  be a slice of the model). The state changes the scenarios name are the
  view's next steps (`Datumo.Model.next_steps/2`): a screen offers each one
  only on the rows that lead to it. The decider still has the last word.

  ## With its rows (since 0.7.94)

  The line shows what the view shows at this step of the story, and the
  rows are the shape (`Datumo.Model.Line.read_view/2`):

      reads [Slices.OpenCourse.CourseOpened, Slices.EnrollStudent.StudentEnrolled]

      read_model Slices.CourseCatalogue.ReadModel,
        rows: [[course_id: "c1", title: "Elixir 101", capacity: 2,
                seated: derived(2), next_step: step("Join waitlist")]]

  `rows:` is a list (`returns: :list`), `row:` one record (`returns: :one`;
  `row: nil` for none), `args:` the args' values. The fields and their
  types come from the first line of the view that shows a row, owning or
  repeat, and so do the markers: `derived(v)` (the view computes it;
  `derived(v, from: ["Event.field"])` says from what), `from(v,
  "Event.field")` (an event's field by another name), `step("…")` (the
  row's next step). A field without one has the value of the same field of
  an event above (`Datumo.Rules.Carry`). `fields:`, `returns:` and
  `next_step:` are the line without rows; a line has one or the other.
  """
  defmacro read_model(module, opts \\ []),
    do: put(:read_model, element(module, Datumo.Model.Line.markers(opts)))

  @doc """
  The events this step of the view reads: a module or a list.

  Since 0.7.94 each step says its own: the view's owning step the events
  it reads up to there, each repeat (`repeats/2`) the ones new since the
  view's previous step. The view's `reads`, which the runtime wakes on, is
  their union (`Datumo.Rules.LeftOnly`, `ReadsOnce`, `ViewReads` check
  them). A view written the way of before says them all on its line.
  """
  defmacro reads(modules), do: put(:reads, modules)

  @doc "The automation's processor. `name:` is its board title."
  defmacro processor(module, opts), do: put(:processor, element(module, opts))

  @doc """
  The read model whose to-do list the automation works, by name; `:none` when
  the system starts it with no to-do list (it runs when the app boots).
  """
  defmacro todo(name), do: put(:todo, name)

  @doc """
  The to-do view and the row this automation's step works (since 0.7.94):
  `todo "Seats to fill", row: [course_id: "c1", student_id: "dee"]`. The
  story checks that the view shows the row just before the step, that the
  processor's `work/1` turns it into the command line, and that the decider
  turns that into the event lines.
  """
  defmacro todo(name, opts) do
    opts = Datumo.Model.Line.markers(opts)

    quote do
      unquote(put(:todo, name))
      unquote(put(:story, quote(do: %{todo_row: unquote(Keyword.get(opts, :row))})))
    end
  end

  @doc """
  The slice's scenarios. Without this line they're the scenarios module by
  the slice's title (since 0.7.87), in the slice's folder:
  `Courses.Slices.OpenCourse.Scenarios` for "Open course". A slice without
  that module has no scenarios.

  `scenarios Module` names another module (`use Datumo.Model.Scenarios`).

  `scenarios do … end` writes them here, in the slice (since 0.7.87): for a
  slice with few, or a small app. The block is a scenarios module's body,
  with the slice's command and events aliased; the module is the one by the
  title. When they grow, they move to the slice's folder as they are.

      state_change "Open course" do
        command Slices.OpenCourse.OpenCourse
        event Slices.OpenCourse.CourseOpened

        scenarios do
          scenario "A course opens" do
            decide %OpenCourse{course_id: "c1", title: "Elixir", capacity: 2}
            expect {:ok, [%CourseOpened{course_id: "c1"}]}
          end
        end
      end
  """
  defmacro scenarios(do: block) do
    quote do
      unless @datumo_slice,
        do: raise(ArgumentError, "scenarios outside a slice")

      # Compiled once the model's body is read (`__before_compile__/1`): a
      # scenario may name an event a later line derives (since 0.7.95).
      @datumo_inline_scenarios {@datumo_slice.name,
                                Datumo.Model.__inline_modules__(@datumo_slice),
                                unquote(Macro.escape(block)), __ENV__.line}

      @datumo_slice Map.put(
                      @datumo_slice,
                      :scenarios_module,
                      Datumo.Model.derived_module(__MODULE__, @datumo_slice.name, "Scenarios")
                    )
    end
  end

  defmacro scenarios(module), do: put(:scenarios_module, module)

  # Inline scenarios name the slice's command and events by their last
  # segment.
  @doc false
  def __inline_modules__(slice) do
    for part <- [slice.command | List.wrap(slice.produces)],
        module = element_module(part),
        is_atom(module) and module != nil,
        uniq: true,
        do: module
  end

  # The inline scenarios modules, with the slice's command and events aliased.
  defp create_inline_scenarios(env) do
    for {slice, modules, block, line} <-
          env.module |> Module.get_attribute(:datumo_inline_scenarios) |> Enum.reverse() do
      aliases = for module <- modules, do: quote(do: alias(unquote(module)))

      body =
        quote do
          use Datumo.Model.Scenarios, slice: unquote(slice)
          unquote_splicing(aliases)
          unquote(block)
        end

      Module.create(derived_module(env.module, slice, "Scenarios"), body, %{env | line: line})
    end
  end

  defp element_module({:element, module, _opts}), do: module
  defp element_module(module), do: module

  @doc """
  Who may call the slice through the model's entry point (`execute/3`,
  `read/3`): `:public`, or a name the app's identity module knows
  (`access :member`), checked with its `allowed?/2`. A slice without `access`
  can't be called that way. An automation has none: it acts as `:system`.
  See `Datumo.Identity`.
  """
  defmacro access(name), do: put(:access, name)

  @doc """
  The screen the person sees at this step (since 0.7.84): Event Modeling's
  UI element, named as the board names it. Write it where the data flows
  through it: first in a state change (screen → command → events), last in
  a view (events → read model → screen).

      state_view "Course catalogue" do
        read_model …
        reads […]
        access :public
        screen "Course catalogue"
      end

      state_change "Enroll student" do
        screen "Enroll in a course"
        command …
        event …
        access :student
      end

  **A screen is not a channel.** It doesn't limit how a slice is called:
  whether it names a screen or not, a slice with `access` is served on
  every transport, the entry point (`execute/3`, `read/3`), HTTP, MCP and
  the remote CLI, to whoever its `access` allows. A script, a program with
  an API key or an agent over MCP calls the same state change a person
  calls from the screen. Nor is it technical: a screen is a means to
  understand the data flow and the whole feature, for the people who
  model it, where a person reads and where they enter data. It's drawn
  that way (`Datumo.Model.Wireframe`), and nothing about transports is.

  Slices that name the same screen are **one screen** (Dymitruk's "same
  screen across slices"), wherever they are in the model, chapters
  included: a view and the commands offered in place on it, or a subject's
  page (a lot) that shows views of several chapters. A command with a
  screen of its own has its own page, reached from the screen that leads
  to it (`Datumo.Loop.leads_to/1`). A slice without `screen` has no screen
  for a person: no page, and still served on every transport. An
  automation has none: its processor acts.

  The screen holds no fields, layout or words: what it shows and asks for
  are the views' and commands' fields (`screens/1` says where each command
  field comes from), how it looks is the app's. A repeat names its own
  screen (`repeats "…", as: "…", screen: "…"`).
  """
  defmacro screen(name), do: put(:screen, name)

  @doc """
  The people at this step (since 0.7.105): Event Modeling's users, each an
  instance of an actor (Adam's USR, `Bo (Student)`), named in the actor's
  `people:`. Who acts in a state change, who sees a view (several when
  they share it), whom an automation serves. The IDE draws a lane per
  person; a step without `by` sits in its role's lane. Notation only:
  access is still the role.

      actors do
        actor :student, "Student", people: ["Ana", "Bo"]
      end

      state_change "Enroll student" do
        by "Ana"
        ...
      end

      repeats "Enroll student", as: "Bo enrolls", by: "Bo"
  """
  defmacro by(people) do
    quote do
      unless @datumo_slice,
        do: raise(ArgumentError, "by outside a slice")

      @datumo_slice Map.put(
                      @datumo_slice,
                      :by,
                      Datumo.Model.by!(unquote(people), Map.get(@datumo_slice, :name))
                    )
    end
  end

  @doc false
  def by!(people, step) do
    people = List.wrap(people)

    if people == [] or Enum.all?(people, &(is_binary(&1) and String.trim(&1) != "")),
      do: Enum.uniq(people),
      else:
        raise(
          ArgumentError,
          "#{inspect(step)}: by names people (\"Bo\" or [\"Bo\", \"Dee\"]), not #{inspect(people)}"
        )
  end

  @doc """
  Where the slice is in its life. A slice without `status` is live.

      status :deprecated, since: ~D[2026-12-10], sunset: ~D[2027-03-01]

  **Deprecated** runs exactly as before; it's marked wherever the slice is
  seen: the `Deprecation` and `Sunset` headers on the web, `deprecated` in
  OpenAPI, the MCP tool's description, a log warning when it's called, the
  IDE, and `mix datumo.verify`, which also warns once `sunset` has passed.
  Both dates are optional.

      status :retired, since: ~D[2026-12-05]

  **Retired** makes the slice a tombstone: it keeps its name, its kind and
  the events it produces (`event`), and nothing else. `slices/1` leaves it out, so it isn't
  served (a call gets `{:error, :retired_slice}`, 410 on the web), its
  processor won't start, and its scenarios don't run. What stays:

    * its name, reserved: no slice may take it (delete the tombstone to
      bring the slice back);
    * its events: each is produced by a live slice or declared
      `retired "X", because: …`, and its struct can't be deleted (the model
      checks it exists, and the freeze check compares its shape).

  Which slice took its place isn't recorded: that's the board's to show.
  """
  defmacro status(value, opts \\ []), do: put(:status, {value, opts})

  @doc """
  Events views read whose producing slice isn't in the model yet. While an app
  moves into the model slice by slice, this list says what's still outside;
  it should only shrink.

  An entry can also be a type string, for an event no struct carries: a
  retired slice's events stay in the store and a view may keep folding them,
  or the producing slice isn't built yet. A view reads such a type as the
  string (`reads [Slices.LendBook.BookLent, "BookReserved"]`), and only once
  it's declared here.
  """
  defmacro produced_elsewhere(modules) do
    quote do
      @datumo_produced_elsewhere List.wrap(unquote(modules))
    end
  end

  @doc """
  A deployed event whose old records' personal values were moved into the
  vault (since 0.7.45): `mix datumo.store.copy --adopt-personal` writes it,
  once per type, after the copy checked out.

      personal_adopted "UserRegistered", on: ~D[2026-12-20]

  A deployed event can't gain `personal:` fields otherwise: its old records
  would keep the values in the clear (`mix datumo.freeze --check` refuses
  it). Adopted, it may gain them, and drop the tags on them (the copy
  dropped those from the old records).

  Since 0.7.46 the copy also lists the fields it moved, `fields: [:email]`:
  each must stay personal, since the records now hold a vault reference
  where the value was.
  """
  defmacro personal_adopted(type, opts) do
    quote do
      if @datumo_chapter,
        do: raise(ArgumentError, "personal_adopted #{inspect(unquote(type))} inside a chapter")

      @datumo_adopted {unquote(type), unquote(opts)}
    end
  end

  @doc """
  A deployed event no slice produces any more, and why:

      retired "PlotSurveyed", because: :fields

  A deployed event never changes (`Datumo.Rules.FrozenEvents`): a different
  shape (`:fields`), different tags (`:tags`) or a different meaning
  (`:meaning`) is a new event, and the old one is retired. `:dropped` is
  for behaviour taken out with nothing in its place: its slice is gone and
  no new event records that fact. `mix datumo.freeze --report` counts them
  by reason.

  The type stays known to the model, like `produced_elsewhere`: views may read
  it as a string (`reads ["PlotSurveyed", …]`) and scenarios may be given it.
  Which event took its place isn't recorded here: that's the board's to show
  (link the old event where the new one is designed). Readers that need the
  old facts name both types.

  ## Personal values in its old records

  Since 0.7.46 a retired event may say what its old records hold, so their
  personal values can still move into the vault (`mix datumo.store.copy
  --adopt-personal`) and read back like any other's:

      retired Slices.Register.UserRegistered, because: :fields,
        fields: [user_id: :string, email: :string],
        personal: [email: [subject: :user_id, purpose: :account, unique: true]]

      retired "PlotSurveyed", because: :dropped,
        fields: [plot_id: :string, surveyed_by: :string],
        tags: [:plot_id],
        personal: [surveyed_by: [subject: {:user_id, :email}, purpose: :account]]

  The options are `event/2`'s. With its struct kept, they're checked against
  it (and its `@derive {Datumo.Event, personal: …}`); a type string has no
  struct, so it says its `fields:` and `tags:` (the copy keeps those tags),
  and `mix datumo.freeze --check` compares them with the lock. A retired
  slice that `produces` the event says them there instead, once.
  `mix datumo.gen.personal_field` writes either.
  """
  defmacro retired(type, opts) do
    quote do
      if @datumo_chapter,
        do: raise(ArgumentError, "retired #{inspect(unquote(type))} inside a chapter")

      @datumo_retired {unquote(type), unquote(opts)}
    end
  end

  @doc """
  Why the model's personal data is kept, and for how long (since 0.7.38).
  Every `purpose:` an event's `personal:` names is declared here, once:

      personal_purposes do
        purpose :account, erase: :on_request
        purpose :eudr, retain: {5, :years}
      end

  `erase: :on_request`: erased as soon as the person asks. `retain: {n, unit}`
  (`:days`, `:months`, `:years`): kept that long by law, then erased; a
  request meanwhile is recorded and refused. The period runs from the append
  time of the latest event holding the person's data for the purpose, or from
  a date field every such event has (`from: :exported_on`).
  """
  defmacro personal_purposes(do: block) do
    quote do
      if @datumo_chapter,
        do: raise(ArgumentError, "personal_purposes inside a chapter")

      unquote(block)
    end
  end

  @doc """
  A pack (`Datumo.Pack`) in the app's model: its chapters join the model,
  with the app's settings, `hooks:`, `labels:`, `access:` and `except:`.

      pack Datumo.Erasure, version: 1, hooks: Namu.Packs.Erasure, subject: :usuario_id
  """
  defmacro pack(module, opts \\ []) do
    quote do
      if @datumo_chapter,
        do: raise(ArgumentError, "pack #{inspect(unquote(module))} inside a chapter")

      @datumo_packs {unquote(module), unquote(opts)}
    end
  end

  @doc "A purpose, inside `personal_purposes`."
  defmacro purpose(name, opts) do
    quote do
      @datumo_purposes {unquote(name), unquote(opts)}
    end
  end

  @doc """
  The model's old vocabulary (0.7.59–0.7.88, still read): the words for its
  fields, their values and its refusals, once for the whole model. Outside
  any chapter; holds `label/2,3` and `message/2`. See «The old vocabulary»
  above: a refusal's words are now its scenario's `says:`, a field's its
  page's.
  """
  defmacro vocabulary(do: block) do
    quote do
      if @datumo_chapter, do: raise(ArgumentError, "vocabulary inside a chapter")
      if @datumo_in_vocabulary, do: raise(ArgumentError, "vocabulary inside a vocabulary")

      @datumo_in_vocabulary true
      unquote(block)
      @datumo_in_vocabulary false
    end
  end

  @doc """
  A field's words, inside `vocabulary`: `label :due_on, "Due date"`, and an
  enum field's values, `label :format, "Format", values: [ebook: "E-book"]`.
  """
  defmacro label(field, text, opts \\ []) do
    quote do
      unless @datumo_in_vocabulary,
        do: raise(ArgumentError, "label #{inspect(unquote(field))} outside the vocabulary")

      @datumo_vocabulary {:label, unquote(field), unquote(text), unquote(opts)}
    end
  end

  @doc """
  A reason's words, inside `vocabulary`: what a person is told when a slice
  refuses with it, or when the entry point does (`:store_unavailable`,
  `:forbidden`, `:unknown_slice`, `:retired_slice`).
  """
  defmacro message(reason, text) do
    quote do
      unless @datumo_in_vocabulary,
        do: raise(ArgumentError, "message #{inspect(unquote(reason))} outside the vocabulary")

      @datumo_vocabulary {:message, unquote(reason), unquote(text)}
    end
  end

  @doc """
  The slice's own words for the reasons its decider refuses with (since
  0.7.59), over the vocabulary's: `refusals book_already_lent: "…"`. Each
  reason is one its scenarios expect.
  """
  defmacro refusals(messages), do: put(:refusals, messages)

  @doc """
  Who uses the system (since 0.7.61), outside any chapter: an `actor` for
  each `access` the slices name. See «Actors» above and
  `Datumo.Model.Actor`.
  """
  defmacro actors(do: block) do
    quote do
      if @datumo_chapter, do: raise(ArgumentError, "actors inside a chapter")
      if @datumo_in_actors, do: raise(ArgumentError, "actors inside actors")

      @datumo_in_actors true
      unquote(block)
      @datumo_in_actors false
    end
  end

  @doc """
  An actor, inside `actors`: `actor :student`, or `actor :student,
  "Student"` to say it in other words than the name's, with the board's
  `lanes:` it stands for. `home:` (before 0.7.90) is still read, as the
  home page's choice: say it in the app's config now (`datumo_live`).
  """
  defmacro actor(name, label \\ nil, opts \\ []) do
    quote do
      unless @datumo_in_actors,
        do: raise(ArgumentError, "actor #{inspect(unquote(name))} outside `actors`")

      @datumo_actors {unquote(name), unquote(label), unquote(opts)}
    end
  end

  defp element(module, opts) do
    quote do: {:element, unquote(module), unquote(opts)}
  end

  defp put(key, value) do
    quote do
      unless @datumo_slice,
        do: raise(ArgumentError, "#{unquote(key)} outside a slice")

      @datumo_slice Map.put(@datumo_slice, unquote(key), unquote(value))
    end
  end

  defp add(key, list) do
    quote do
      unless @datumo_slice,
        do: raise(ArgumentError, "#{unquote(key)} outside a slice")

      @datumo_slice Map.update!(@datumo_slice, unquote(key), &(List.wrap(&1) ++ unquote(list)))
    end
  end

  defmacro __before_compile__(env) do
    create_inline_scenarios(env)
    name = Module.get_attribute(env.module, :datumo_name)
    chapters = env.module |> Module.get_attribute(:datumo_chapters) |> Enum.reverse()
    elsewhere = Module.get_attribute(env.module, :datumo_produced_elsewhere)
    retired = env.module |> Module.get_attribute(:datumo_retired) |> Enum.reverse()
    purposes = env.module |> Module.get_attribute(:datumo_purposes) |> Enum.reverse()
    packs = env.module |> Module.get_attribute(:datumo_packs) |> Enum.reverse()
    adopted = env.module |> Module.get_attribute(:datumo_adopted) |> Enum.reverse()
    vocabulary = env.module |> Module.get_attribute(:datumo_vocabulary) |> Enum.reverse()
    actors = env.module |> Module.get_attribute(:datumo_actors) |> Enum.reverse()

    {model, problems} =
      build(name, chapters, elsewhere, retired, purposes, packs, adopted, vocabulary)
      |> with_actors(actors)

    # A module the compiler calls `:unavailable` is in this build but couldn't
    # finish compiling: its file has the real error. Raising here would stop
    # the build on "X doesn't exist" and hide it, so the model steps aside and
    # checks again once everything has compiled (`__after_verify__/1`).
    stuck =
      if problems != [],
        do: stuck_modules({chapters, elsewhere, retired, packs}),
        else: []

    if problems != [] and stuck == [] do
      raise CompileError,
        file: env.file,
        line: 0,
        description: problems_message(env.module, problems)
    end

    store = Module.get_attribute(env.module, :datumo_store)
    identity = Module.get_attribute(env.module, :datumo_identity)

    late_check =
      if stuck != [] do
        quote do
          @after_verify __MODULE__
          @doc false
          def __after_verify__(module) do
            Datumo.Model.__late_check__(
              module,
              unquote(
                Macro.escape(
                  {name, chapters, elsewhere, retired, purposes, packs, adopted, vocabulary,
                   actors}
                )
              ),
              unquote(stuck)
            )
          end
        end
      end

    quote do
      unquote(late_check)

      @doc "The model as data."
      def __datumo_model__, do: unquote(Macro.escape(model))

      @doc false
      def __datumo_identity__, do: unquote(identity)

      @doc false
      def __datumo_store__, do: unquote(Macro.escape(store))

      @doc """
      Decides the state change `slice` with `params`, on behalf of `actor`.
      See `Datumo.Entry.execute/6`.
      """
      def execute(slice, params, actor),
        do:
          Datumo.Entry.execute(
            __datumo_model__(),
            Datumo.Store.Personal.over(__MODULE__, unquote(Macro.escape(store))),
            unquote(identity),
            slice,
            params,
            actor
          )

      @doc """
      Reads the state view `view` with `args`, on behalf of `actor`.
      See `Datumo.Entry.read/6`.
      """
      def read(view, args, actor),
        do:
          Datumo.Entry.read(
            __datumo_model__(),
            Datumo.Store.Personal.over(__MODULE__, unquote(Macro.escape(store))),
            unquote(identity),
            view,
            args,
            actor
          )

      @doc """
      Whether `actor` may call the slice `slice`, without running it.
      See `Datumo.Entry.can?/4`.
      """
      def can?(slice, actor),
        do: Datumo.Entry.can?(__datumo_model__(), unquote(identity), slice, actor)

      @doc """
      Tries the state change `slice` with `params` for `actor` without
      writing anything. Experimental. See `Datumo.Entry.try/6`.
      """
      def try(slice, params, actor),
        do:
          Datumo.Entry.try(
            __datumo_model__(),
            Datumo.Store.Personal.over(__MODULE__, unquote(Macro.escape(store))),
            unquote(identity),
            slice,
            params,
            actor
          )

      @doc """
      What `actor` can do now: every state change it may call, tried with
      what it provides. Experimental. See `Datumo.Available.list/5`.
      """
      def available(actor, opts \\ []),
        do:
          Datumo.Available.list(
            __datumo_model__(),
            Datumo.Store.Personal.over(__MODULE__, unquote(Macro.escape(store))),
            unquote(identity),
            actor,
            opts
          )

      @doc """
      Tells the calling process what `actor` can do now, and again when it
      changes. Experimental. See `Datumo.Available.watch/3`.
      """
      def watch_available(actor, opts \\ []), do: Datumo.Available.watch(__MODULE__, actor, opts)

      @doc "The actors the model declares, in order. See `Datumo.Model.Actor`."
      def actors, do: __datumo_model__().actors

      @doc """
      Where `actor` starts: the views it reads and the state changes it may
      start without choosing anything first. See `Datumo.Menu.menu/4`.
      """
      def menu(actor, opts \\ []),
        do: Datumo.Menu.menu(__datumo_model__(), unquote(identity), actor, opts)

      @doc """
      The next steps the view `title` may show on a row: the slices its
      scenarios name in its `next_step:` field. See `Datumo.Model.next_steps/2`.
      """
      def next_steps(title), do: Datumo.Model.next_steps(__MODULE__, title)

      @doc """
      The changeset of the state change `slice`'s command from a form's
      `params`, without its generated fields. See `Datumo.Entry.validate/3`.
      """
      def validate(slice, params), do: Datumo.Entry.validate(__datumo_model__(), slice, params)

      @doc """
      Tells the calling process `{:datumo_view_changed, view}` when the view
      may have changed. See `Datumo.Entry.watch/6`.
      """
      def watch(view, actor, opts \\ []),
        do:
          Datumo.Entry.watch(
            __datumo_model__(),
            Datumo.Store.Personal.over(__MODULE__, unquote(Macro.escape(store))),
            unquote(identity),
            view,
            actor,
            opts
          )

      @doc """
      Who holds a `unique: true` personal value: `{:ok, subject}` or
      `:error`. See `Datumo.Store.Personal.lookup/3`.
      """
      def lookup(field, value), do: Datumo.Store.Personal.lookup(__MODULE__, field, value)
    end
  end

  ## Building and checking

  @doc false
  defp problems_message(module, problems) do
    "the model #{inspect(module)} breaks #{length(problems)} check(s):\n" <>
      Enum.map_join(problems, "\n", &("  * " <> &1))
  end

  # The modules the declarations name that are in this build but stuck.
  defp stuck_modules(declared) do
    declared
    |> modules_in()
    |> Enum.uniq()
    |> Enum.filter(&match?({:error, :unavailable}, Code.ensure_compiled(&1)))
  end

  defp modules_in(term) when is_atom(term) do
    if String.starts_with?(Atom.to_string(term), "Elixir."), do: [term], else: []
  end

  defp modules_in(term) when is_struct(term), do: term |> Map.from_struct() |> modules_in()
  defp modules_in(term) when is_map(term), do: term |> Map.values() |> modules_in()
  defp modules_in(term) when is_list(term), do: Enum.flat_map(term, &modules_in/1)
  defp modules_in(term) when is_tuple(term), do: term |> Tuple.to_list() |> modules_in()
  defp modules_in(_term), do: []

  @doc false
  # Runs once the whole build has compiled, when the model stepped aside for
  # `stuck` modules. If one of them failed, the build has stopped on its real
  # error and this never runs. If they all compiled (one needed the model to
  # compile: a cycle), the model is checked now, against the same declarations.
  def __late_check__(
        module,
        {name, chapters, elsewhere, retired, purposes, packs, adopted, vocabulary, actors},
        stuck
      ) do
    {model, problems} =
      build(name, chapters, elsewhere, retired, purposes, packs, adopted, vocabulary)
      |> with_actors(actors)

    problems =
      if problems == [] and model != module.__datumo_model__(),
        do: [
          "#{Enum.map_join(stuck, ", ", &inspect/1)} needed the model while compiling, " <>
            "so the model was built without them; a slice module mustn't use the model at compile time"
        ],
        else: problems

    if problems != [] do
      raise CompileError, file: "", line: 0, description: problems_message(module, problems)
    end

    :ok
  end

  # The model with its declared actors, and their problems.
  defp with_actors({model, problems}, entries) do
    {actors, found} = Datumo.Model.Actor.build(entries, slices(model))
    model = %{model | actors: actors}
    {model, problems ++ found ++ Datumo.Model.Actor.by_problems(model)}
  end

  def build(
        name,
        declared,
        elsewhere,
        retired \\ [],
        purposes \\ [],
        packs \\ [],
        adopted \\ [],
        vocabulary \\ []
      ) do
    declared = Enum.map(declared, &with_events/1)
    {declared, outcomes} = repeat_outcomes(declared)
    {vocabulary, vocabulary_problems} = Datumo.Model.Vocabulary.build(vocabulary)

    {pack_chapters, pack_uses, pack_problems} =
      Enum.reduce(packs, {[], [], []}, fn {module, opts}, {cs, us, ps} ->
        {chapters, use, problems} = Datumo.Pack.expand(module, opts)
        {cs ++ chapters, us ++ List.wrap(use), ps ++ problems}
      end)

    namespaces = Enum.map(pack_uses, & &1.name)

    pack_problems =
      pack_problems ++
        for(
          n <- Enum.uniq(namespaces -- Enum.uniq(namespaces)),
          do: "two packs use the namespace #{n}"
        )

    pack_types =
      for c <- pack_chapters, e <- Enum.flat_map(c.slices, & &1.produces) ++ c.events, do: e.name

    {retired, retired_problems} = Enum.map_reduce(retired, [], &retirement/2)
    {purposes, purpose_problems} = Enum.map_reduce(purposes, [], &resolve_purpose/2)

    contract_types =
      for {_, _, events} <- declared, {:element, type, _} <- events, is_binary(type), do: type

    undeclared =
      undeclared_types(
        declared,
        elsewhere ++ Enum.map(retired, & &1.type) ++ contract_types ++ pack_types
      )

    {chapters, problems} =
      Enum.map_reduce(declared, [], fn {chapter_name, slices, events}, problems ->
        {slices, more} =
          Enum.map_reduce(slices, [], fn slice, acc ->
            {slice, found} = resolve(slice)
            {slice, acc ++ Enum.map(found, &"#{chapter_name} / #{slice.name}: #{&1}")}
          end)

        {events, found} =
          Enum.map_reduce(events, [], fn event, acc ->
            {element, found} = contract_event(event)
            {element, acc ++ Enum.map(found, &"#{chapter_name} / event #{element.name}: #{&1}")}
          end)

        {%Chapter{name: chapter_name, slices: slices, events: events}, problems ++ more ++ found}
      end)

    {elsewhere, elsewhere_problems} = Enum.map_reduce(elsewhere, [], &event_name/2)

    model = %__MODULE__{
      name: name,
      chapters: chapters ++ pack_chapters,
      produced_elsewhere: elsewhere,
      retired: retired,
      purposes: purposes,
      packs: pack_uses,
      vocabulary: vocabulary
    }

    model = mark_outcomes(model, outcomes)
    {adopted, adopted_problems} = Enum.map_reduce(adopted, [], &adoption/2)
    model = %{model | personal_adopted: adopted}
    {model, repeat_line_problems} = repeat_lines(model)
    {model, view_line_problems} = view_lines(model)
    repeat_line_problems = repeat_line_problems ++ view_line_problems

    {model,
     vocabulary_problems ++
       adopted_problems ++
       adoption_problems(model) ++
       pack_problems ++
       problems ++
       elsewhere_problems ++
       retired_problems ++
       purpose_problems ++
       undeclared ++
       model_problems(model) ++
       retirement_problems(model) ++
       personal_problems(model) ++ repeat_problems(model) ++ repeat_line_problems}
  end

  # Another outcome on the timeline (since 0.7.111): a repeat of a state
  # change or an automation whose event line names an event its original's
  # lines don't. The event is the slice's (its decider decides between the
  # outcomes): it joins the original's events, resolved as they are, and is
  # marked as told by that repeat (`Element.outcome_of`), so the original's
  # step doesn't show it and the story tells it where the repeat stands. The
  # first repeat that names it tells it.
  defp repeat_outcomes(declared) do
    originals =
      for {_, slices, _} <- declared,
          %Slice{type: type} = s <- slices,
          type in [:state_change, :automation],
          into: %{},
          do: {s.name, s}

    found =
      for {_, slices, _} <- declared,
          %Slice{type: :repeat} = r <- slices,
          original = Map.get(originals, r.repeats),
          original != nil,
          {:element, module, _} = line <- List.wrap(r.produces),
          module not in line_modules(original),
          do: {original.name, module, r.name, line}

    found = Enum.uniq_by(found, fn {name, module, _, _} -> {name, module} end)

    declared =
      Enum.map(declared, fn {chapter, slices, events} ->
        slices =
          Enum.map(slices, fn s ->
            case for {name, _, _, line} <- found, name == s.name, do: line do
              [] -> s
              lines -> %{s | produces: List.wrap(s.produces) ++ lines}
            end
          end)

        {chapter, slices, events}
      end)

    {declared, Map.new(found, fn {name, module, repeat, _} -> {{name, module}, repeat} end)}
  end

  defp line_modules(%Slice{produces: produces}),
    do: for({:element, module, _} <- List.wrap(produces), do: module)

  defp mark_outcomes(model, outcomes) when outcomes == %{}, do: model

  defp mark_outcomes(%__MODULE__{} = model, outcomes) do
    chapters =
      Enum.map(model.chapters, fn chapter ->
        slices =
          Enum.map(chapter.slices, fn
            # A repeat's lines are read later (`repeat_lines/1`).
            %Slice{type: :repeat} = s ->
              s

            s ->
              produces =
                Enum.map(List.wrap(s.produces), fn e ->
                  case Map.get(outcomes, {s.name, e.module}) do
                    nil -> e
                    repeat -> %{e | outcome_of: repeat}
                  end
                end)

              %{s | produces: produces}
          end)

        %{chapter | slices: slices}
      end)

    %{model | chapters: chapters}
  end

  # A repeat's lines (`repeats "…", as: "…" do … end`): the original's
  # command and events, with values only, every field.
  defp repeat_lines(%__MODULE__{} = model) do
    originals = for {_, s} <- all_slices(model), into: %{}, do: {s.name, s}

    {chapters, problems} =
      Enum.map_reduce(model.chapters, [], fn chapter, problems ->
        {slices, found} =
          Enum.map_reduce(chapter.slices, [], fn
            %Slice{type: :repeat} = r, acc ->
              {r, more} = repeat_line(r, Map.get(originals, r.repeats))
              {r, acc ++ Enum.map(more, &"#{chapter.name} / #{r.name}: #{&1}")}

            slice, acc ->
              {slice, acc}
          end)

        {%{chapter | slices: slices}, problems ++ found}
      end)

    {%{model | chapters: chapters}, problems}
  end

  defp repeat_line(%Slice{} = r, original) do
    lines =
      case original do
        %Slice{type: :state_view} -> [:read_model, :reads]
        _ -> []
      end

    # An automation's repeat says its to-do row (since 0.7.112): the
    # original's view, by name, with the row this step works.
    lines =
      case original do
        %Slice{type: :automation, todo: todo} when r.todo == todo -> [:todo | lines]
        _ -> lines
      end

    extra =
      for key <- [:decider, :read_model, :reads, :processor, :todo, :access, :scenarios_module],
          key not in lines,
          Map.get(r, key) not in [nil, []],
          do:
            "`#{key}` in a repeat: a repeat's block holds its lines (command and events; " <>
              "a view's reads and read model) only; the rest is the original's"

    {r, problems} = repeat_lines_of(r, original)
    {r, row_problems} = repeat_todo_row(r)
    {r, extra ++ problems ++ row_problems}
  end

  defp repeat_todo_row(%Slice{todo: todo, story: %{todo_row: row} = story} = r)
       when todo != nil and row != nil do
    {row, problems} = Datumo.Model.Line.read_todo_row(row)
    {%{r | todo: nil, story: %{story | todo_row: row}}, problems}
  end

  defp repeat_todo_row(%Slice{} = r), do: {%{r | todo: nil}, []}

  defp repeat_lines_of(%Slice{} = r, %Slice{type: :state_view} = original) do
    {reads, p1} = r.reads |> List.wrap() |> Enum.map_reduce([], &event_name/2)

    {read_model, p2} =
      case r.read_model do
        nil ->
          {nil, []}

        {:element, module, opts} ->
          cond do
            original.read_model == nil or module != original.read_model.module ->
              {nil,
               [
                 "#{inspect(module)} isn't the read model of the view it repeats" <>
                   if(original.read_model,
                     do: " (#{inspect(original.read_model.module)})",
                     else: ""
                   )
               ]}

            not Datumo.Model.Line.view_values?(opts) ->
              {nil,
               [
                 "#{inspect(module)}: a repeat's read model line shows its rows " <>
                   "(rows: […] or row: […]), and args: when the view takes them"
               ]}

            (extra = Keyword.keys(opts) -- [:args, :rows, :row]) != [] ->
              {nil,
               [
                 "#{inspect(module)}: a repeat's read model line has args:, rows: or row:, " <>
                   "not #{inspect(extra)}: the rest is the original's"
               ]}

            true ->
              {_opts, story, problems} = Datumo.Model.Line.read_view(module, opts)
              {%{original.read_model | story: story}, problems}
          end
      end

    {%{r | reads: [], read_model: read_model, story: %{reads: reads}}, p1 ++ p2}
  end

  defp repeat_lines_of(%Slice{command: nil, produces: []} = r, _original), do: {r, []}

  defp repeat_lines_of(%Slice{} = r, nil), do: {%{r | command: nil, produces: []}, []}

  defp repeat_lines_of(%Slice{} = r, %Slice{} = original) do
    cond do
      original.type not in [:state_change, :automation] ->
        {%{r | command: nil, produces: []},
         ["a repeat with lines repeats a state change, an automation or a view"]}

      true ->
        {command, p1} =
          case r.command do
            nil ->
              {nil, ["a repeat's lines say the command too"]}

            {:element, module, opts} ->
              repeat_element(module, opts, original.command, "the command")
          end

        by_module = Map.new(original.produces, &{&1.module, &1})

        {produces, p2} =
          Enum.map_reduce(List.wrap(r.produces), [], fn {:element, module, opts}, acc ->
            case Map.get(by_module, module) do
              # The outcome this repeat tells: its line is the event's, read
              # with the original's (markers and all).
              %Element{outcome_of: told} = e when told == r.name ->
                {e, acc}

              original ->
                {e, found} = repeat_element(module, opts, original, "an event")
                {e, acc ++ found}
            end
          end)

        {%{r | command: command, produces: Enum.reject(produces, &is_nil/1)}, p1 ++ p2}
    end
  end

  # A view's lines across the timeline (since 0.7.94): the reads of each
  # step make the view's `reads` (their union, in order); the first line that
  # shows a row says the shape (fields, types, markers, next step); every
  # line's rows and args fit it.
  defp view_lines(%__MODULE__{} = model) do
    titles = MapSet.new(all_slices(model), fn {_, s} -> s.name end)

    lines =
      for {chapter, step} <- steps(model),
          view = view_of(step, model),
          view != nil,
          do: {view, chapter, step}

    by_view = Enum.group_by(lines, &elem(&1, 0), fn {_, chapter, step} -> {chapter, step} end)

    shapes =
      for {view, steps} <- by_view, into: %{} do
        {view, view_shape(steps, titles)}
      end

    chapters =
      Enum.map(model.chapters, fn chapter ->
        slices =
          Enum.map(chapter.slices, fn
            %Slice{type: :state_view, name: name} = s when is_map_key(shapes, name) ->
              {union, shape, _} = Map.fetch!(shapes, name)
              read_model = with_shape(s.read_model, shape)
              %{s | reads: union, read_model: read_model}

            s ->
              s
          end)

        %{chapter | slices: slices}
      end)

    problems = for {_, {_, _, found}} <- shapes, p <- found, do: p
    {%{model | chapters: chapters}, problems}
  end

  defp view_of(%Slice{type: :state_view, name: name, status: status}, _model)
       when status != :retired,
       do: name

  defp view_of(%Slice{type: :repeat, repeats: original, story: %{reads: _}}, _model),
    do: original

  defp view_of(_step, _model), do: nil

  defp with_shape(%Element{} = read_model, %{fields: fields, next_step: next_step})
       when fields != nil,
       do: %{
         read_model
         | fields: read_model.fields || fields,
           next_step: read_model.next_step || next_step
       }

  defp with_shape(read_model, _shape), do: read_model

  defp view_shape(steps, titles) do
    union =
      steps
      |> Enum.flat_map(fn {_, step} -> (step.story && step.story[:reads]) || [] end)
      |> Enum.uniq()

    stories =
      for {chapter, step} <- steps,
          %Element{story: %{} = story} <- [step.read_model],
          do: {chapter, step, story}

    first = Enum.find(stories, fn {_, _, story} -> story.shows end)
    shape = if first, do: elem(first, 2), else: nil
    owning = Enum.find(steps, fn {_, step} -> step.type == :state_view end)

    say = fn chapter, step, message -> "#{chapter} / #{step.name}: #{message}" end

    owning_problems =
      case owning do
        {chapter, %Slice{read_model: %Element{story: nil}} = view} ->
          if stories != [],
            do: [
              say.(
                chapter,
                view,
                "its repeats show rows, its own line doesn't: write its rows " <>
                  "(`rows: []` when it shows none)"
              )
            ],
            else: []

        _ ->
          []
      end

    problems =
      owning_problems ++
        for {chapter, step, story} <- stories,
            problem <- line_problems(story, shape, first, step, owning, titles),
            do: say.(chapter, step, problem)

    next_step =
      if shape, do: Enum.find_value(shape.marks, fn {f, m} -> if m == :step, do: f end)

    {union, %{fields: shape && shape.fields, next_step: next_step}, problems}
  end

  defp line_problems(story, shape, first, step, owning, titles) do
    first_step = first && elem(first, 1)

    one =
      case owning do
        {_, %Slice{read_model: %Element{story: %{one: one}}}} -> one
        _ -> story.one
      end

    first? = first_step != nil and first_step.name == step.name
    shape_problems = if first?, do: story.shape_problems, else: []

    marked =
      if Datumo.Model.Line.view_marked?(story) and first_step != nil and not first?,
        do: [
          "markers go on the first line that shows a row of the view " <>
            "(#{inspect(first_step.name)}); this one shows values only"
        ],
        else: []

    kind =
      if story.one != one,
        do: ["the view returns #{if one, do: "one record (row:)", else: "a list (rows:)"}"],
        else: []

    types = Map.new((shape && shape.fields) || [])

    cells =
      if shape do
        for row <- List.wrap(story.rows || story.row),
            {field, value} <- row,
            problem <-
              (case Map.fetch(types, field) do
                 :error ->
                   [
                     "field #{field} isn't one of the view's (#{Enum.map_join(Map.keys(types), ", ", &to_string/1)})"
                   ]

                 {:ok, type} ->
                   case Datumo.Model.Line.cast_problem(type, value) do
                     nil -> []
                     p -> ["field #{field} (#{field_type_name(type)}) #{p}"]
                   end
               end),
            uniq: true,
            do: problem
      else
        []
      end

    steps =
      if shape do
        for {field, :step} <- shape.marks,
            row <- List.wrap(story.rows || story.row),
            value = row[field],
            is_binary(value),
            not MapSet.member?(titles, value),
            uniq: true,
            do: "#{field}: step(#{inspect(value)}) isn't a slice of the model"
      else
        []
      end

    shape_problems ++ marked ++ kind ++ cells ++ steps
  end

  defp repeat_element(module, _opts, nil, what),
    do: {nil, ["#{inspect(module)} isn't #{what} of the slice it repeats"]}

  defp repeat_element(module, opts, %Element{module: module} = original, _what) do
    {values, problems} = Datumo.Model.Line.read_repeat(module, opts, original.fields)

    {%{original | story: values && %{values: values, sources: [], derived: [], typed: []}},
     problems}
  end

  defp repeat_element(module, _opts, %Element{module: other}, what),
    do: {nil, ["#{inspect(module)} isn't #{what} of the slice it repeats (#{inspect(other)})"]}

  defp with_events({chapter, slices}), do: {chapter, slices, []}
  defp with_events({_, _, _} = chapter), do: chapter

  # An event of the contract no slice produces yet: a struct, checked like a
  # produced one, or a type string with its fields and tags as declared.
  defp contract_event({:element, type, opts}) when is_binary(type) do
    {opts, option_problems} = options(type, opts, [:fields, :tags, :personal])
    {fields, field_problems} = declared_fields(type, opts)

    {tags, paths, tag_problems} =
      case Keyword.fetch(opts, :tags) do
        :error ->
          {nil, [], []}

        {:ok, tags} ->
          case Datumo.Event.Any.tag_paths(tags) do
            {:ok, paths} ->
              {paths |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort(), paths, []}

            :error ->
              {nil, [], ["`tags:` is a list of fields (or name: path), not #{inspect(tags)}"]}
          end
      end

    {personal, personal_problems} = declared_personal(type, opts, fields, paths)

    {%Element{name: type, tags: tags, fields: fields, personal: personal},
     option_problems ++ field_problems ++ tag_problems ++ personal_problems}
  end

  # A contract event with its values (since 0.7.101) reads as a slice's
  # event line: its options from the values, its story kept on the element.
  defp contract_event({:element, _module, _opts} = element) do
    {element, story, problems} = read_line(:event, element)
    {event, more} = event_element(element, [])
    {%{event | story: story}, problems ++ more}
  end

  @becauses [:fields, :tags, :meaning, :dropped]

  @shape [:fields, :tags, :personal]

  defp retirement({type, opts}, problems) do
    module = if is_atom(type), do: type
    {name, problems} = event_name(type, problems)
    say = &"retired #{inspect(name)}: #{&1}"
    because = Keyword.get(opts, :because)
    unknown = Keyword.keys(opts) -- [:because | @shape]

    problems =
      problems ++
        if(unknown != [], do: [say.("unknown option(s) #{inspect(unknown)}")], else: []) ++
        if(because in @becauses,
          do: [],
          else: [say.("`because:` is one of #{inspect(@becauses)}, not #{inspect(because)}")]
        )

    retirement = %Retirement{type: name, because: because, module: module}

    case Keyword.take(opts, @shape) do
      [] ->
        {retirement, problems}

      shape ->
        {element, shape_problems} = retired_shape(type, shape)

        {%{
           retirement
           | fields: element.fields,
             tags: element.tags,
             paths: element_paths(type, shape),
             personal: element.personal
         }, problems ++ Enum.map(shape_problems, &say.(&1))}
    end
  end

  # What a retired event's old records hold (since 0.7.46): checked against
  # its struct while it's kept, like a produced event; a type string's is
  # checked against the lock instead (`Datumo.Freeze`).
  defp retired_shape(type, shape) when is_binary(type) do
    cond do
      not Keyword.has_key?(shape, :fields) ->
        {%Element{name: type}, ["a type string's shape needs its `fields:`"]}

      not Keyword.has_key?(shape, :tags) ->
        {%Element{name: type},
         ["a type string's shape needs its `tags:` (`[]` for none): the copy keeps them"]}

      true ->
        contract_event({:element, type, shape})
    end
  end

  defp retired_shape(module, shape), do: event_element({:element, module, shape}, [])

  defp element_paths(type, shape) do
    case Keyword.fetch(shape, :tags) do
      {:ok, tags} ->
        case Datumo.Event.Any.tag_paths(tags),
          do: (
            {:ok, paths} -> paths
            :error -> []
          )

      :error when is_atom(type) ->
        Module.concat(Datumo.Event, type).spec().paths

      :error ->
        []
    end
  rescue
    _ -> []
  end

  # Runs on the built model: the types are names by now.
  defp retirement_problems(%__MODULE__{retired: retired} = model) do
    producers =
      Enum.group_by(
        for({_, s} <- slices(model), e <- s.produces, do: {e.name, s.name}),
        &elem(&1, 0),
        &elem(&1, 1)
      )

    types = Enum.map(retired, & &1.type)
    accounted = MapSet.new(Map.keys(producers) ++ types)

    # A removed pack's events are the pack's to account for.
    unaccounted =
      for {chapter, s} <- tombstones(model),
          s.pack == nil,
          e <- s.produces,
          not MapSet.member?(accounted, e.name),
          uniq: true,
          do:
            "#{chapter} / #{s.name}: #{e.name} is produced only by this retired slice; " <>
              "declare it `retired #{inspect(e.name)}, because: …`"

    in_tombstones =
      Map.new(for {_, s} <- tombstones(model), e <- s.produces, do: {e.name, s.name})

    unaccounted ++
      for(
        %Retirement{type: type, fields: fields} <- retired,
        fields != nil,
        slice = in_tombstones[type],
        do:
          "retired #{inspect(type)}: the retired slice #{inspect(slice)} produces it; " <>
            "say its fields there (`event #{type}, fields: …`), once"
      ) ++
      Enum.map(Enum.uniq(types -- Enum.uniq(types)), &"retired #{inspect(&1)} is declared twice") ++
      for(
        %Retirement{type: type} <- retired,
        slice <- Map.get(producers, type, []),
        do:
          "retired #{inspect(type)}: the slice #{inspect(slice)} still produces it; " <>
            "a retired event is one no slice produces any more"
      )
  end

  # A view may read a type string only when the model declares it in
  # `produced_elsewhere`: an event with no struct is said once, on purpose.
  # Runs on the slices as declared, before modules become names.
  defp undeclared_types(chapters, elsewhere) do
    declared = for type <- elsewhere, is_binary(type), into: MapSet.new(), do: type

    for {chapter, slices, _events} <- chapters,
        slice <- slices,
        type <- List.wrap(slice.reads),
        is_binary(type),
        not MapSet.member?(declared, type),
        do:
          "#{chapter} / #{slice.name}: reads the type #{inspect(type)}, which has no struct; " <>
            "declare it in `produced_elsewhere`"
  end

  defp resolve(%Slice{type: :repeat} = slice), do: {slice, []}

  defp resolve(%Slice{} = slice) do
    {slice, p0} = resolve_status(slice)
    {slice, stories, p_lines} = read_lines(slice)

    {command, p1} =
      resolve_element(slice.command, :struct, nil, [
        :name,
        :fields,
        :generated,
        :optional,
        :labels,
        :values,
        :one_of
      ])

    {decider, p2} = resolve_module(slice.decider, Datumo.StateChange)

    p2 =
      if :decider in slice.derived,
        do:
          Enum.map(p2, fn problem ->
            problem <>
              " (the decider by the slice's title; `decider` names another module)"
          end),
        else: p2

    {produces, p3} = slice.produces |> List.wrap() |> Enum.map_reduce([], &event_element/2)
    {reads_purposes, p8} = reads_purposes(slice.read_model)

    {read_model, p4} =
      resolve_element(slice.read_model, Datumo.StateView, slice.name, [
        :name,
        :reads_purposes,
        :labels,
        :values,
        :returns,
        :fields,
        :args,
        :next_step
      ])

    {reads, p5} = slice.reads |> List.wrap() |> Enum.map_reduce([], &event_name/2)
    {processor, p6} = resolve_element(slice.processor, :module, nil, [:name])

    slice = %{
      slice
      | command: command,
        decider: decider,
        produces: produces,
        read_model: read_model,
        reads: reads,
        processor: processor,
        reads_purposes: reads_purposes
    }

    slice = attach_stories(slice, stories) |> with_origins()
    p_input = input_problems(slice)
    {slice, p7} = resolve_scenarios(slice)
    {slice, p9} = resolve_refusals(slice)
    {slice, p10} = resolve_says(slice)
    slice = %{slice | derived: []}

    {slice,
     p0 ++
       p_lines ++
       p_input ++
       p1 ++
       p2 ++
       p3 ++
       p4 ++ p5 ++ p6 ++ shape_problems(slice) ++ p7 ++ p8 ++ p9 ++ p10 ++ screen_problems(slice)}
  end

  # A command's and its events' lines with values (`Datumo.Model.Line`):
  # read into the options they stand for, their stories kept aside.
  defp read_lines(%Slice{} = slice) do
    {command, command_story, p1} = read_line(:command, slice.command)

    {produces, {stories, p2}} =
      slice.produces
      |> List.wrap()
      |> Enum.map_reduce({[], []}, fn element, {stories, problems} ->
        {element, story, found} = read_line(:event, element)
        {element, {stories ++ [story], problems ++ found}}
      end)

    {read_model, view_story, p3} = read_view_line(slice.read_model)
    {todo_row, p4} = read_todo_row(slice)

    {%{slice | command: command, produces: produces, read_model: read_model},
     %{command: command_story, events: stories, view: view_story, todo_row: todo_row},
     p1 ++ p2 ++ p3 ++ p4}
  end

  defp read_view_line({:element, module, opts} = element) do
    if Datumo.Model.Line.view_values?(opts) do
      {opts, story, problems} = Datumo.Model.Line.read_view(module, opts)
      {{:element, module, opts}, story, problems}
    else
      {element, nil, []}
    end
  end

  defp read_view_line(element), do: {element, nil, []}

  defp read_todo_row(%Slice{type: :automation, story: %{todo_row: row}}) when row != nil,
    do: Datumo.Model.Line.read_todo_row(row)

  defp read_todo_row(%Slice{story: %{todo_row: row}}) when row != nil,
    do: {nil, ["`todo …, row:` goes on an automation"]}

  defp read_todo_row(_slice), do: {nil, []}

  defp read_line(kind, {:element, module, opts} = element) do
    cond do
      Datumo.Model.Line.values?(kind, opts) ->
        {opts, story, problems} = Datumo.Model.Line.read(kind, module, opts)
        {{:element, module, opts}, story, problems}

      Datumo.Model.Line.both?(kind, opts) ->
        {element, nil,
         [
           "#{inspect(module)}: a line has values or `fields:`, never both: the values " <>
             "are the shape now; remove `fields:` (and say tags, generated and optional " <>
             "fields with markers)"
         ]}

      true ->
        {element, nil, []}
    end
  end

  defp read_line(_kind, element), do: {element, nil, []}

  defp attach_stories(%Slice{} = slice, %{
         command: command_story,
         events: stories,
         view: view_story,
         todo_row: todo_row
       }) do
    read_model =
      case slice.read_model do
        %Element{} = r -> %{r | story: view_story}
        other -> other
      end

    story =
      case slice.type do
        :state_view -> %{reads: slice.reads}
        :automation -> %{todo_row: todo_row}
        _ -> nil
      end

    slice = %{slice | read_model: read_model, story: story}

    command =
      case slice.command do
        %Element{} = c -> %{c | story: command_story}
        other -> other
      end

    produces =
      if length(stories) == length(slice.produces),
        do: Enum.zip_with(slice.produces, stories, &%{&1 | story: &2}),
        else: slice.produces

    %{slice | command: command, produces: produces}
  end

  # Each line's module: derived, the app's by `own(…)`, or the form of
  # before (since 0.7.95, `Datumo.Model.Derive`).
  defp with_origins(%Slice{origins: origins} = slice) do
    origin = fn
      %Element{module: module} = e -> %{e | origin: Map.get(origins, module)}
      other -> other
    end

    %{
      slice
      | command: origin.(slice.command),
        produces: Enum.map(List.wrap(slice.produces), origin),
        origins: %{}
    }
  end

  # `validates_input` and `generated(v)` with no source: the slice's Input
  # module, the app's leaf.
  defp input_problems(%Slice{command: %Element{} = command} = slice) do
    leaf? =
      command.origin == :derived and command.story != nil and
        Enum.any?(command.story.sources, &match?({_, :leaf}, &1))

    needs =
      if(slice.input != nil and command.origin == :derived, do: [{:validate, 1}], else: []) ++
        if leaf?, do: [{:generated, 2}], else: []

    module = slice.input || if(leaf?, do: Datumo.Model.Derive.input_module(command.module))

    own_input =
      if slice.input != nil and command.origin != :derived,
        do: [
          "validates_input goes with a command the model derives; " <>
            "#{inspect(command.module)} checks its input in its own changeset/2"
        ],
        else: []

    missing =
      for {fun, arity} <- needs,
          not (Code.ensure_compiled(module) == {:module, module} and
                 function_exported?(module, fun, arity)),
          do:
            "#{inspect(module)}.#{fun}/#{arity} doesn't exist: " <>
              if(fun == :validate,
                do: "the slice validates_input",
                else: "a field is `generated(v)` with no source"
              )

    own_input ++ missing
  end

  defp input_problems(%Slice{input: input}) when input != nil,
    do: ["validates_input goes on a slice with a command"]

  defp input_problems(_slice), do: []

  defp screen_problems(%Slice{screen: nil}), do: []

  defp screen_problems(%Slice{type: :automation}),
    do: ["an automation has no screen: it acts as `:system`, nobody sees it"]

  defp screen_problems(%Slice{screen: screen}) do
    if screen_name?(screen),
      do: [],
      else: ["`screen` takes the screen's name, a non-empty string, not #{inspect(screen)}"]
  end

  defp screen_name?(name), do: is_binary(name) and String.trim(name) != ""

  # A refusal scenario's `says:` (since 0.7.87) is the slice's words for its
  # reason, as `refusals` says them: one sentence per reason in a slice.
  defp resolve_says(%Slice{scenarios: scenarios} = slice) when is_list(scenarios) do
    said =
      for %Scenario{error: error, says: text} <- scenarios,
          is_binary(error) and is_binary(text),
          do: {String.to_atom(error), text}

    conflicts =
      for {reason, texts} <- Enum.group_by(said, &elem(&1, 0), &elem(&1, 1)),
          length(Enum.uniq(texts)) > 1,
          do:
            "scenarios say :#{reason} in different words: #{Enum.map_join(Enum.uniq(texts), " / ", &inspect/1)}"

    # Why a step refuses (`because:`, since 0.7.108): one wording per reason
    # too, when scenarios give it.
    reasons_why =
      for %Scenario{error: error, because: why} <- scenarios,
          is_binary(error) and is_binary(why),
          do: {error, why}

    because_conflicts =
      for {reason, whys} <- Enum.group_by(reasons_why, &elem(&1, 0), &elem(&1, 1)),
          length(Enum.uniq(whys)) > 1,
          do:
            "scenarios give :#{reason} different `because:`: #{Enum.map_join(Enum.uniq(whys), " / ", &inspect/1)}"

    said = Enum.uniq_by(said, &elem(&1, 0))

    disagree =
      for {reason, text} <- said,
          own = Keyword.get(slice.refusals, reason),
          own != nil and own != text,
          do: "`refusals` and a scenario's `says:` give :#{reason} different words"

    refusals = said ++ Enum.reject(slice.refusals, fn {r, _} -> Keyword.has_key?(said, r) end)
    {%{slice | refusals: refusals}, conflicts ++ because_conflicts ++ disagree}
  end

  defp resolve_says(slice), do: {slice, []}

  # A slice's own words for its refusals: reasons its scenarios expect.
  defp resolve_refusals(%Slice{refusals: []} = slice), do: {slice, []}

  defp resolve_refusals(%Slice{status: :retired} = slice), do: {slice, []}
  defp resolve_refusals(%Slice{type: :state_view} = slice), do: {slice, []}

  defp resolve_refusals(%Slice{refusals: refusals} = slice) do
    if Datumo.Model.Vocabulary.words?(refusals) do
      expected = expected_refusals(slice)

      problems =
        cond do
          slice.scenarios == nil ->
            [
              "`refusals` needs the slice's scenarios: a reason no scenario expects " <>
                "is a guess"
            ]

          true ->
            for {reason, _} <- refusals,
                to_string(reason) not in expected,
                do:
                  "`refusals` names #{inspect(reason)}, which no scenario of the slice expects" <>
                    if(expected == [],
                      do: "",
                      else: " (they expect #{Enum.map_join(expected, ", ", &(":" <> &1))})"
                    )
        end

      dups = Keyword.keys(refusals)

      {slice,
       problems ++
         for(
           r <- Enum.uniq(dups -- Enum.uniq(dups)),
           do: "`refusals` says #{inspect(r)} twice"
         )}
    else
      {%{slice | refusals: []},
       ["`refusals` is a keyword list of reason: \"words\", not #{inspect(refusals)}"]}
    end
  end

  @doc """
  The reasons a slice's scenarios expect its decider to refuse with, as
  strings, in order, each once.
  """
  def expected_refusals(%Slice{scenarios: scenarios}) do
    for %{error: error} <- scenarios || [], error != nil, uniq: true, do: to_string(error)
  end

  # The purposes a read model may read while restricted (`read_model Mod,
  # reads_purposes: [:contracts]`): atoms, checked against the declared
  # purposes on the built model.
  defp reads_purposes({:element, _module, opts}) do
    case Keyword.get(List.wrap(opts), :reads_purposes, []) do
      list when is_list(list) ->
        if Enum.all?(list, &is_atom/1),
          do: {list, []},
          else: {[], ["`reads_purposes:` is a list of purposes (atoms), not #{inspect(list)}"]}

      other ->
        {[], ["`reads_purposes:` is a list of purposes (atoms), not #{inspect(other)}"]}
    end
  end

  defp reads_purposes(_), do: {[], []}

  @statuses [:deprecated, :retired]

  defp resolve_status(%Slice{status: nil} = slice), do: {slice, []}

  defp resolve_status(%Slice{status: {status, opts}} = slice) do
    opts = if Keyword.keyword?(opts), do: opts, else: [{:__bad__, opts}]
    unknown = Keyword.keys(opts) -- [:since, :sunset]
    since = Keyword.get(opts, :since)
    sunset = Keyword.get(opts, :sunset)

    problems =
      if(status in @statuses,
        do: [],
        else: ["`status` is one of #{inspect(@statuses)}, not #{inspect(status)}"]
      ) ++
        if(unknown != [], do: ["`status` has no option(s) #{inspect(unknown)}"], else: []) ++
        for(
          {key, value} <- [since: since, sunset: sunset],
          value != nil and not is_struct(value, Date),
          do: "`status` `#{key}:` is a date (~D[…]), not #{inspect(value)}"
        ) ++
        if(status == :retired and sunset != nil,
          do: ["a retired slice has no `sunset:` (it's past it)"],
          else: []
        ) ++
        if(
          is_struct(since, Date) and is_struct(sunset, Date) and
            Date.compare(sunset, since) == :lt,
          do: ["`status` `sunset:` comes before `since:`"],
          else: []
        )

    status = if status in @statuses, do: status

    {%{slice | status: status, since: since, sunset: sunset}, problems}
  end

  defp resolve_scenarios(%Slice{scenarios_module: nil} = slice), do: {slice, []}
  defp resolve_scenarios(%Slice{status: :retired} = slice), do: {slice, []}

  defp resolve_scenarios(%Slice{scenarios_module: module} = slice) do
    if :scenarios_module in slice.derived and not scenarios_module?(module),
      do: {%{slice | scenarios_module: nil}, []},
      else: resolve_scenarios_module(slice, module)
  end

  # The scenarios by the slice's title are there only when that module is a
  # scenarios module: a slice without scenarios has none.
  defp scenarios_module?(module) do
    match?({:module, _}, Code.ensure_compiled(module)) and
      Datumo.Exported.exported?(module, :__datumo_scenarios__, 0)
  end

  defp resolve_scenarios_module(slice, module) do
    with {:module, _} <- Code.ensure_compiled(module),
         true <- Datumo.Exported.exported?(module, :__datumo_scenarios__, 0) do
      %{slice: owner, scenarios: metas} = module.__datumo_scenarios__()
      {scenarios, problems} = Enum.map_reduce(metas, [], &scenario(&1, &2, slice))
      names = Enum.map(scenarios, & &1.name)

      problems =
        if(owner != slice.name,
          do: ["#{inspect(module)} has the scenarios of #{inspect(owner)}"],
          else: []
        ) ++
          if(scenarios == [], do: ["#{inspect(module)} has no scenarios"], else: []) ++
          for(
            name <- Enum.uniq(names -- Enum.uniq(names)),
            do: "scenario #{inspect(name)} is declared twice"
          ) ++ problems

      {%{slice | scenarios: scenarios}, problems}
    else
      {:error, _} ->
        {slice, ["#{inspect(module)} doesn't exist"]}

      false ->
        {slice, ["#{inspect(module)} isn't a scenarios module (use Datumo.Model.Scenarios)"]}
    end
  end

  defp scenario(meta, problems, %Slice{} = slice) do
    say = fn message -> "scenario #{inspect(meta.name)}: #{message}" end
    expected = if slice.type == :state_view, do: :read, else: :decide

    action =
      if meta.action == expected,
        do: [],
        else: [say.("#{article(slice.type)} #{kind(slice)}'s scenario says `#{expected}`")]

    {command, command_problems} = scenario_command(meta, slice, say)
    {given, given_problems} = scenario_events(meta.given, say, "given")

    produced = Map.new(slice.produces, &{&1.module, &1.name})

    {then, then_problems} =
      case meta.then do
        nil ->
          {nil, []}

        modules ->
          {names, found} = scenario_events(modules, say, "expect")

          not_produced =
            for module <- modules,
                is_atom(module),
                not Map.has_key?(produced, module),
                do: say.("expects #{inspect(module)}, which the slice doesn't produce")

          {names, found ++ not_produced}
      end

    scenario = %Scenario{
      name: meta.name,
      given: given,
      when: command,
      then: then,
      error: meta.error,
      says: Map.get(meta, :says),
      because: Map.get(meta, :because),
      line: Map.get(meta, :line),
      draft: Map.get(meta, :draft, false)
    }

    {scenario, problems ++ action ++ command_problems ++ given_problems ++ then_problems}
  end

  defp scenario_command(%{action: :decide, input: nil}, _slice, say),
    do: {nil, [say.("decides something that isn't a struct literal")]}

  defp scenario_command(%{action: :decide, input: input}, %Slice{command: %Element{} = c}, say) do
    if input == c.module,
      do: {c.name, []},
      else:
        {nil,
         [say.("decides %#{inspect(input)}{}, not the slice's command #{inspect(c.module)}")]}
  end

  defp scenario_command(_meta, _slice, _say), do: {nil, []}

  defp scenario_events(nil, _say, _what), do: {nil, []}

  defp scenario_events(events, say, what) do
    Enum.map_reduce(events, [], fn
      {:unknown, expr}, acc ->
        {expr, acc ++ [say.("#{what} #{expr}: not an event struct or a %{type: …} map")]}

      type, acc when is_binary(type) ->
        {type, acc}

      module, acc ->
        {name, found} = event_name(module, [])
        {name, acc ++ Enum.map(found, &say.(&1))}
    end)
  end

  defp resolve_element(nil, _kind, _default, _allowed), do: {nil, []}

  defp resolve_element({:element, module, opts}, kind, default, allowed) do
    {module, problems} = resolve_module(module, kind)
    {opts, option_problems} = options(module, opts, allowed)
    {fields, field_problems} = declared_fields(module, opts)
    {marks, mark_problems} = declared_marks(module, opts, fields, allowed)

    {words, word_problems} =
      Datumo.Model.Vocabulary.element_words(module, opts, fields, kind, problems == [])

    {shape, shape_problems} =
      if kind == Datumo.StateView,
        do: Datumo.Model.Shape.declared(module, opts, fields),
        else: {%{}, []}

    default = default || module |> Module.split() |> List.last()

    drift =
      if problems == [] and fields != nil and kind == :struct,
        do: field_drift(module, fields) ++ mark_drift(module, marks),
        else: []

    {%Element{
       name: Keyword.get(opts, :name, default),
       module: module,
       fields: fields,
       generated: marks[:generated],
       optional: marks[:optional],
       labels: words[:labels],
       values: words[:values],
       returns: shape[:returns],
       args: shape[:args],
       next_step: shape[:next_step],
       one_of: if(kind == :struct, do: Keyword.get(opts, :one_of))
     },
     problems ++
       option_problems ++
       field_problems ++ mark_problems ++ word_problems ++ shape_problems ++ drift}
  end

  # A command's `generated:` and `optional:`: field names the model declares.
  # With `fields:` and without them, they are `[]`; without `fields:`, unknown.
  defp declared_marks(module, opts, fields, allowed) do
    for key <- [:generated, :optional], key in allowed, reduce: {%{}, []} do
      {marks, problems} ->
        say = &"#{inspect(module)}: `#{key}:` #{&1}"

        case {Keyword.fetch(opts, key), fields} do
          {:error, nil} ->
            {marks, problems}

          {:error, _} ->
            {Map.put(marks, key, []), problems}

          {{:ok, names}, fields} ->
            cond do
              not (is_list(names) and Enum.all?(names, &is_atom/1)) ->
                {marks, problems ++ [say.("is a list of field names, not #{inspect(names)}")]}

              fields == nil ->
                {marks, problems ++ [say.("needs the command's `fields:`")]}

              (unknown = names -- Keyword.keys(fields)) != [] ->
                {marks,
                 problems ++
                   [say.("names #{Enum.map_join(unknown, ", ", &inspect/1)}, not a field")]}

              true ->
                {Map.put(marks, key, names), problems}
            end
        end
    end
  end

  # The code's `use Datumo.Command, generated: …, optional: …` against the
  # model's (a plain struct has neither).
  defp mark_drift(module, marks) do
    for {key, declared} <- Enum.sort(marks),
        fun = :"__datumo_#{key}__",
        Datumo.Exported.exported?(module, fun, 0),
        code = apply(module, fun, []),
        Enum.sort(code) != Enum.sort(declared),
        do:
          "the #{key} fields of #{inspect(module)} differ from the model's: " <>
            "#{inspect(declared)} in the model, #{inspect(code)} in the code"
  end

  defp options(module, opts, allowed) do
    if Keyword.keyword?(opts) do
      unknown = Keyword.keys(opts) -- allowed

      {opts,
       if(unknown != [],
         do: ["#{inspect(module)}: unknown option(s) #{inspect(unknown)}"],
         else: []
       )}
    else
      {[], ["#{inspect(module)}: options are a keyword list, not #{inspect(opts)}"]}
    end
  end

  defp declared_fields(module, opts) do
    case Keyword.fetch(opts, :fields) do
      :error ->
        {nil, []}

      {:ok, fields} ->
        if Keyword.keyword?(fields) do
          names = Keyword.keys(fields)

          {fields,
           for(
             {name, type} <- fields,
             not field_type?(type),
             do:
               "#{inspect(module)}: field #{name} has the type #{inspect(type)}; " <>
                 "a field's type is one of #{inspect(@field_types)} or {:array, type}"
           ) ++
             for(
               name <- Enum.uniq(names -- Enum.uniq(names)),
               do: "#{inspect(module)}: field #{name} is declared twice"
             )}
        else
          {nil,
           [
             "#{inspect(module)}: `fields:` is a keyword list (name: type), not #{inspect(fields)}"
           ]}
        end
    end
  end

  @doc false
  def field_type?({:array, type}), do: field_type?(type)
  def field_type?(type), do: type in @field_types

  # The model's fields against the code's: names always, types where the code
  # has them (an Ecto schema's; a plain struct has none).
  defp field_drift(module, declared) do
    code = code_fields(module)
    model = Map.new(declared)
    only_model = for {name, _} <- declared, not Map.has_key?(code, name), do: name
    only_code = code |> Map.keys() |> Enum.reject(&Map.has_key?(model, &1)) |> Enum.sort()

    types =
      for {name, type} <- declared,
          Map.has_key?(code, name),
          code[name] != :any,
          code[name] != type,
          do: "#{name} is #{inspect(type)} in the model, #{inspect(code[name])} in the code"

    parts =
      if(only_model != [], do: ["only in the model: #{Enum.join(only_model, ", ")}"], else: []) ++
        if(only_code != [], do: ["only in the code: #{Enum.join(only_code, ", ")}"], else: []) ++
        types

    if parts == [],
      do: [],
      else: [
        "the fields of #{inspect(module)} differ from the model's: #{Enum.join(parts, "; ")}"
      ]
  end

  defp code_fields(module) do
    if Datumo.Exported.exported?(module, :__schema__, 1) do
      Map.new(module.__schema__(:fields), &{&1, module.__schema__(:type, &1)})
    else
      module.__struct__() |> Map.from_struct() |> Map.new(fn {key, _} -> {key, :any} end)
    end
  end

  defp resolve_module(nil, _kind), do: {nil, []}

  defp resolve_module(module, kind) do
    case Code.ensure_compiled(module) do
      {:module, _} -> {module, kind_problems(module, kind)}
      {:error, _} -> {module, ["#{inspect(module)} doesn't exist"]}
    end
  end

  defp kind_problems(_module, :module), do: []

  defp kind_problems(module, :struct) do
    if Datumo.Exported.exported?(module, :__struct__, 0),
      do: [],
      else: ["#{inspect(module)} isn't a struct"]
  end

  defp kind_problems(module, behaviour) do
    behaviours =
      module.module_info(:attributes) |> Keyword.get_values(:behaviour) |> List.flatten()

    if behaviour in behaviours,
      do: [],
      else: ["#{inspect(module)} doesn't implement #{inspect(behaviour)}"]
  end

  defp event_element({:element, module, opts}, problems) do
    {element, found} = event_element(module, [])
    {opts, option_problems} = options(module, opts, [:fields, :tags, :personal])
    {fields, field_problems} = declared_fields(module, opts)
    event? = found == [] and is_atom(module)

    paths =
      case {Keyword.fetch(opts, :tags), event?} do
        {{:ok, tags}, _} ->
          case Datumo.Event.Any.tag_paths(tags),
            do: (
              {:ok, paths} -> paths
              :error -> []
            )

        {:error, true} ->
          Module.concat(Datumo.Event, module).spec().paths

        _ ->
          []
      end

    {personal, personal_problems} = declared_personal(module, opts, fields, paths)

    drift =
      if(event? and fields != nil, do: field_drift(module, fields), else: []) ++
        if(event? and Keyword.has_key?(opts, :tags),
          do: tag_drift(module, Keyword.fetch!(opts, :tags)),
          else: []
        ) ++ if(event?, do: personal_drift(module, personal), else: [])

    {%{element | fields: fields, personal: personal},
     problems ++ found ++ option_problems ++ field_problems ++ personal_problems ++ drift}
  end

  defp event_element(module, problems) do
    {name, problems} = event_name(module, problems)
    {%Element{name: name, module: module, tags: event_tags(module)}, problems}
  end

  # An event's `personal:`: which fields hold personal data, whose, why, and
  # what a reader gets once they're erased. `nil` when the model says none.
  @personal_options [:subject, :purpose, :forgotten, :unique]

  defp declared_personal(name, opts, fields, paths) do
    say = &"#{if is_binary(name), do: name, else: inspect(name)}: `personal:` #{&1}"

    case Keyword.fetch(opts, :personal) do
      :error ->
        {nil, []}

      {:ok, declared} ->
        cond do
          fields == nil ->
            {nil, [say.("needs the event's `fields:`")]}

          not (Keyword.keyword?(declared) and Enum.all?(declared, &Keyword.keyword?(elem(&1, 1)))) ->
            {nil,
             [
               say.(
                 "is a keyword list (field: [subject: …, purpose: …]), not #{inspect(declared)}"
               )
             ]}

          true ->
            types = Map.new(fields)
            names = Keyword.keys(declared)

            problems =
              for(
                {field, field_opts} <- declared,
                p <- personal_field_problems(field, field_opts, types, names),
                do: say.(p)
              ) ++
                for(name <- Enum.uniq(names -- Enum.uniq(names)), do: say.("names #{name} twice")) ++
                for(
                  {tag, [source | _]} <- paths,
                  source in names,
                  uniq: true,
                  do:
                    "#{if is_binary(name), do: name, else: inspect(name)}: the tag #{inspect(tag)} comes from " <>
                      "the personal field #{source}; a tag can't hold personal data (tag an id instead)"
                )

            personal =
              for {field, field_opts} <- declared do
                {field,
                 %{
                   subject: field_opts[:subject],
                   purpose: field_opts[:purpose],
                   forgotten: Keyword.get(field_opts, :forgotten, ""),
                   unique: Keyword.get(field_opts, :unique, false)
                 }}
              end

            {personal, problems}
        end
    end
  end

  defp personal_field_problems(field, opts, types, personal) do
    type = Map.get(types, field)
    subject = opts[:subject]

    cond do
      type == nil ->
        ["names #{field}, not a field"]

      (unknown = Keyword.keys(opts) -- @personal_options) != [] ->
        ["#{field}: unknown option(s) #{inspect(unknown)}"]

      true ->
        [
          cond do
            match?({s, f} when is_atom(s) and is_atom(f) and s != nil and f != nil, subject) ->
              cond do
                type != :string ->
                  "#{field}: a subject found by its value (#{inspect(subject)}) needs a :string field"

                Keyword.get(opts, :unique, false) ->
                  "#{field}: a subject found by its value can't be `unique:` itself"

                true ->
                  nil
              end

            not is_atom(subject) or subject == nil ->
              "#{field}: `subject:` names the field that says whose it is, " <>
                "or {subject, field}: whoever holds this value as their unique field"

            not Map.has_key?(types, subject) ->
              "#{field}: the subject #{inspect(subject)} isn't a field"

            subject in personal ->
              "#{field}: the subject #{subject} is personal itself; a subject is an id"

            true ->
              nil
          end,
          if(not (is_atom(opts[:purpose]) and opts[:purpose] != nil),
            do: "#{field}: `purpose:` names a purpose of `personal_purposes`"
          ),
          cond do
            not Keyword.has_key?(opts, :forgotten) and type != :string ->
              "#{field}: a #{inspect(type)} field says what it reads as once erased (`forgotten:`)"

            Keyword.has_key?(opts, :forgotten) and not forgotten?(opts[:forgotten], type) ->
              "#{field}: `forgotten:` #{inspect(opts[:forgotten])} isn't a #{inspect(type)} as an event's data holds it"

            true ->
              nil
          end,
          cond do
            not is_boolean(Keyword.get(opts, :unique, false)) ->
              "#{field}: `unique:` is true or false"

            Keyword.get(opts, :unique, false) and type != :string ->
              "#{field}: only a :string field can be `unique:`"

            true ->
              nil
          end
        ]
        |> Enum.reject(&is_nil/1)
    end
  end

  # A forgotten value as the event's data holds it: decoded JSON, so a date
  # or an instant is a string. `nil` is always allowed, said on purpose.
  defp forgotten?(nil, _type), do: true
  defp forgotten?(value, :string), do: is_binary(value)
  defp forgotten?(value, :integer), do: is_integer(value)

  defp forgotten?(value, type) when type in [:float, :decimal],
    do: is_number(value) or is_binary(value)

  defp forgotten?(value, :boolean), do: is_boolean(value)
  defp forgotten?(value, :map), do: is_map(value)
  defp forgotten?(value, {:array, _}), do: is_list(value)
  defp forgotten?(value, _date_or_time), do: is_binary(value)

  # The code's `@derive {Datumo.Event, personal: …}` against the model's: the
  # derive is what keeps personal fields out of `inspect/1`.
  defp personal_drift(module, personal) do
    model = personal |> List.wrap() |> Enum.map(&elem(&1, 0)) |> Enum.sort()
    code = Module.concat(Datumo.Event, module).spec() |> Map.get(:personal, []) |> Enum.sort()

    if model == code,
      do: [],
      else: [
        "the personal fields of #{inspect(module)} differ from the model's: " <>
          "#{inspect(model)} in the model, #{inspect(code)} in the code " <>
          "(`@derive {Datumo.Event, …, personal: #{inspect(model)}}`)"
      ]
  end

  @units [:days, :months, :years]

  defp resolve_purpose({name, opts}, problems) do
    say = &"purpose #{inspect(name)}: #{&1}"
    opts = if Keyword.keyword?(opts), do: opts, else: []
    unknown = Keyword.keys(opts) -- [:erase, :retain, :from, :ground]

    found =
      [
        if(not is_atom(name), do: say.("its name is an atom")),
        if(unknown != [], do: say.("unknown option(s) #{inspect(unknown)}")),
        case {opts[:erase], opts[:retain]} do
          {:on_request, nil} ->
            nil

          {nil, {n, unit}} when is_integer(n) and n > 0 and unit in @units ->
            nil

          {nil, nil} ->
            say.("says `erase: :on_request` or `retain: {n, unit}`")

          {nil, other} ->
            say.(
              "`retain:` is {n, unit} with unit one of #{inspect(@units)}, not #{inspect(other)}"
            )

          {:on_request, _} ->
            say.("says `erase:` or `retain:`, not both")

          {other, _} ->
            say.("`erase:` is :on_request, not #{inspect(other)}")
        end,
        if(opts[:from] != nil and opts[:retain] == nil, do: say.("`from:` goes with `retain:`")),
        if(opts[:from] != nil and not is_atom(opts[:from]),
          do: say.("`from:` names a date field")
        ),
        if(opts[:ground] != nil and not is_binary(opts[:ground]),
          do: say.("`ground:` is a string: the law or reason the data is kept")
        )
      ]
      |> Enum.reject(&is_nil/1)

    {%Purpose{
       name: name,
       erase: opts[:erase],
       retain: opts[:retain],
       from: opts[:from],
       ground: opts[:ground]
     }, problems ++ found}
  end

  @date_types [:date, :utc_datetime, :naive_datetime]

  # On the built model: each personal field's purpose is declared, and a
  # purpose's `from:` is a date field of every event that names the purpose.
  defp personal_problems(model) do
    purposes = Map.new(model.purposes, &{&1.name, &1})
    names = Enum.map(model.purposes, & &1.name)

    Enum.map(Enum.uniq(names -- Enum.uniq(names)), &"purpose #{inspect(&1)} is declared twice") ++
      lookup_problems(model) ++
      for(
        {chapter, s} <- all_slices(model),
        p <- s.reads_purposes,
        not Map.has_key?(purposes, p),
        do:
          "#{chapter} / #{s.name}: `reads_purposes:` names #{inspect(p)}, " <>
            "which `personal_purposes` doesn't declare"
      ) ++
      for {element, field, %{purpose: purpose}} <- personal_fields(model),
          problem <-
            (case Map.fetch(purposes, purpose) do
               :error ->
                 [
                   "#{element.name}: the personal field #{field} has the purpose #{inspect(purpose)}, " <>
                     "which `personal_purposes` doesn't declare"
                 ]

               {:ok, %Purpose{from: nil}} ->
                 []

               {:ok, %Purpose{from: from}} ->
                 if Keyword.get(element.fields, from) in @date_types,
                   do: [],
                   else: [
                     "#{element.name}: the purpose #{inspect(purpose)} runs from #{from}, " <>
                       "which isn't a date field of this event"
                   ]
             end),
          uniq: true,
          do: problem
  end

  # A subject found by its value, `{subject, field}`: some event declares
  # `field` unique for `subject`, so the vault holds who has each value.
  defp lookup_problems(model) do
    fields = personal_fields(model)

    unique =
      MapSet.new(for {_, f, %{subject: s, unique: true}} <- fields, is_atom(s), do: {s, f})

    for {element, field, %{subject: {_, _} = lookup}} <- fields,
        not MapSet.member?(unique, lookup),
        uniq: true,
        do:
          "#{element.name}: the personal field #{field} finds its subject by #{inspect(lookup)}, " <>
            "but no event declares #{elem(lookup, 1)} unique for #{elem(lookup, 0)}"
  end

  defp personal_fields(model) do
    elements =
      for({_, s} <- all_slices(model), e <- s.produces, do: e) ++
        for({_, e} <- contract_events(model), do: e) ++
        for(
          %Retirement{personal: [_ | _]} = r <- model.retired,
          do: %Element{name: r.type, module: r.module, fields: r.fields, personal: r.personal}
        )

    for %Element{personal: [_ | _] = personal} = e <- elements,
        {field, opts} <- personal,
        do: {e, field, opts}
  end

  @doc """
  The personal fields of every event the model produces or declares, by type:
  `%{"UserRegistered" => [email: %{subject: :user_id, purpose: :account,
  forgotten: "", unique: true}]}`. What the personal-data store layer keeps out of
  the store (since 0.7.38).
  """
  def personal(%__MODULE__{} = model) do
    model
    |> personal_fields()
    |> Enum.group_by(fn {e, _, _} -> e.name end, fn {_, field, opts} -> {field, opts} end)
    |> Map.new(fn {type, fields} -> {type, Enum.uniq(fields)} end)
  end

  defp tag_drift(module, tags) do
    case Datumo.Event.Any.tag_paths(tags) do
      {:ok, paths} ->
        code = Module.concat(Datumo.Event, module).spec().paths

        if Enum.sort(paths) == Enum.sort(code),
          do: [],
          else: [
            "the tags of #{inspect(module)} differ from the model's: " <>
              "#{inspect(tags)} in the model, #{inspect(Datumo.Event.Any.derive_tags(code))} in the code"
          ]

      :error ->
        ["#{inspect(module)}: `tags:` is a list of fields (or name: path), not #{inspect(tags)}"]
    end
  end

  defp event_tags(module) when is_atom(module) do
    impl = Module.concat(Datumo.Event, module)

    if Code.ensure_loaded?(impl) and Datumo.Exported.exported?(impl, :spec, 0),
      do: impl.spec().tags |> Enum.map(&to_string/1) |> Enum.uniq() |> Enum.sort()
  end

  defp event_tags(_type), do: nil

  # A type string: an event no struct carries. `build/3` checks it's declared.
  defp adoption({type, opts}, problems) do
    {type, problems} = event_name(type, problems)
    on = if Keyword.keyword?(opts), do: Keyword.get(opts, :on)
    say = &"personal_adopted #{inspect(type)}: #{&1}"

    problems =
      problems ++
        if(is_struct(on, Date),
          do: [],
          else: [say.("`on:` is the date of the copy (~D[…]), not #{inspect(on)}")]
        ) ++
        if(Keyword.keyword?(opts) and Keyword.keys(opts) -- [:on, :fields] != [],
          do: [say.("unknown option(s) #{inspect(Keyword.keys(opts) -- [:on, :fields])}")],
          else: []
        )

    fields = if Keyword.keyword?(opts), do: Keyword.get(opts, :fields)

    problems =
      problems ++
        if(fields == nil or (is_list(fields) and fields != [] and Enum.all?(fields, &is_atom/1)),
          do: [],
          else: [
            say.(
              "`fields:` lists the fields the copy moved into the vault, not #{inspect(fields)}"
            )
          ]
        )

    {%{type: type, on: on, fields: fields}, problems}
  end

  defp adoption_problems(%__MODULE__{personal_adopted: adopted} = model) do
    types = Enum.map(adopted, & &1.type)
    personal = personal(model)

    Enum.map(
      Enum.uniq(types -- Enum.uniq(types)),
      &"personal_adopted #{inspect(&1)} is declared twice"
    ) ++
      for(
        type <- Enum.uniq(types),
        not Map.has_key?(personal, type),
        do: "personal_adopted #{inspect(type)}: the model declares no personal field of it"
      ) ++
      for(
        %{type: type, fields: [_ | _] = fields} <- adopted,
        Map.has_key?(personal, type),
        missing = fields -- Keyword.keys(personal[type]),
        missing != [],
        do:
          "personal_adopted #{inspect(type)}: #{Enum.map_join(missing, ", ", &to_string/1)} " <>
            "moved into the vault, so it stays personal (its records hold a vault reference)"
      )
  end

  defp event_name(type, problems) when is_binary(type), do: {type, problems}

  defp event_name(module, problems) do
    impl = Module.concat(Datumo.Event, module)

    with {:module, _} <- Code.ensure_compiled(module),
         {:module, _} <- Code.ensure_compiled(impl),
         true <- Datumo.Exported.exported?(impl, :spec, 0) do
      {impl.spec().type, problems}
    else
      _ ->
        {inspect(module), problems ++ ["#{inspect(module)} isn't an event (derive Datumo.Event)"]}
    end
  end

  defp shape_problems(%Slice{status: :retired} = s) do
    for key <- [
          :command,
          :decider,
          :read_model,
          :reads,
          :processor,
          :todo,
          :scenarios_module,
          :access,
          :refusals
        ],
        Map.get(s, key) not in [nil, []],
        do: "a retired slice keeps only what it `produces`, not `#{key}`"
  end

  defp shape_problems(%Slice{type: :state_change} = s) do
    missing(s, [:command, :decider, :produces]) ++
      extra(s, [:read_model, :reads, :processor, :todo]) ++ access_problems(s)
  end

  defp shape_problems(%Slice{type: :state_view} = s) do
    missing(s, [:read_model, :reads]) ++
      extra(s, [:command, :decider, :produces, :processor, :todo, :refusals]) ++
      access_problems(s)
  end

  defp shape_problems(%Slice{type: :automation} = s) do
    missing(s, [:processor, :todo, :command, :decider, :produces]) ++
      extra(s, [:read_model, :reads, :access])
  end

  defp access_problems(%Slice{access: access}) when is_nil(access) or is_atom(access), do: []

  defp access_problems(%Slice{access: access}),
    do: ["`access` is a name (an atom), not #{inspect(access)}"]

  defp missing(slice, keys) do
    for key <- keys,
        Map.get(slice, key) in [nil, []],
        do: "#{article(slice.type)} #{kind(slice)} needs `#{key}`"
  end

  defp extra(slice, keys) do
    for key <- keys,
        Map.get(slice, key) not in [nil, []],
        do: "#{article(slice.type)} #{kind(slice)} has no `#{key}`"
  end

  defp kind(%Slice{type: type}), do: type |> to_string() |> String.replace("_", " ")

  # A repeat shows a live slice of the model, under a title of its own.
  defp repeat_problems(model) do
    live = MapSet.new(slices(model), fn {_, s} -> s.name end)
    retired = MapSet.new(tombstones(model), fn {_, s} -> s.name end)
    repeated = MapSet.new(repeats(model), fn {_, r} -> r.name end)
    titles = Enum.map(steps(model), fn {_, s} -> s.name end)

    Enum.map(
      Enum.uniq(titles -- Enum.uniq(titles)) |> Enum.filter(&MapSet.member?(repeated, &1)),
      &"step #{inspect(&1)} is declared twice (a repeat's title is a step's title: unique)"
    ) ++
      for(
        {chapter, r} <- repeats(model),
        problem <- repeat_problem(r.repeats, live, retired, repeated),
        do: "#{chapter} / #{r.name}: #{problem}"
      ) ++
      for %Chapter{name: name, slices: slices} <- model.chapters,
          Enum.any?(slices, &(&1.status == :retired)),
          not Enum.any?(slices, &(&1.type != :repeat and &1.status != :retired)),
          %Slice{type: :repeat} = r <- slices,
          do:
            "#{name} / #{r.name}: a retired chapter (only tombstones) tells no story " <>
              "to repeat a step in; drop the repeat"
  end

  defp repeat_problem(original, live, retired, repeated) do
    cond do
      MapSet.member?(live, original) -> []
      MapSet.member?(retired, original) -> ["it repeats a retired slice; drop the repeat"]
      MapSet.member?(repeated, original) -> ["it repeats a repeat; name the original slice"]
      true -> ["there's no slice #{inspect(original)} to repeat"]
    end
  end

  defp model_problems(model) do
    slices = slices(model)
    names = Enum.map(slices, fn {_, s} -> s.name end)
    duplicated = Enum.uniq(names -- Enum.uniq(names))
    retired_names = for {chapter, s} <- tombstones(model), do: {s.name, chapter}

    reserved =
      for {name, chapter} <- retired_names,
          count =
            Enum.count(names, &(&1 == name)) +
              Enum.count(retired_names, fn {n, _} -> n == name end),
          count > 1,
          uniq: true,
          do:
            "slice #{inspect(name)} is retired in chapter #{inspect(chapter)}; " <>
              "a retired name isn't reused (delete the tombstone to bring the slice back)"

    produced =
      MapSet.new(
        # A removed pack's events stay in the store: readable.
        for({_, s} <- slices, e <- s.produces, do: e.name) ++
          model.produced_elsewhere ++
          Enum.map(model.retired, & &1.type) ++
          for({_, e} <- contract_events(model), do: e.name) ++
          for({_, %Slice{pack: %{}} = s} <- tombstones(model), e <- s.produces, do: e.name)
      )

    views = for {_, %Slice{type: :state_view} = s} <- slices, s.read_model, do: s.read_model.name

    unproduced_given =
      for {chapter, s} <- slices,
          scenario <- s.scenarios || [],
          type <- Enum.uniq(scenario.given || []),
          not MapSet.member?(produced, type),
          do:
            "#{chapter} / #{s.name}: scenario #{inspect(scenario.name)} is given #{type}, " <>
              "which no slice of the model produces (if a slice outside the model does, list it in `produced_elsewhere`)"

    shared_processors =
      for {_, %Slice{type: :automation, processor: %Element{module: m}} = s} <- slices,
          m != nil do
        {m, s.name}
      end
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.filter(fn {_, names} -> length(names) > 1 end)
      |> Enum.sort()
      |> Enum.map(fn {m, names} ->
        "processor #{inspect(m)} runs #{length(names)} automations " <>
          "(#{Enum.map_join(names, ", ", &inspect/1)}): a processor runs one automation; " <>
          "make it one command whose decider chooses between the outcomes"
      end)

    Enum.map(duplicated, &"slice #{inspect(&1)} is declared twice") ++
      contract_problems(model, slices) ++
      reserved ++
      shared_processors ++
      unproduced_given ++
      for {chapter, s} <- slices,
          problem <-
            Enum.map(Enum.reject(s.reads, &MapSet.member?(produced, &1)), fn type ->
              "reads #{type}, which no slice of the model produces (if a slice outside the model does, list it in `produced_elsewhere`)"
            end) ++
              if(s.type == :automation and s.todo not in views and s.todo not in [nil, :none],
                do: ["its todo #{inspect(s.todo)} isn't a state view of the model"],
                else: []
              ),
          do: "#{chapter} / #{s.name}: #{problem}"
  end

  ## Comparing two models

  @doc """
  Where the steps of a chapter stand in another order than in the reference
  (since 0.7.103), as `{chapter, message}`, one per chapter. Only the steps
  both have in that chapter count (slices and repeats; retired slices
  don't), so a step on one side only or in another chapter changes nothing
  here: `diff/2` tells those. Chapter order isn't compared: it is the
  model's declaration order, which a reference doesn't hold. A warning, not
  a difference: an order that breaks what a step reads fails on its own
  (left-only). `mix datumo.reorder` puts the model in the reference's order.
  """
  def order_diff(%__MODULE__{} = code, %__MODULE__{} = reference) do
    retired = MapSet.new(tombstones(code), fn {_, s} -> s.name end)
    ref = Map.new(reference.chapters, &{&1.name, Enum.map(&1.slices, fn s -> s.name end)})

    for chapter <- code.chapters,
        ref_order = Map.get(ref, chapter.name, []),
        shared =
          MapSet.new(chapter.slices, & &1.name)
          |> MapSet.intersection(MapSet.new(ref_order))
          |> MapSet.difference(retired),
        mine = for(s <- chapter.slices, s.name in shared, do: s.name),
        theirs = Enum.filter(ref_order, &(&1 in shared)),
        mine != theirs do
      {here, there} = mine |> Enum.zip(theirs) |> Enum.find(fn {m, t} -> m != t end)

      {chapter.name,
       "#{chapter.name}: the reference has #{inspect(there)} before #{inspect(here)}; " <>
         "the model has it after (mix datumo.reorder)"}
    end
  end

  @doc """
  The differences between a model in code and a reference model, as
  `{slice_name, message}`: slices on one side only, a different kind, any part
  whose names differ (command, produced events, read model, events read,
  processor, to-do list), and an event's tags when the reference knows them;
  since 0.7.99, what each view step reads where the reference says it
  (`step_reads`); since 0.7.102, a step's `screen` where the reference names
  one.
  Chapters don't count: a slice can move between chapters without changing
  what it does. Retired slices (tombstones) aren't compared, and neither is a
  slice's `status`: a modelling tool's translator leaves retired slices out
  of the reference. Every slice of the reference is expected in the code: the
  reference holds only what should be built.
  """
  def diff(%__MODULE__{} = code, %__MODULE__{} = reference) do
    code_slices = Map.new(slices(code), fn {_, s} -> {s.name, s} end)
    ref_slices = Map.new(slices(reference), fn {_, s} -> {s.name, s} end)

    retired = MapSet.new(tombstones(code), fn {_, s} -> s.name end)

    missing =
      for name <- Map.keys(ref_slices) -- Map.keys(code_slices),
          do:
            if(MapSet.member?(retired, name),
              do: {name, "#{name}: retired in the model, still to be built in the reference"},
              else: {name, "#{name}: in the reference, not in the model"}
            )

    # A pack's slices come from the pack, not the board: missing from the
    # reference is how the board leaves them.
    invented =
      for name <- Map.keys(code_slices) -- Map.keys(ref_slices),
          code_slices[name].pack == nil,
          do: {name, "#{name}: in the model, not in the reference"}

    differing =
      for {name, c} <- code_slices,
          r = ref_slices[name],
          r != nil,
          message <- compare(c, r),
          do: {name, "#{name}: #{message}"}

    # The events of the contract no slice produces yet, against the
    # reference's event of the same type (produced or in its contract).
    contract = for %Chapter{pack: nil} = c <- code.chapters, e <- c.events, do: e

    reference_events =
      for({_, s} <- slices(reference), e <- s.produces, do: e) ++
        for {_, e} <- contract_events(reference), do: e

    contract_differing =
      for message <-
            tag_differences(contract, reference_events) ++
              field_differences(contract, reference_events),
          do: {"(contract)", message}

    Enum.sort(
      missing ++
        invented ++
        differing ++
        contract_differing ++
        repeat_differences(code, reference) ++
        step_reads_differences(code, reference) ++ repeat_by_differences(code, reference)
    )
  end

  # Who is at each repeat (since 0.7.105), where the reference says it.
  defp repeat_by_differences(code, reference) do
    code_by = for {_, %Slice{type: :repeat} = s} <- steps(code), into: %{}, do: {s.name, s.by}

    for {_, %Slice{type: :repeat, by: [_ | _] = by} = r} <- steps(reference),
        now = Map.get(code_by, r.name),
        now != nil and now != by,
        do:
          {r.name, "#{r.name}: by #{inspect(now)} in the model, #{inspect(by)} in the reference"}
  end

  # What each view step reads (since 0.7.99), where the reference says it
  # (`step_reads`): the owning step and each repeat. The union is compared
  # with the slice's `reads`.
  defp step_reads_differences(code, reference) do
    index = fn model ->
      for {_, %Slice{story: %{reads: reads}} = s} <- steps(model),
          s.type in [:state_view, :repeat],
          into: %{},
          do: {s.name, reads |> Enum.map(&to_string/1) |> Enum.sort()}
    end

    code_reads = index.(code)

    for {name, ref} <- index.(reference),
        now = Map.get(code_reads, name),
        now != nil and now != ref,
        do:
          {name,
           "#{name}: reads #{inspect(now)} at this step in the model, #{inspect(ref)} in the reference"}
  end

  # Repeats: the same title, repeating the same slice, in the same chapter.
  defp repeat_differences(code, reference) do
    index = fn model -> Map.new(repeats(model), fn {c, r} -> {r.name, {c, r.repeats}} end) end
    code_repeats = index.(code)
    ref_repeats = index.(reference)

    for(
      {name, {_, original}} <- ref_repeats,
      not Map.has_key?(code_repeats, name),
      do: {name, "#{name}: repeats #{inspect(original)} in the reference, not in the model"}
    ) ++
      for(
        {name, {_, original}} <- code_repeats,
        not Map.has_key?(ref_repeats, name),
        do: {name, "#{name}: repeats #{inspect(original)} in the model, not in the reference"}
      ) ++
      for {name, {chapter, original}} <- code_repeats,
          {ref_chapter, ref_original} = ref_repeats[name] || {chapter, original},
          message <-
            if(original != ref_original,
              do: [
                "repeats #{inspect(original)} in the model, #{inspect(ref_original)} in the reference"
              ],
              else: []
            ) ++
              if(chapter != ref_chapter,
                do: [
                  "in chapter #{inspect(chapter)} in the model, #{inspect(ref_chapter)} in the reference"
                ],
                else: []
              ),
          do: {name, "#{name}: #{message}"}
  end

  defp compare(%Slice{type: t1}, %Slice{type: t2}) when t1 != t2,
    do: [
      "#{article(t1)} #{kind_name(t1)} in the model, #{article(t2)} #{kind_name(t2)} in the reference"
    ]

  defp compare(c, r) do
    [
      same("command", name(c.command), name(r.command)),
      same("produces", names(c.produces), names(r.produces)),
      same("read model", name(c.read_model), name(r.read_model)),
      same("reads", Enum.sort(c.reads), Enum.sort(r.reads)),
      same("processor", name(c.processor), name(r.processor)),
      same("todo", c.todo, r.todo),
      if(r.access, do: same("access", c.access, r.access)),
      if(r.screen, do: same("screen", c.screen, r.screen)),
      if(r.by != [], do: same("by", c.by, r.by))
    ]
    |> Enum.reject(&is_nil/1)
    |> Kernel.++(tag_differences(c.produces, r.produces))
    |> Kernel.++(field_differences([c.command | c.produces], [r.command | r.produces]))
    |> Kernel.++(scenario_differences(c.scenarios, r.scenarios))
  end

  # Compared only when both sides have scenarios: a slice whose scenarios
  # aren't in the model yet keeps them as plain tests.
  defp scenario_differences(nil, _reference), do: []
  defp scenario_differences(_code, nil), do: []

  defp scenario_differences(code, reference) do
    code = Map.new(code, &{&1.name, &1})
    reference = Map.new(reference, &{&1.name, &1})

    missing =
      for name <- Map.keys(reference) -- Map.keys(code),
          do: "scenario #{inspect(name)}: in the reference, not in the model"

    invented =
      for name <- Map.keys(code) -- Map.keys(reference),
          do: "scenario #{inspect(name)}: in the model, not in the reference"

    differing =
      for {name, c} <- Enum.sort(code),
          r = reference[name],
          r != nil,
          key <- [:given, :when, :then, :error],
          Map.get(c, key) != nil and Map.get(r, key) != nil,
          Map.get(c, key) != Map.get(r, key),
          do:
            "scenario #{inspect(name)}: #{key} is #{inspect(Map.get(c, key))} in the model, " <>
              "#{inspect(Map.get(r, key))} in the reference"

    Enum.sort(missing ++ invented) ++ differing
  end

  defp tag_differences(code_events, ref_events) do
    code_tags = Map.new(code_events, &{&1.name, &1.tags})

    for %Element{name: event, tags: tags} <- ref_events,
        tags != nil,
        Map.has_key?(code_tags, event),
        tags |> Enum.uniq() |> Enum.sort() != code_tags[event],
        do:
          "#{event}: tags #{inspect(code_tags[event])} in the model, " <>
            "#{inspect(tags |> Enum.uniq() |> Enum.sort())} in the reference"
  end

  # Compared only when both sides declare them, like scenarios.
  defp field_differences(elements, reference) do
    code = for %Element{fields: f} = e <- elements, f != nil, into: %{}, do: {e.name, f}
    marks = for %Element{} = e <- elements, e.fields != nil, into: %{}, do: {e.name, e}

    # Which fields are personal is the board's to say; whose and why are
    # the model's, so only the names are compared.
    for(
      %Element{name: name, fields: fields} <- reference,
      fields != nil,
      Map.has_key?(code, name),
      Enum.sort(fields) != Enum.sort(code[name]),
      do:
        "#{name}: fields #{inspect(code[name])} in the model, #{inspect(fields)} in the reference"
    ) ++
      for(
        %Element{name: name} = r <- reference,
        r.fields != nil,
        Map.has_key?(marks, name),
        key <- [:generated, :optional],
        Enum.sort(Map.get(r, key) || []) != Enum.sort(Map.get(marks[name], key) || []),
        do:
          "#{name}: #{key} #{inspect(Map.get(marks[name], key) || [])} in the model, " <>
            "#{inspect(Map.get(r, key) || [])} in the reference"
      ) ++
      for %Element{name: name, personal: personal} <- reference,
          personal != nil,
          Map.has_key?(marks, name),
          model = personal_names(marks[name].personal),
          personal_names(personal) != model,
          do:
            "#{name}: personal #{inspect(model)} in the model, " <>
              "#{inspect(personal_names(personal))} in the reference"
  end

  defp personal_names(personal),
    do: personal |> List.wrap() |> Enum.map(&elem(&1, 0)) |> Enum.sort()

  defp same(_what, value, value), do: nil

  defp same(what, code, reference),
    do: "#{what} is #{inspect(code)} in the model, #{inspect(reference)} in the reference"

  defp name(nil), do: nil
  defp name(%Element{name: name}), do: name

  defp names(elements), do: elements |> Enum.map(& &1.name) |> Enum.sort()

  defp article(:automation), do: "an"
  defp article(_type), do: "a"

  defp kind_name(type), do: type |> to_string() |> String.replace("_", " ")

  ## JSON's shape

  @doc """
  The model as plain maps with string keys, ready for `Jason.encode!/1`.
  Modules are written as their names (`"Library.Slices.LendBook.Decider"`).

  A model that declares fields is written as version 2: an element's
  `"fields"` is a list of `{"name", "type"}` maps, in order, the type as a
  string (`"string"`, `"array:string"`). One that doesn't is written as
  version 1, exactly as before.
  """
  def to_map(%__MODULE__{} = model) do
    %{
      "datumo_model" => if(fields?(model), do: 2, else: 1),
      "name" => model.name,
      "produced_elsewhere" => model.produced_elsewhere,
      "chapters" =>
        for chapter <- model.chapters do
          %{"name" => chapter.name, "slices" => Enum.map(chapter.slices, &slice_to_map/1)}
          |> put_some("events", Enum.map(chapter.events, &element_to_map/1))
          |> put_some("pack", pack_mark_to_map(chapter.pack))
          |> put_some("label", chapter.label)
        end
    }
    |> put_some(
      "retired",
      for r <- model.retired do
        %{"type" => r.type, "because" => to_string(r.because)}
        |> put_some("tags", r.fields && r.tags)
        |> put_some("fields", r.fields && Enum.map(r.fields, &field_to_map/1))
        |> put_some("personal", r.personal && Enum.map(r.personal, &personal_to_map/1))
      end
    )
    |> put_some("purposes", Enum.map(model.purposes, &purpose_to_map/1))
    |> put_some("packs", Enum.map(model.packs, &pack_to_map/1))
    |> put_some(
      "personal_adopted",
      for(
        a <- model.personal_adopted,
        do:
          %{"type" => a.type, "on" => Date.to_iso8601(a.on)}
          |> put_some("fields", a[:fields] && Enum.map(a.fields, &to_string/1))
      )
    )
    |> put_some("vocabulary", vocabulary_to_map(model.vocabulary))
    |> put_some("actors", Enum.map(model.actors, &actor_to_map/1))
  end

  defp actor_to_map(a) do
    %{"name" => to_string(a.name), "label" => a.label}
    |> put_some("lanes", a.lanes)
    |> put_some("people", a.people)
    |> put_some(
      "home",
      a.home && %{"views" => a.home.views, "actions" => a.home.actions}
    )
  end

  defp actor_from_map(a) do
    known!(a, ~w(name label lanes people home), "an actor")

    %Datumo.Model.Actor{
      name: String.to_atom(a["name"]),
      label: a["label"],
      lanes: a["lanes"] || [],
      people: a["people"] || [],
      home: a["home"] && %{views: a["home"]["views"] || [], actions: a["home"]["actions"] || []}
    }
  end

  defp vocabulary_to_map(%Datumo.Model.Vocabulary{labels: [], values: [], messages: []}),
    do: nil

  defp vocabulary_to_map(%Datumo.Model.Vocabulary{} = v) do
    %{}
    |> put_some("labels", words_to_map(v.labels))
    |> put_some("values", values_to_map(v.values))
    |> put_some("messages", words_to_map(v.messages))
  end

  defp words_to_map(nil), do: nil
  defp words_to_map([]), do: nil
  defp words_to_map(words), do: Map.new(words, fn {k, t} -> {to_string(k), t} end)

  defp values_to_map(nil), do: nil
  defp values_to_map([]), do: nil

  defp values_to_map(values),
    do: Map.new(values, fn {f, w} -> {to_string(f), words_to_map(w)} end)

  defp words_from_map(nil), do: nil

  defp words_from_map(map) when is_map(map),
    do: map |> Enum.map(fn {k, t} -> {String.to_atom(k), t} end) |> Enum.sort()

  defp values_from_map(nil), do: nil

  defp values_from_map(map) when is_map(map),
    do: map |> Enum.map(fn {f, w} -> {String.to_atom(f), words_from_map(w)} end) |> Enum.sort()

  defp vocabulary_from_map(nil), do: %Datumo.Model.Vocabulary{}

  defp vocabulary_from_map(map) do
    known!(map, ~w(labels values messages), "the vocabulary")

    %Datumo.Model.Vocabulary{
      labels: words_from_map(map["labels"]) || [],
      values: values_from_map(map["values"]) || [],
      messages: words_from_map(map["messages"]) || []
    }
  end

  defp pack_mark_to_map(nil), do: nil

  defp pack_mark_to_map(%{name: name, version: version}),
    do: %{"name" => name, "version" => version}

  defp pack_mark_from_map(nil), do: nil

  defp pack_mark_from_map(map) do
    known!(map, ~w(name version), "a pack mark")
    %{name: map["name"], version: map["version"]}
  end

  defp pack_to_map(%Datumo.Pack.Use{} = u) do
    %{"name" => u.name, "module" => module_name(u.module), "version" => u.version}
    |> put_some("hooks", module_name(u.hooks))
    |> put_some("except", u.except)
    |> put_some("retired", u.retired && Date.to_iso8601(u.retired))
  end

  defp slice_to_map(%Slice{type: :repeat} = s),
    do:
      %{"name" => s.name, "type" => "repeat", "repeats" => s.repeats}
      |> put_some("screen", Map.get(s, :screen))
      |> put_some("by", s.by)
      |> put_some("command", element_to_map(s.command))
      |> put_some("produces", Enum.map(List.wrap(s.produces), &element_to_map/1))
      |> put_some("read_model", element_to_map(s.read_model))
      |> put_some("step_reads", s.story && s.story[:reads])
      |> put_some("todo_row", s.story && s.story[:todo_row] && json_value(s.story.todo_row))

  defp slice_to_map(%Slice{} = s) do
    %{"name" => s.name, "type" => to_string(s.type)}
    |> put_some("label", s.label)
    |> put_some("pack", pack_mark_to_map(s.pack))
    |> put_some("command", element_to_map(s.command))
    |> put_some("decider", module_name(s.decider))
    |> put_some("produces", Enum.map(s.produces, &element_to_map/1))
    |> put_some("read_model", element_to_map(s.read_model))
    |> put_some("reads", s.reads)
    |> then(
      &if(s.story && s.story[:reads], do: Map.put(&1, "step_reads", s.story.reads), else: &1)
    )
    |> put_some("todo_row", s.story && s.story[:todo_row] && json_value(s.story.todo_row))
    |> put_some("processor", element_to_map(s.processor))
    |> put_some("todo", if(s.todo == :none, do: false, else: s.todo))
    |> put_some("scenarios_module", module_name(s.scenarios_module))
    |> put_some("access", s.access && to_string(s.access))
    |> put_some("screen", Map.get(s, :screen))
    |> put_some("by", s.by)
    |> put_some("reads_purposes", Enum.map(s.reads_purposes, &to_string/1))
    |> put_known("scenarios", s.scenarios && Enum.map(s.scenarios, &scenario_to_map/1))
    |> put_some("status", s.status && to_string(s.status))
    |> put_some("since", s.since && Date.to_iso8601(s.since))
    |> put_some("sunset", s.sunset && Date.to_iso8601(s.sunset))
    |> put_some("refusals", words_to_map(s.refusals))
    |> put_some("input", module_name(s.input))
  end

  defp scenario_to_map(%Scenario{} = s) do
    %{"name" => s.name}
    |> put_known("given", s.given)
    |> put_some("when", s.when)
    |> put_known("then", s.then)
    |> put_some("error", s.error)
    |> put_some("says", s.says)
    |> put_some("because", s.because)
    |> put_some("line", s.line)
    |> put_some("draft", if(s.draft, do: true))
  end

  defp put_known(map, _key, nil), do: map
  defp put_known(map, key, value), do: Map.put(map, key, value)

  defp put_tags(map, nil), do: map
  defp put_tags(map, tags), do: Map.put(map, "tags", tags)

  defp story_from_map(%{"type" => type} = map) when type in ["state_view", "repeat"],
    do: if(Map.has_key?(map, "step_reads"), do: %{reads: map["step_reads"]})

  defp story_from_map(%{"type" => "automation"} = map), do: %{todo_row: map["todo_row"]}
  defp story_from_map(_map), do: nil

  defp put_some(map, _key, value) when value in [nil, []], do: map
  defp put_some(map, key, value), do: Map.put(map, key, value)

  defp element_to_map(nil), do: nil

  defp element_to_map(%Element{name: name, module: module, tags: tags, fields: fields} = e),
    do:
      %{"name" => name}
      |> put_some("label", e.label)
      |> put_some("module", module_name(module))
      |> put_tags(tags)
      |> put_known("fields", fields && Enum.map(fields, &field_to_map/1))
      |> put_some("generated", e.generated && Enum.map(e.generated, &to_string/1))
      |> put_some("optional", e.optional && Enum.map(e.optional, &to_string/1))
      |> put_some("personal", e.personal && Enum.map(e.personal, &personal_to_map/1))
      |> put_some("labels", words_to_map(e.labels))
      |> put_some("values", values_to_map(e.values))
      |> put_some("returns", e.returns && to_string(e.returns))
      |> put_known("args", e.args && Enum.map(e.args, &field_to_map/1))
      |> put_some("next_step", e.next_step && to_string(e.next_step))
      |> put_some(
        "one_of",
        e.one_of &&
          Enum.map(e.one_of, fn {f, vs} -> %{"field" => to_string(f), "values" => vs} end)
      )
      |> put_some("origin", e.origin && to_string(e.origin))
      |> put_some("outcome_of", Map.get(e, :outcome_of))
      |> put_some("story", story_to_map(e.story))

  # A line's story (since 0.7.96): its values as JSON has them (a date an
  # ISO string, an atom a string); the field types say how to read them
  # back (`story_element_from_map/2`).
  defp story_to_map(%{values: values} = story) do
    %{"values" => for({f, v} <- values, do: [to_string(f), json_value(v)])}
    |> put_some(
      "sources",
      for({f, source} <- story.sources, do: [to_string(f), source_to_map(source)])
    )
    |> put_some("derived", Enum.map(story.derived, &to_string/1))
    |> put_some("typed", Enum.map(story.typed, &to_string/1))
  end

  defp story_to_map(%{one: one} = story) do
    %{"one" => one}
    |> put_known("args", story.args && json_value(story.args))
    |> put_known("rows", story.rows && json_value(story.rows))
    |> put_known("row", story.row && json_value(story.row))
    |> put_some("marks", for({f, mark} <- story.marks, do: [to_string(f), mark_to_map(mark)]))
    |> put_some("typed", Enum.map(story.typed, &to_string/1))
  end

  defp story_to_map(_), do: nil

  defp source_to_map({:actor, field}), do: %{"actor" => to_string(field)}
  defp source_to_map(source), do: to_string(source)

  defp mark_to_map(:step), do: "step"
  defp mark_to_map({:derived, from}) when from in [nil, []], do: "derived"
  defp mark_to_map({:derived, from}), do: %{"derived" => from}
  defp mark_to_map({:from, from}), do: %{"from" => from}

  @doc false
  # A term as JSON has it.
  def json_value(%Date{} = v), do: Date.to_iso8601(v)
  def json_value(%DateTime{} = v), do: DateTime.to_iso8601(v)
  def json_value(%NaiveDateTime{} = v), do: NaiveDateTime.to_iso8601(v)
  def json_value(%Time{} = v), do: Time.to_iso8601(v)
  def json_value(%Decimal{} = v), do: Decimal.to_string(v)
  def json_value(%_{} = v), do: inspect(v)

  def json_value(map) when is_map(map),
    do: Map.new(map, fn {k, v} -> {to_string(k), json_value(v)} end)

  def json_value(list) when is_list(list) do
    if list != [] and Keyword.keyword?(list),
      do: json_value(Map.new(list)),
      else: Enum.map(list, &json_value/1)
  end

  def json_value(v) when is_boolean(v) or is_nil(v), do: v
  def json_value(v) when is_atom(v), do: to_string(v)
  def json_value(v) when is_tuple(v), do: v |> Tuple.to_list() |> json_value()
  def json_value(v), do: v

  defp personal_to_map({field, opts}) do
    %{
      "field" => to_string(field),
      "subject" => subject_to_map(opts.subject),
      "purpose" => to_string(opts.purpose),
      "forgotten" => opts.forgotten
    }
    |> put_some("unique", if(opts.unique, do: true))
  end

  defp subject_to_map({subject, field}), do: [to_string(subject), to_string(field)]
  defp subject_to_map(subject), do: to_string(subject)

  defp subject_from_map([subject, field]), do: {String.to_atom(subject), String.to_atom(field)}
  defp subject_from_map(subject), do: String.to_atom(subject)

  defp purpose_to_map(%Purpose{} = p) do
    %{"name" => to_string(p.name)}
    |> put_some("erase", p.erase && to_string(p.erase))
    |> put_some("retain", p.retain && [elem(p.retain, 0), to_string(elem(p.retain, 1))])
    |> put_some("from", p.from && to_string(p.from))
    |> put_some("ground", p.ground)
  end

  defp field_to_map({name, type}), do: %{"name" => to_string(name), "type" => type_name(type)}

  @doc false
  # A field type as the JSON and the generators write it, and back.
  def field_type_name(type), do: type_name(type)

  @doc false
  def field_type_from_name(name), do: type_from_name(name)

  defp type_name({:array, type}), do: "array:" <> type_name(type)
  defp type_name(type), do: to_string(type)

  defp type_from_name("array:" <> type), do: {:array, type_from_name(type)}

  defp type_from_name(name) do
    case Enum.find(@field_types, &(to_string(&1) == name)) do
      nil -> raise ArgumentError, "unknown field type #{inspect(name)}"
      type -> type
    end
  end

  defp fields?(model) do
    Enum.any?(all_slices(model), fn {_, s} ->
      Enum.any?(
        [s.command, s.read_model | s.produces],
        &(is_struct(&1, Element) and &1.fields != nil)
      )
    end) or Enum.any?(contract_events(model), fn {_, e} -> e.fields != nil end)
  end

  defp module_name(nil), do: nil
  defp module_name(module), do: inspect(module)

  @doc """
  The inverse of `to_map/1`. Raises `ArgumentError` on an unknown key, an
  unknown slice type or field type, or a version other than 1 or 2 (fields
  only in 2), so a hand-edited file can't drift silently. Modules come back as
  atoms; they aren't checked to exist.
  """
  def from_map(%{"datumo_model" => version} = map) when version in [1, 2] do
    known!(
      map,
      ~w(datumo_model name produced_elsewhere retired chapters purposes packs personal_adopted vocabulary actors),
      "the model"
    )

    model = model_from_map(map)

    if version == 1 and fields?(model),
      do: raise(ArgumentError, "fields need a version 2 model, this one says version 1")

    model
  end

  def from_map(map),
    do:
      raise(
        ArgumentError,
        "not a Datumo model (version 1 or 2): #{inspect(Map.take(map, ["datumo_model"]))}"
      )

  defp model_from_map(map) do
    %__MODULE__{
      name: map["name"],
      produced_elsewhere: map["produced_elsewhere"] || [],
      vocabulary: vocabulary_from_map(map["vocabulary"]),
      actors: Enum.map(map["actors"] || [], &actor_from_map/1),
      packs:
        for p <- map["packs"] || [] do
          known!(p, ~w(name module version hooks except retired), "a pack")

          %Datumo.Pack.Use{
            name: p["name"],
            module: module_from_name(p["module"]),
            version: p["version"],
            hooks: module_from_name(p["hooks"]),
            except: p["except"] || [],
            retired: p["retired"] && Date.from_iso8601!(p["retired"])
          }
        end,
      personal_adopted:
        for a <- map["personal_adopted"] || [] do
          known!(a, ~w(type on fields), "an adoption")

          %{
            type: a["type"],
            on: Date.from_iso8601!(a["on"]),
            fields: a["fields"] && Enum.map(a["fields"], &String.to_atom/1)
          }
        end,
      purposes:
        for p <- map["purposes"] || [] do
          known!(p, ~w(name erase retain from ground), "a purpose")

          %Purpose{
            name: String.to_atom(p["name"]),
            erase: p["erase"] && String.to_atom(p["erase"]),
            retain:
              case p["retain"] do
                nil ->
                  nil

                [n, unit] when unit in ~w(days months years) ->
                  {n, String.to_atom(unit)}

                other ->
                  raise ArgumentError, "a purpose's retain is [n, unit], not #{inspect(other)}"
              end,
            from: p["from"] && String.to_atom(p["from"]),
            ground: p["ground"]
          }
        end,
      retired:
        for r <- map["retired"] || [] do
          known!(r, ~w(type because tags fields personal), "a retired event")
          because = r["because"]

          unless because in Enum.map(@becauses, &to_string/1),
            do: raise(ArgumentError, "unknown retirement reason #{inspect(because)}")

          %Retirement{
            type: r["type"],
            because: String.to_existing_atom(because),
            tags: r["tags"],
            fields: r["fields"] && Enum.map(r["fields"], &field_from_map/1),
            personal: r["personal"] && Enum.map(r["personal"], &personal_from_map/1)
          }
        end,
      chapters:
        for chapter <- map["chapters"] || [] do
          known!(chapter, ~w(name slices events pack label), "a chapter")

          %Chapter{
            name: chapter["name"],
            pack: pack_mark_from_map(chapter["pack"]),
            label: chapter["label"],
            slices: Enum.map(chapter["slices"] || [], &slice_from_map/1),
            events: Enum.map(chapter["events"] || [], &element_from_map/1)
          }
        end
    }
  end

  defp slice_from_map(%{"type" => "repeat"} = map) do
    known!(
      map,
      ~w(name type repeats screen by command produces read_model step_reads todo_row),
      "a repeat"
    )

    story =
      if Map.has_key?(map, "step_reads") or Map.has_key?(map, "todo_row"),
        do: %{reads: map["step_reads"] || [], todo_row: map["todo_row"]}

    %Slice{
      type: :repeat,
      name: map["name"],
      repeats: map["repeats"],
      screen: map["screen"],
      by: map["by"] || [],
      command: element_from_map(map["command"]),
      produces: Enum.map(map["produces"] || [], &element_from_map/1),
      read_model: element_from_map(map["read_model"]),
      story: story
    }
  end

  defp slice_from_map(map) do
    known!(
      map,
      ~w(name label pack type command decider produces read_model reads step_reads todo_row reads_purposes processor todo scenarios_module scenarios access screen by status since sunset refusals input),
      "a slice"
    )

    type =
      case map["type"] do
        t when t in ~w(state_change state_view automation) -> String.to_existing_atom(t)
        other -> raise ArgumentError, "unknown slice type #{inspect(other)}"
      end

    %Slice{
      name: map["name"],
      label: map["label"],
      pack: pack_mark_from_map(map["pack"]),
      type: type,
      command: element_from_map(map["command"]),
      decider: module_from_name(map["decider"]),
      produces: Enum.map(map["produces"] || [], &element_from_map/1),
      read_model: element_from_map(map["read_model"]),
      reads: map["reads"] || [],
      story: story_from_map(map),
      reads_purposes: Enum.map(map["reads_purposes"] || [], &String.to_atom/1),
      processor: element_from_map(map["processor"]),
      todo: if(map["todo"] == false, do: :none, else: map["todo"]),
      scenarios_module: module_from_name(map["scenarios_module"]),
      scenarios: map["scenarios"] && Enum.map(map["scenarios"], &scenario_from_map/1),
      access: map["access"] && String.to_atom(map["access"]),
      screen: map["screen"],
      by: map["by"] || [],
      status: status_from_map(map["status"]),
      since: map["since"] && Date.from_iso8601!(map["since"]),
      sunset: map["sunset"] && Date.from_iso8601!(map["sunset"]),
      refusals: words_from_map(map["refusals"]) || [],
      input: module_from_name(map["input"])
    }
  end

  defp status_from_map(nil), do: nil
  defp status_from_map("deprecated"), do: :deprecated
  defp status_from_map("retired"), do: :retired
  defp status_from_map(other), do: raise(ArgumentError, "unknown slice status #{inspect(other)}")

  defp scenario_from_map(map) do
    known!(map, ~w(name given when then error says because line draft), "a scenario")

    %Scenario{
      name: map["name"],
      given: map["given"],
      when: map["when"],
      then: map["then"],
      error: map["error"],
      says: map["says"],
      because: map["because"],
      line: map["line"],
      draft: map["draft"] == true
    }
  end

  defp element_from_map(nil), do: nil

  defp element_from_map(map) do
    known!(
      map,
      ~w(name label module tags fields generated optional personal labels values returns args next_step one_of origin outcome_of story),
      "an element"
    )

    fields = map["fields"] && Enum.map(map["fields"], &field_from_map/1)
    marks = &(map[&1] && Enum.map(map[&1], fn name -> String.to_atom(name) end))

    %Element{
      name: map["name"],
      label: map["label"],
      module: module_from_name(map["module"]),
      tags: map["tags"],
      fields: fields,
      generated: marks.("generated") || if(fields, do: []),
      optional: marks.("optional") || if(fields, do: []),
      personal: map["personal"] && Enum.map(map["personal"], &personal_from_map/1),
      labels: words_from_map(map["labels"]),
      values: values_from_map(map["values"]),
      returns: returns_from_map(map["returns"]),
      args: map["args"] && Enum.map(map["args"], &field_from_map/1),
      next_step: map["next_step"] && String.to_atom(map["next_step"]),
      one_of:
        map["one_of"] &&
          Enum.map(map["one_of"], &{String.to_atom(&1["field"]), &1["values"]}),
      origin: map["origin"] && String.to_existing_atom(map["origin"]),
      outcome_of: map["outcome_of"],
      story: story_element_from_map(map["story"], fields || [])
    }
  end

  defp story_element_from_map(nil, _fields), do: nil

  defp story_element_from_map(%{"values" => values} = story, fields) do
    types = Map.new(fields)
    atom = &String.to_atom/1

    %{
      values:
        for [f, v] <- values do
          field = atom.(f)
          {field, value_from_json(v, Map.get(types, field))}
        end,
      sources:
        for([f, source] <- story["sources"] || [], do: {atom.(f), source_from_map(source)}),
      derived: Enum.map(story["derived"] || [], atom),
      typed: Enum.map(story["typed"] || [], atom)
    }
  end

  defp story_element_from_map(%{"one" => one} = story, _fields) do
    row = fn row -> Map.new(row, fn {k, v} -> {String.to_atom(k), v} end) end

    %{
      one: one,
      args: story["args"] && row.(story["args"]),
      rows: story["rows"] && Enum.map(story["rows"], row),
      row: story["row"] && row.(story["row"]),
      shows: story["rows"] not in [nil, []] or story["row"] != nil,
      fields: nil,
      marks: for([f, mark] <- story["marks"] || [], do: {String.to_atom(f), mark_from_map(mark)}),
      typed: Enum.map(story["typed"] || [], &String.to_atom/1),
      shape_problems: []
    }
  end

  defp source_from_map(%{"actor" => field}), do: {:actor, String.to_atom(field)}
  defp source_from_map(source), do: String.to_atom(source)

  defp mark_from_map("step"), do: :step
  defp mark_from_map("derived"), do: {:derived, []}
  defp mark_from_map(%{"derived" => from}), do: {:derived, from}
  defp mark_from_map(%{"from" => from}), do: {:from, from}

  # A JSON value read back by its field's type.
  defp value_from_json(v, :date) when is_binary(v), do: Date.from_iso8601!(v)

  defp value_from_json(v, :utc_datetime) when is_binary(v),
    do: v |> DateTime.from_iso8601() |> elem(1)

  defp value_from_json(v, :naive_datetime) when is_binary(v), do: NaiveDateTime.from_iso8601!(v)
  defp value_from_json(v, :time) when is_binary(v), do: Time.from_iso8601!(v)
  defp value_from_json(v, :decimal) when is_binary(v), do: Decimal.new(v)
  defp value_from_json(v, _type), do: v

  defp returns_from_map(nil), do: nil
  defp returns_from_map("list"), do: :list
  defp returns_from_map("one"), do: :one
  defp returns_from_map(other), do: raise(ArgumentError, "unknown returns #{inspect(other)}")

  defp personal_from_map(map) do
    known!(map, ~w(field subject purpose forgotten unique), "a personal field")

    {String.to_atom(map["field"]),
     %{
       subject: subject_from_map(map["subject"]),
       purpose: String.to_atom(map["purpose"]),
       forgotten: Map.get(map, "forgotten", ""),
       unique: map["unique"] == true
     }}
  end

  defp field_from_map(map) do
    known!(map, ~w(name type), "a field")
    {String.to_atom(map["name"]), type_from_name(map["type"])}
  end

  defp module_from_name(nil), do: nil
  defp module_from_name(name), do: Module.concat([name])

  defp known!(map, keys, what) do
    case Map.keys(map) -- keys do
      [] -> :ok
      unknown -> raise ArgumentError, "unknown key(s) in #{what}: #{inspect(unknown)}"
    end
  end
end
