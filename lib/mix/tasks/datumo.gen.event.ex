defmodule Mix.Tasks.Datumo.Gen.Event do
  @shortdoc "Adds an event to a state change or an automation"
  @moduledoc """
  Adds an event a state change (or an automation) produces: to the model,
  with its fields and tags, and its module in the slice's folder.

      mix datumo.gen.event "Lend book" "LoanRefused book_id:string:tag reason:string"

  The event is given as in `mix datumo.gen.state_change`. Its type must be
  new to the model. The decider isn't touched: what produces the event is a
  leaf to write (`mix datumo.leaves`), and a scenario that expects it is the
  spec (`mix datumo.gen.scenario`).
  """
  use Mix.Task

  @impl true
  def run(args) do
    {_opts, argv} = OptionParser.parse!(args, strict: [])

    {title, event} =
      case argv do
        [title, event] -> {title, Mix.DatumoGen.element!(event, "event")}
        _ -> Mix.raise(~s|mix datumo.gen.event "Lend book" "LoanRefused book_id:string:tag"|)
      end

    ctx = Mix.DatumoGen.setup()

    Mix.DatumoGen.apply_change(
      Datumo.Gen.Change.add_event(ctx, title, event),
      "#{event.name}: produced by #{title}. Next: a scenario that expects it, then the decision."
    )
  end
end
