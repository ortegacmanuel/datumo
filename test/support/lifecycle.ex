# A model with deprecated and retired slices, on the entry point's fixture.
defmodule Datumo.LifecycleTest.BookReserved do
  @derive {Datumo.Event, type: "BookReserved", tags: [:book_id]}
  defstruct [:book_id, :member_id]
end

defmodule Datumo.LifecycleTest.OldReservations do
  @behaviour Datumo.StateView

  @impl true
  def query(_args), do: Datumo.Query.types(["BookReserved"])

  @impl true
  def initial_state, do: []

  @impl true
  def apply_event(books, %{"event_data" => d}), do: books ++ [d["book_id"]]

  @impl true
  def project(books, _args), do: books
end

defmodule Datumo.LifecycleTest.Model do
  use Datumo.Model,
    name: "Lifecycle",
    store: {Process, :get, [:entry_store]},
    identity: Datumo.EntryTest.Identity

  alias Datumo.EntryTest
  alias Datumo.Lending
  alias Datumo.LifecycleTest

  produced_elsewhere [Lending.BookAdded]

  chapter "Lending" do
    state_change "Borrow book" do
      status :deprecated, since: ~D[2026-12-01], sunset: ~D[2027-03-01]
      command EntryTest.Borrow
      decider EntryTest.Decider
      produces Lending.BookLent
      access :member
    end

    state_view "Shelf's books" do
      status :deprecated
      read_model EntryTest.Shelf
      reads [Lending.BookAdded]
      access :public
    end

    state_change "Reserve book" do
      status :retired, since: ~D[2026-11-01]
      produces LifecycleTest.BookReserved
    end

    state_view "Reservations" do
      status :retired
    end

    automation "Remind reservations" do
      status :retired
    end

    state_view "Old reservations" do
      read_model LifecycleTest.OldReservations
      reads [LifecycleTest.BookReserved]
      access :public
    end
  end

  retired LifecycleTest.BookReserved, because: :dropped
  retired "BookWeeded", because: :dropped
end
