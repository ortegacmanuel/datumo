defmodule Mix.Tasks.Datumo.Gen.StateView do
  @shortdoc "Adds a state view slice to the model, with its files"
  @moduledoc """
  Adds a state view to the model and writes its files: the read model and
  the scenarios.

      mix datumo.gen.state_view "Loans" --chapter "Lending" \\
        --reads BookLent,BookReturned --access librarian

  `--reads` names the events the view reads, by type; each must be one the
  model knows. Options: `--chapter` and `--reads` (required), `--name` (the
  board's title for the read model, when it isn't the slice's), `--access`.

  The view's shape (see «Its shape» in `Datumo.Model.read_model/2`):
  `--returns list|one`, `--fields "book_id:string title:string"` (a row's
  fields) and `--args "member_id:string"` (what a caller sends);
  `--next-step next_step`, the field naming the slice a row leads to now
  («Its next step»).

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
          chapter: :string,
          reads: :string,
          name: :string,
          access: :string,
          returns: :string,
          fields: :string,
          args: :string,
          next_step: :string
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
        Mix.DatumoGen.common(ctx, opts) ++
          [reads: reads, read_model_name: opts[:name], shape: shape]
      )

    Mix.DatumoGen.write(spec, ctx)
  end
end
