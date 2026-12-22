defmodule Datumo.Live.ScreensTest do
  # Not async: the model's store is a persistent term.
  use ExUnit.Case, async: false

  alias Datumo.Live
  alias Datumo.LiveTest.Screens.{Model, Router}
  alias Datumo.LiveTest.Screens.Pages.{BookPage, Review, Shelf}

  @member %{role: :member}

  setup do
    {:ok, store} = Datumo.Store.Memory.start_link()
    :persistent_term.put({Datumo.LiveTest.Store, :store}, store)
    on_exit(fn -> :persistent_term.erase({Datumo.LiveTest.Store, :store}) end)
    {:ok, _} = Model.execute("Add book", %{title: "Dune"}, @member)
    :ok
  end

  defp socket,
    do: %Phoenix.LiveView.Socket{
      router: Router,
      assigns: %{__changed__: %{}, flash: %{}, actor: @member}
    }

  defp open(page, path, params \\ %{}) do
    {:ok, socket} = page.mount(params, %{}, socket())
    uri = "http://x" <> path <> if(params == %{}, do: "", else: "?" <> URI.encode_query(params))
    {:noreply, socket} = page.handle_params(params, uri, socket)
    socket
  end

  test "a model that says its screens" do
    assert Live.screens?(Model)
    refute Live.screens?(Datumo.LiveTest.Model)
  end

  test "a screen page is the page of each slice on it" do
    pages = Live.pages(Router, Model)
    assert pages["Books"] == "/shelf"
    assert pages["Lend book"] == "/shelf"
    assert pages["Review book"] == "/review"
    assert pages["Book"] == "/book"
    refute Map.has_key?(pages, "Add book")
    refute Map.has_key?(pages, :home)
  end

  test "the navigation has one entry per screen, named for it" do
    [%{pages: entries}] = Live.nav(Router, Model, @member)
    assert Enum.map(entries, & &1.label) == ["Shelf", "Review", "Book page"]
    assert Enum.all?(entries, &(&1.kind == :screen))
  end

  test "a screen shows its views; a row's action on the screen runs in place" do
    datumo = open(Shelf, "/shelf").assigns.datumo
    assert [%{title: "Books", rows: [%{book_id: "b1"}], actions: actions}] = datumo.sections
    assert datumo.forms == []

    assert Enum.map(actions, & &1.title) == ["Lend book", "Review book"]
    lend = Enum.find(actions, &(&1.title == "Lend book"))
    review = Enum.find(actions, &(&1.title == "Review book"))
    assert lend.in_place
    refute review.in_place
    assert Live.link(review, %{book_id: "b1"}) =~ "/review?book_id=b1"
  end

  test "nothing to type: the action runs at once and the page stays" do
    s = open(Shelf, "/shelf")
    row = Datumo.Live.Screen.encode(%{fields: [:book_id]}, %{book_id: "b1"})
    {:noreply, s} = Shelf.handle_event("act", %{"slice" => "Lend book", "row" => row}, s)

    assert s.assigns.flash["info"]
    assert s.assigns.datumo.open == nil
  end

  test "a refusal says so in the flash" do
    s = open(Shelf, "/shelf")
    row = URI.encode_query(%{"book_id" => "refused"})
    {:noreply, s} = Shelf.handle_event("act", %{"slice" => "Lend book", "row" => row}, s)
    assert s.assigns.flash["error"]
  end

  test "a form on a screen of its own: the id handed over is carried" do
    datumo = open(Review, "/review", %{"book_id" => "b1"}).assigns.datumo
    [form] = datumo.forms
    assert form.title == "Review book"
    assert Enum.map(form.fields, &{&1.name, &1.carried}) == [book_id: true, text: false]
    assert form.form[:book_id].value == "b1"
  end

  test "a form submitted elsewhere lands where the model says" do
    s = open(Review, "/review", %{"book_id" => "b1"})
    params = %{"slice" => "Review book", "command" => %{"book_id" => "b1", "text" => "Good"}}
    assert {:noreply, s} = Review.handle_event("submit", params, s)
    assert s.assigns.flash["info"]
  end

  test "something to type: the form opens in place, and closes" do
    s = open(Shelf, "/shelf")
    {:noreply, s} = Shelf.handle_event("act", %{"slice" => "Lend book", "row" => ""}, s)

    assert %{title: "Lend book", fields: [%{name: :book_id, carried: false}]} =
             s.assigns.datumo.open

    {:noreply, s} =
      Shelf.handle_event("submit", %{"slice" => "Lend book", "command" => %{"book_id" => ""}}, s)

    assert s.assigns.datumo.open.errors[:book_id]

    {:noreply, s} = Shelf.handle_event("close", %{}, s)
    assert s.assigns.datumo.open == nil
  end

  test "only the screen's own state changes run on it" do
    s = open(Shelf, "/shelf")
    row = URI.encode_query(%{"book_id" => "b1"})

    assert_raise ArgumentError, fn ->
      Shelf.handle_event("act", %{"slice" => "Review book", "row" => row}, s)
    end
  end

  test "submitted, it lands back where the person came from" do
    s = open(Review, "/review", %{"book_id" => "b1", "return_to" => "/shelf"})
    params = %{"slice" => "Review book", "command" => %{"book_id" => "b1", "text" => "Good"}}
    {:noreply, s} = Review.handle_event("submit", params, s)
    assert {:live, :redirect, %{to: "/shelf"}} = s.redirected
  end

  test "someone who may do nothing on a screen: the model's words" do
    {:ok, s} =
      Shelf.mount(%{}, %{}, %{socket() | assigns: %{__changed__: %{}, flash: %{}, actor: nil}})

    refute s.assigns.datumo.allowed?
    assert s.assigns.datumo.forbidden == Live.message(Model, "Lend book", :forbidden)
  end

  test "a view's own action is the page's, filled from its arguments" do
    datumo = open(BookPage, "/book", %{"book_id" => "b1"}).assigns.datumo
    # its own, run here; reviewing, a link to its form; lending is the shelf's
    assert [
             %{title: "Review book", in_place: false},
             %{title: "Retire book", in_place: true, fields: [:book_id]}
           ] = datumo.page_actions

    assert [%{title: "Book", actions: []}] = datumo.sections

    # without the id in the URL, there's nothing to act on
    assert open(BookPage, "/book").assigns.datumo.page_actions == []
  end

  test "in a model with screens, a subject action isn't each row's" do
    fields = Live.view_fields(Model, "Book")
    assert Live.actions(Model, "Book", fields ++ [%{name: :book_id}], @member) == []
  end

  test "a model without screens keeps its pages per slice" do
    pages = Live.pages(Datumo.LiveTest.Router, Datumo.LiveTest.Model)
    assert pages["Place order"] == "/place-order"
  end
end
