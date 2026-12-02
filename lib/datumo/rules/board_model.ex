defmodule Datumo.Rules.BoardModel do
  @moduledoc """
  The model in code declares every board slice as the board draws it: same
  slices, same kinds, and the same names for the command, the events it
  produces, the read model, the events it reads, the processor and its to-do
  list (`Datumo.Model.Board.diff/2`).

  It needs `model:` in the config (the app's `use Datumo.Model` module) and a
  board. Without either it has nothing to compare and passes.

  Pending entries: slice names, as the board titles them. An app moving into
  the model lists the board's slices it hasn't declared yet; each one it
  declares leaves the list.
  """
  @behaviour Datumo.Rules

  alias Datumo.Model.Board
  alias Datumo.Rules

  @impl true
  def name, do: :board_model

  @impl true
  def description, do: "the model in code declares every board slice as the board draws it"

  @impl true
  def check(%Rules{model: nil}), do: []

  def check(%Rules{model: model} = config) do
    board = Board.read(Rules.board(config))

    if board.chapters == [] do
      []
    else
      Code.ensure_loaded!(model)
      Board.diff(model.__datumo_model__(), board)
    end
  end
end
