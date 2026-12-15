defmodule Mix.Tasks.Datumo.Gen.Shape do
  @shortdoc "Says what a state view returns: its rows' fields and its args"
  @moduledoc """
  Gives a state view its shape in the model (see «Its shape» in
  `Datumo.Model.read_model/2`), replacing the one it had:

      mix datumo.gen.shape "Catalogue" --returns list \\
        --fields "book_id:string title:string lent:boolean" --args "member_id:string"

  `--returns` is `list` (rows) or `one` (one record or nil); `--fields` a
  row's fields; `--args` the parameters a caller sends; `--next-step` the
  field naming the slice a row leads to now (see «Its next step»). The
  view's scenarios then check what it returns against it.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, argv} =
      OptionParser.parse!(args,
        strict: [returns: :string, fields: :string, args: :string, next_step: :string]
      )

    title =
      case argv do
        [title] -> title
        _ -> Mix.raise(~s|mix datumo.gen.shape "Catalogue" --returns list --fields "…"|)
      end

    shape =
      case Datumo.Gen.parse_shape(opts[:returns], opts[:fields], opts[:args], opts[:next_step]) do
        {:ok, nil} -> Mix.raise("--returns list|one is required")
        {:ok, shape} -> shape
        {:error, message} -> Mix.raise(message)
      end

    ctx = Mix.DatumoGen.setup()

    Mix.DatumoGen.apply_change(
      Datumo.Gen.Change.set_shape(ctx, title, shape),
      "#{title} returns #{shape.returns}. Its scenarios check it: mix datumo.done #{inspect(title)}"
    )
  end
end
