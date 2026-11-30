defmodule Datumo.DecideTest do
  use ExUnit.Case, async: true

  import Datumo.Scenario

  alias Datumo.Lending.{BookAdded, BookLent, Decider, LendBook}

  # Straight to FACT, as an earlier slice would have, then wait until the index
  # shows it: `Decide` waits for its own writes, not for ones made around it.
  defp add_book(db, book) do
    {:ok, position} = Fact.append(db, Datumo.Event.to_event(%BookAdded{book_id: book}))
    :ok = Fact.Database.await_indexed(db, position, 5_000)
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

  describe "against FACT" do
    test "decides, appends, and refuses the second loan" do
      db = Datumo.Test.db()
      book = "b#{System.unique_integer([:positive])}"
      add_book(db, book)

      assert {:ok, [%BookLent{}]} = Datumo.Decide.execute(db, Decider, lend(book, "l1"))
      assert {:error, :book_already_lent} = Datumo.Decide.execute(db, Decider, lend(book, "l2"))
    end

    test "ten concurrent loans of one book: exactly one wins" do
      db = Datumo.Test.db()
      book = "b#{System.unique_integer([:positive])}"
      add_book(db, book)

      results =
        1..10
        |> Task.async_stream(
          fn i -> Datumo.Decide.execute(db, Decider, lend(book, "l#{i}", "m#{i}")) end,
          max_concurrency: 10
        )
        |> Enum.map(fn {:ok, result} -> result end)

      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &(&1 == {:error, :book_already_lent})) == 9
    end
  end
end
