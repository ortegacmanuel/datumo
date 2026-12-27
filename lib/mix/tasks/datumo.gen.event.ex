defmodule Mix.Tasks.Datumo.Gen.Event do
  @shortdoc "Adds an event to a slice, or to the contract before its producer"
  @moduledoc """
  Adds an event a state change (or an automation) produces: to the model,
  with its fields and tags, and its module in the slice's folder.

      mix datumo.gen.event "Lend book" "LoanRefused book_id:string:tag reason:string"

  The event is given as in `mix datumo.gen.state_change`. Its type must be
  new to the model. The decider isn't touched: what produces the event is a
  leaf to write (`mix datumo.leaves`), and a scenario that expects it is the
  spec (`mix datumo.gen.scenario`).

  ## The contract, before its producer

  With `--chapter`, the event goes in that chapter, outside any slice: part
  of the contract, no slice producing it yet (`Datumo.Model.event/2`).
  Slices may then be given it in their scenarios and views may read it, in
  any order. `--by` is the slice that will produce it: the line says the
  event's values (the generators' examples) and the model derives its module
  in that slice's folder (since 0.7.101; no file):

      mix datumo.gen.event --chapter "Lending" "BookAdded book_id:string:tag title:string" --by "Add book"

  Without `--by`, it's a type only, brainstormed before its producer is
  known. Run again for an event of the contract, it replaces its fields and
  tags (nothing is frozen: it was never written) and gives it its module
  once `--by` is given. When `mix datumo.gen.state_change "Add book" …`
  makes the slice, the slice takes the event over, as its short line.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, argv} = OptionParser.parse!(args, strict: [chapter: :string, by: :string])
    ctx = Mix.DatumoGen.setup()

    case {opts[:chapter], argv} do
      {nil, [title, event]} ->
        event = Mix.DatumoGen.element!(event, "event")

        Mix.DatumoGen.apply_change(
          Datumo.Gen.Change.add_event(ctx, title, event),
          "#{event.name}: produced by #{title}. Next: a scenario that expects it, then the decision."
        )

      {chapter, [event]} when is_binary(chapter) ->
        event = Mix.DatumoGen.element!(event, "event")
        chapter = Mix.DatumoGen.chapter!(ctx, chapter)

        # Its module is a slice's (`Slices.AddBook.BookAdded`): the model
        # gets `alias <App>.Slices` first, as the slice generators give it.
        if opts[:by] do
          source = File.read!(ctx.model_file)
          aliased = Mix.DatumoGen.slices_alias(source, ctx, ctx.namespace)
          if aliased != source, do: File.write!(ctx.model_file, aliased)
        end

        Mix.DatumoGen.apply_change(
          Datumo.Gen.Change.declare_event(ctx, chapter, event, opts[:by]),
          "#{event.name}: in the contract of #{chapter}" <>
            if(opts[:by],
              do: ", for #{opts[:by]} to produce. Slices can use it now.",
              else: ". Give it --by, the slice that will produce it, before a slice uses it."
            )
        )

      _ ->
        Mix.raise("""
        mix datumo.gen.event "Lend book" "LoanRefused book_id:string:tag"
        mix datumo.gen.event --chapter "Lending" "BookAdded book_id:string:tag" [--by "Add book"]
        """)
    end
  end
end
