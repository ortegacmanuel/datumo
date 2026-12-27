defmodule Mix.Tasks.Datumo.Gen.StateChange do
  @shortdoc "Adds a state change slice to the model, with its files"
  @moduledoc """
  Adds a state change to the model and writes its files: the command, the
  events, the decider and the scenarios.

      mix datumo.gen.state_change "Lend book" --chapter "Lending" \\
        --command "LendBook loan_id:string book_id:string member_id:string" \\
        --event "BookLent loan_id:string book_id:string:tag member_id:string:tag" \\
        --access member

  A command or an event is its module name, then its fields as `name:type`;
  `:tag` marks an event's tag (`book_id:string:tag`). A command's field may
  be marked `:generated` (the server fills it: an id, an instant, who's
  calling; `loan_id:string:generated`) or `:optional`; the command then gets a
  `generated/1` leaf. Types: `string`, `integer`,
  `float`, `boolean`, `decimal`, `date`, `time`, `utc_datetime`,
  `naive_datetime`, `map`, `array:type`. `--event` may be given more than
  once.

  Options: `--chapter` (required; created at the end of the model when it
  doesn't exist), `--command` and `--event` (required), `--command-name` (the
  board's title for the command, when it isn't the module name), `--access`,
  `--by "Ana"` (since 0.7.105, repeatable: who acts, one of the actor's
  `people:`).

  Its screen (since 0.7.102): `--screen "Lend a book"` names the screen the
  person sees, written first in the slice (screen → command → events).
  Without it, a step with `--access` gets its title as its screen when the
  model is a screen model (every step a person sees names one; a new app
  is one); `--no-screen` leaves it out. A model whose steps don't name
  screens gets none (one line would switch datumo_live to screen pages).

  Where it goes (since 0.7.97): at the chapter's end, or `--after "Step"` /
  `--before "Step"`. `--show "View"` adds, right after it, a repeat of the
  view the person sees next, showing what they just did: the result frame
  the convention tells after a state change. Its lines are left to write
  (`:stories` lists it until they are).

  The slice lives in `lib/<app>/slices/<slice>/`, its modules under
  `<App>.Slices.<Slice>`. The fields and tags go into the model too: it's
  the truth, and the code is checked against it.

  What it writes is everything that can be derived. What can't is left to
  write: the decider's functions raise `Datumo.NotWritten`, and the scenario is
  the happy path guessed from the fields, a `draft`. See `mix datumo.leaves`
  and `mix datumo.done`.

  Writes nothing when the slice's name, an event type or a file already
  exists.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, title} =
      OptionParser.parse!(args,
        strict: [
          by: :keep,
          chapter: :string,
          command: :string,
          command_name: :string,
          event: :keep,
          access: :string,
          after: :string,
          before: :string,
          show: :string,
          screen: :string,
          no_screen: :boolean
        ]
      )

    ctx = Mix.DatumoGen.setup()
    events = Keyword.get_values(opts, :event)
    if events == [], do: Mix.raise("--event is required: what the command produces")

    spec =
      Datumo.Gen.state_change(
        Mix.DatumoGen.title!(title),
        (Mix.DatumoGen.common(ctx, opts) ++
           [screen: Mix.DatumoGen.screen(ctx, opts, Mix.DatumoGen.title!(title))]) ++
          [
            command: Mix.DatumoGen.element!(opts[:command], "command"),
            command_name: opts[:command_name],
            events: Enum.map(events, &Mix.DatumoGen.element!(&1, "event"))
          ]
      )

    Mix.DatumoGen.write(spec, ctx, Mix.DatumoGen.placement(opts))
    Mix.DatumoGen.show(ctx, opts[:show], spec.chapter, spec.title)
  end
end
