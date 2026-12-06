defmodule Datumo.DecideTest do
  use ExUnit.Case, async: true

  import Datumo.Scenario

  alias Datumo.Lending.{BookAdded, BookLent, Decider, LendBook}

  # Straight to the store, as an earlier slice would have. The store's append
  # returns once a read can see it.
  defp add_book(store, book) do
    {:ok, _} =
      Datumo.Store.append(store, [Datumo.Event.to_event(%BookAdded{book_id: book})], {:none, 0})
  end

  defp lend(book, loan, member \\ "m1") do
    {:ok, cmd} = LendBook.new(%{"loan_id" => loan, "book_id" => book, "member_id" => member})
    cmd
  end

  describe "the scenarios, in memory" do
    test "a book that exists and isn't lent can be lent" do
      given([%BookAdded{book_id: "b1", title: "Dune"}])
      |> decide(Decider, lend("b1", "l1"))
      |> expect({:ok, [%BookLent{loan_id: "l1", book_id: "b1"}]})
    end

    test "a lent book can't be lent again" do
      given([%BookAdded{book_id: "b1"}, %BookLent{loan_id: "l0", book_id: "b1", member_id: "m0"}])
      |> decide(Decider, lend("b1", "l1"))
      |> expect({:error, :book_already_lent})
    end
  end

  describe "the command" do
    test "every field is required" do
      assert {:error, changeset} = LendBook.new(%{"loan_id" => "l1"})
      assert {_, [validation: :required]} = changeset.errors[:book_id]
    end
  end

  # The same contract against both stores: FACT, the one Datumo supports, and
  # the memory store that keeps the seam honest.
  for {name, store} <- [fact: :fact, memory: :memory] do
    describe "against the #{name} store" do
      setup do
        {:ok, store: store(unquote(store))}
      end

      test "decides, appends, and refuses the second loan", %{store: store} do
        book = "b#{System.unique_integer([:positive])}"
        add_book(store, book)

        assert {:ok, [%BookLent{}]} = Datumo.Decide.execute(store, Decider, lend(book, "l1"))

        assert {:error, :book_already_lent} =
                 Datumo.Decide.execute(store, Decider, lend(book, "l2"))
      end

      test "keeps the metadata it's given on each event", %{store: store} do
        book = "b#{System.unique_integer([:positive])}"
        add_book(store, book)

        {:ok, _} =
          Datumo.Decide.execute(store, Decider, lend(book, "l1"),
            metadata: %{"actor" => %{"member_id" => "m1"}, "slice" => "Lend book"}
          )

        [lent] =
          Datumo.Store.read(
            store,
            Datumo.Query.types(["BookLent"]) |> Datumo.Query.tags(["book:#{book}"])
          )

        assert %{"actor" => %{"member_id" => "m1"}, "slice" => "Lend book"} =
                 lent["event_metadata"]
      end

      test "ten concurrent loans of one book: exactly one wins", %{store: store} do
        book = "b#{System.unique_integer([:positive])}"
        add_book(store, book)

        results =
          1..10
          |> Task.async_stream(
            fn i -> Datumo.Decide.execute(store, Decider, lend(book, "l#{i}", "m#{i}")) end,
            max_concurrency: 10
          )
          |> Enum.map(fn {:ok, result} -> result end)

        assert Enum.count(results, &match?({:ok, _}, &1)) == 1
        assert Enum.count(results, &(&1 == {:error, :book_already_lent})) == 9
      end
    end
  end

  defp store(:fact), do: Datumo.Test.db()

  defp store(:memory) do
    {:ok, store} = Datumo.Store.Memory.start_link()
    store
  end
end
