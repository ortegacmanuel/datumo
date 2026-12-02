defmodule Mix.Tasks.Datumo.Validate do
  @shortdoc "Compares the app's event model with the board"
  @moduledoc """
  Compiles the app (which checks the model itself: `Datumo.Model`) and
  compares it with the board, slice by slice (`Datumo.Model.Board.diff/2`).

      mix datumo.validate

  Prints every difference. Those whose slice is pending for `:board_model`
  are marked and don't fail; any other fails the task. The model module is
  `model:` in `config :my_app, Datumo.Rules`; the board is `board:` there.
  """
  use Mix.Task

  alias Datumo.Model.Board

  @impl true
  def run(_args) do
    config = config()
    model = code_model(config)
    board = Board.read(Datumo.Rules.board(config))

    if board.chapters == [] do
      Mix.raise("no board at #{Datumo.Rules.board(config)}: nothing to compare the model with")
    end

    pending = Keyword.get(config.pending, :board_model, [])

    {waiting, failing} =
      model |> Board.diff(board) |> Enum.split_with(fn {slice, _} -> slice in pending end)

    for {_, message} <- failing, do: Mix.shell().error(message)
    for {_, message} <- waiting, do: Mix.shell().info("pending: " <> message)

    slices = length(Datumo.Model.slices(model))

    board_slices =
      board
      |> Datumo.Model.slices()
      |> Enum.filter(fn {_, s} -> s.status in [nil, "Done"] end)
      |> Enum.uniq_by(fn {_, s} -> s.name end)
      |> length()

    if failing == [] do
      Mix.shell().info(
        "model: #{slices} slice(s); board: #{board_slices} built; #{length(waiting)} pending difference(s)"
      )
    else
      Mix.raise("the model and the board differ in #{length(failing)} place(s)")
    end
  end

  @doc false
  def config do
    Mix.Task.run("compile")
    Datumo.Rules.config(app: Mix.Project.config()[:app])
  end

  @doc false
  def code_model(%Datumo.Rules{model: nil, app: app}) do
    Mix.raise("no model: set `model:` in `config #{inspect(app)}, Datumo.Rules`")
  end

  def code_model(%Datumo.Rules{model: module}) do
    Code.ensure_loaded!(module)
    module.__datumo_model__()
  end
end
