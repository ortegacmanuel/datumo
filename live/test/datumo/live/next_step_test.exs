defmodule Datumo.LiveNextStepTest do
  use ExUnit.Case, async: true

  alias Datumo.Live
  alias Datumo.LiveNextStepTest.Model

  @member %{account_id: "ana", roles: ["member"]}

  test "a list's next step is no field: it's each row's action" do
    assert Enum.map(Live.view_fields(Model, "Shelf"), & &1.name) == [:book_id, :title]
    assert Enum.map(Live.columns(Model, "Shelf"), & &1.name) == [:title]
  end

  test "with a next step, row actions from any chapter, when the row has every id their command takes" do
    actions = Live.actions(Model, "Shelf", Live.view_fields(Model, "Shelf"), @member)

    # The view's chapter first; "Move book" needs a shelf_id the rows don't have.
    assert Enum.map(actions, & &1.title) == ["Lend book", "Retire book", "Join queue"]
    assert Live.actions(Model, "Shelf", Live.view_fields(Model, "Shelf"), nil) == []
  end

  test "a view without a next step keeps to its chapter's actions" do
    actions = Live.actions(Model, "Loans", Live.view_fields(Model, "Loans"), @member)
    assert Enum.map(actions, & &1.title) == ["Lend book", "Retire book"]
  end

  test "a next step is offered only on the rows that lead to it; other actions on all" do
    actions = Live.actions(Model, "Shelf", Live.view_fields(Model, "Shelf"), @member)
    offered = fn row -> for a <- actions, Live.offered?(a, row), do: a.title end

    assert offered.(%{book_id: "b1", next_step: "Lend book"}) == ["Lend book", "Retire book"]

    assert offered.(%{"book_id" => "b2", "next_step" => "Join queue"}) == [
             "Retire book",
             "Join queue"
           ]

    assert offered.(%{book_id: "b3", next_step: nil}) == ["Retire book"]

    lend = Enum.find(actions, &(&1.title == "Lend book"))
    assert Live.link(lend, %{book_id: "b1", next_step: "Lend book"}) == "/lend-book?book_id=b1"
  end
end
