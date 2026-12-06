defmodule Datumo.EntryLoadingTest do
  # Not async: it unloads modules others use.
  use ExUnit.Case, async: false

  alias Datumo.EntryTest.{Identity, Model, MyLoans}
  alias Datumo.Lending.{BookAdded, BookLent}

  test "an optional callback counts on its first use, before its module is loaded" do
    {:ok, store} = Datumo.Store.Memory.start_link()
    Process.put(:entry_store, store)

    events =
      for {book, member} <- [{"b1", "ana"}, {"b2", "bea"}],
          do: [
            %BookAdded{book_id: book},
            %BookLent{loan_id: book, book_id: book, member_id: member}
          ]

    {:ok, _} =
      Datumo.Store.append(
        store,
        Enum.map(List.flatten(events), &Datumo.Event.to_event/1),
        {:none, 0}
      )

    for module <- [MyLoans, Identity] do
      :code.purge(module)
      :code.delete(module)
    end

    refute :erlang.module_loaded(MyLoans)

    assert [%{"member_id" => "ana"}] =
             Model.read("My loans", %{member_id: "bea"}, %{member_id: "ana"})
  end
end
