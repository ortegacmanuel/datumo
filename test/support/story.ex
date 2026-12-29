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

# The shelf: every book added, lent or not (since 0.7.94's view lines).
defmodule Datumo.StoryTest.Shelf do
  @behaviour Datumo.StateView

  @impl true
  def query(_args), do: Datumo.Query.types(["BookAdded", "BookLent"])
  @impl true
  def initial_state, do: %{}

  @impl true
  def apply_event(state, %{"event_type" => "BookAdded", "event_data" => d}),
    do: Map.put(state, d["book_id"], %{book_id: d["book_id"], title: d["title"], lent: false})

  def apply_event(state, %{"event_type" => "BookLent", "event_data" => d}),
    do: Map.update!(state, d["book_id"], &%{&1 | lent: true})

  @impl true
  def project(state, _args) do
    for {_, book} <- Enum.sort(state),
        do: Map.put(book, :next_step, if(book.lent, do: nil, else: "Lend book"))
  end
end

# The books an automation lends.
defmodule Datumo.StoryTest.ToLend do
  @behaviour Datumo.StateView

  @impl true
  def query(_args), do: Datumo.Query.types(["BookAdded", "BookLent"])
  @impl true
  def initial_state, do: %{}

  @impl true
  def apply_event(state, %{"event_type" => "BookAdded", "event_data" => d}),
    do: Map.put(state, d["book_id"], true)

  def apply_event(state, %{"event_type" => "BookLent", "event_data" => d}),
    do: Map.delete(state, d["book_id"])

  @impl true
  def project(state, _args), do: for({book, true} <- Enum.sort(state), do: %{book_id: book})
end

defmodule Datumo.StoryTest.Lender do
  use Datumo.Processor

  @impl true
  def work(%{book_id: book}),
    do: {:ok, %Datumo.Lending.LendBook{loan_id: "l-#{book}", book_id: book, member_id: "m1"}}
end

# A slice whose decider chooses between two outcomes (since 0.7.111): a book
# in good shape is shelved, a damaged one is set aside.
defmodule Datumo.StoryTest.BookShelved do
  @derive {Datumo.Event, type: "BookShelved", tags: [:book_id]}
  defstruct [:book_id]
end

defmodule Datumo.StoryTest.BookSetAside do
  @derive {Datumo.Event, type: "BookSetAside", tags: [:book_id]}
  defstruct [:book_id, :why]
end

defmodule Datumo.StoryTest.InspectBook do
  use Datumo.Command

  embedded_schema do
    field(:book_id, :string)
    field(:damage, :string)
  end
end

defmodule Datumo.StoryTest.InspectBookDecider do
  use Datumo.StateChange

  alias Datumo.StoryTest.{BookSetAside, BookShelved, InspectBook}

  @impl true
  def query(%InspectBook{book_id: id}),
    do: Datumo.Query.types(["BookAdded"]) |> Datumo.Query.tags(["book:#{id}"])

  @impl true
  def initial_state, do: false
  @impl true
  def apply_event(_state, _event), do: true

  @impl true
  def execute(%InspectBook{}, false), do: {:error, :book_not_found}

  def execute(%InspectBook{book_id: id, damage: nil}, true),
    do: {:ok, [%BookShelved{book_id: id}]}

  def execute(%InspectBook{book_id: id, damage: why}, true),
    do: {:ok, [%BookSetAside{book_id: id, why: why}]}
end
