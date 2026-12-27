defmodule Mix.Tasks.Datumo.Gen.Automation do
  @shortdoc "Adds an automation slice to the model, with its files"
  @moduledoc """
  Adds an automation to the model and writes its files: the processor, the
  command, the events, the decider and the scenarios.

      mix datumo.gen.automation "Remind overdue loans" --chapter "Lending" \\
        --processor "Reminder" --todo "Overdue loans" \\
        --command "SendReminder loan_id:string" \\
        --event "ReminderSent loan_id:string:tag sent_on:date"

  `--processor` is the processor's name on the board; `--todo` the to-do
  view it works (a state view of the model), or `none` for one that runs when
  the app starts. The rest is as `mix datumo.gen.state_change`, without
  `--access` (an automation acts as `:system`). `--by "Dee"` (since
  0.7.105) names the person it serves: its lane in the IDE.

  Where it goes (since 0.7.97): at the chapter's end, or `--after "Step"` /
  `--before "Step"`; `--show "View"` adds a repeat of the view that shows
  its result right after it (its to-do view, the row gone, per R8).

  The processor's `work/1` raises `Datumo.NotWritten` until it's written, as
  the decider's functions do.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, title} =
      OptionParser.parse!(args,
        strict: [
          by: :keep,
          chapter: :string,
          processor: :string,
          todo: :string,
          command: :string,
          command_name: :string,
          event: :keep,
          after: :string,
          before: :string,
          show: :string
        ]
      )

    ctx = Mix.DatumoGen.setup()
    events = Keyword.get_values(opts, :event)
    if events == [], do: Mix.raise("--event is required: what the command produces")

    todo =
      case opts[:todo] do
        nil -> Mix.raise("--todo is required: the view the automation works, or none")
        "none" -> :none
        todo -> todo
      end

    spec =
      Datumo.Gen.automation(
        Mix.DatumoGen.title!(title),
        Mix.DatumoGen.common(ctx, opts) ++
          [
            processor_name: opts[:processor] || Mix.raise("--processor is required: its name"),
            todo: todo,
            command: Mix.DatumoGen.element!(opts[:command], "command"),
            command_name: opts[:command_name],
            events: Enum.map(events, &Mix.DatumoGen.element!(&1, "event"))
          ]
      )

    Mix.DatumoGen.write(spec, ctx, Mix.DatumoGen.placement(opts))
    Mix.DatumoGen.show(ctx, opts[:show], spec.chapter, spec.title)
  end
end
