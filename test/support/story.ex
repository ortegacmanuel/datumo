# A book added, then lent: a two-step story for `Datumo.StoryTest`, with
# `Datumo.Lending`'s lending slice.
defmodule Datumo.StoryTest.AddBook do
  use Datumo.Command, generated: [:book_id]

  embedded_schema do
    field(:book_id, :string)
    field(:title, :string)
  end
end

defmodule Datumo.StoryTest.AddBookDecider do
  use Datumo.StateChange

  @impl true
  def query(_cmd), do: :none
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(state, _event), do: state

  @impl true
  def execute(%Datumo.StoryTest.AddBook{} = cmd, _state),
    do: {:ok, [%Datumo.Lending.BookAdded{book_id: cmd.book_id, title: cmd.title}]}
end
