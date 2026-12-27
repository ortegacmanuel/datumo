defmodule Mix.Tasks.Datumo.Gen.StateView do
  @shortdoc "Adds a state view slice to the model, with its files"
  @moduledoc """
  Adds a state view to the model and writes its files: the read model and
  the scenarios.

      mix datumo.gen.state_view "Loans" --chapter "Lending" \\
        --reads BookLent,BookReturned --access librarian

  `--reads` names the events the view reads, by type; each must be one the
  model knows. Options: `--chapter` and `--reads` (required), `--name` (the
  board's title for the read model, when it isn't the slice's), `--access`,
  `--by "Ana"` (since 0.7.105, repeatable: who sees it, one of the actor's
  `people:`; several when they share it).

  The view's shape (see «Its shape» in `Datumo.Model.read_model/2`):
  `--returns list|one`, `--fields "book_id:string title:string"` (a row's
  fields) and `--args "member_id:string"` (what a caller sends);
  `--next-step next_step`, the field naming the slice a row leads to now
  («Its next step»).

  Its screen (since 0.7.102): `--screen "My courses"`, written last in the
  slice (events → read model → screen). Without it, a view with `--access`
  gets its title in a screen model (see `mix datumo.gen.state_change`);
  `--no-screen` leaves it out. A view without access (a to-do list) gets
  none.

  Where it goes (since 0.7.97): at the chapter's end, or `--after "Step"` /
  `--before "Step"`. Placed, its step reads only the events told above it
  (a view uses only events to its left); the others are named, for a
  repeat after the step that tells them.

  The read model's functions raise `Datumo.NotWritten` until they're
  written, with one `apply_event/2` clause per event read. The draft scenario
  is given one of each event; what the view should show is left to write.
  """
  use Mix.Task

  alias Datumo.Model

  @impl true
  def run(args) do
    {opts, title} =
      OptionParser.parse!(args,
        strict: [
          by: :keep,
          chapter: :string,
          reads: :string,
          name: :string,
          access: :string,
          returns: :string,
          fields: :string,
          args: :string,
          next_step: :string,
          after: :string,
          before: :string,
          screen: :string,
          no_screen: :boolean
        ]
      )

    ctx = Mix.DatumoGen.setup()

    types =
      case opts[:reads] do
        nil -> Mix.raise("--reads is required: the events the view reads")
        reads -> String.split(reads, ",", trim: true) |> Enum.map(&String.trim/1)
      end

    events =
      for e <-
            for({_, s} <- Model.slices(ctx.model), e <- s.produces, do: e) ++
              for({_, e} <- Model.contract_events(ctx.model), do: e),
          is_atom(e.module) and e.module != nil,
          into: %{},
          do: {e.name, e}

    reads =
      for type <- types do
        case events[type] do
          nil -> %{type: type, module: nil, fields: nil}
          e -> %{type: type, module: inspect(e.module), fields: e.fields}
        end
      end

    shape =
      case Datumo.Gen.parse_shape(opts[:returns], opts[:fields], opts[:args], opts[:next_step]) do
        {:ok, shape} -> shape
        {:error, message} -> Mix.raise(message)
      end

    spec =
      Datumo.Gen.state_view(
        Mix.DatumoGen.title!(title),
        (Mix.DatumoGen.common(ctx, opts) ++
           [screen: Mix.DatumoGen.screen(ctx, opts, Mix.DatumoGen.title!(title))]) ++
          [reads: reads, read_model_name: opts[:name], shape: shape]
      )

    # Placed in the story, the step reads only what's told above it (a view
    # uses only events to its left); the rest goes on a later repeat.
    at = Mix.DatumoGen.placement(opts)

    produced =
      for {_, s} <- Model.slices(ctx.model),
          e <- List.wrap(s.produces),
          into: MapSet.new(),
          do: e.name

    spec =
      if at do
        above = Mix.DatumoGen.told_above(ctx.model, spec.chapter, at)
        {now, later} = Enum.split_with(spec.reads, &(&1.type in above or &1.type not in produced))

        if later != [] do
          Mix.shell().info(
            "#{Enum.map_join(later, ", ", & &1.type)}: told later in the story, so not read at this step. " <>
              "Read it on a repeat after the step that tells it: mix datumo.gen.repeat #{inspect(spec.title)} --as \"…\" --after \"…\""
          )
        end

        Map.put(spec, :step_reads, now)
      else
        spec
      end

    Mix.DatumoGen.write(spec, ctx, at)
  end
end
