# A model that says its screens (screens_test): a shelf whose rows are lent
# in place and reviewed on a screen of their own, a book's page with its own
# action, and a state change on no screen.
defmodule Datumo.LiveTest.Screens.AddBook do
  use Datumo.Command, generated: [:book_id]

  embedded_schema do
    field(:book_id, :string)
    field(:title, :string)
  end

  def generated(_actor), do: %{book_id: "b1"}
end

defmodule Datumo.LiveTest.Screens.LendBook do
  use Datumo.Command, generated: [:member_id]

  embedded_schema do
    field(:book_id, :string)
    field(:member_id, :string)
  end

  def generated(_actor), do: %{member_id: "m1"}
end

defmodule Datumo.LiveTest.Screens.ReviewBook do
  use Datumo.Command

  embedded_schema do
    field(:book_id, :string)
    field(:text, :string)
  end
end

defmodule Datumo.LiveTest.Screens.RetireBook do
  use Datumo.Command

  embedded_schema do
    field(:book_id, :string)
  end
end

for {event, type} <- [
      {Datumo.LiveTest.Screens.BookAdded, "BookAdded"},
      {Datumo.LiveTest.Screens.BookLent, "BookLent"},
      {Datumo.LiveTest.Screens.BookReviewed, "BookReviewed"},
      {Datumo.LiveTest.Screens.BookRetired, "BookRetired"}
    ] do
  defmodule event do
    @derive {Datumo.Event, type: type, tags: [:book_id]}
    defstruct [:book_id, :title, :member_id, :text]
  end
end

defmodule Datumo.LiveTest.Screens.Decider do
  use Datumo.StateChange

  alias Datumo.LiveTest.Screens, as: S

  @impl true
  def query(_cmd), do: Datumo.Query.types(["BookRetired"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(state, _event), do: state
  @impl true
  def execute(%S.AddBook{} = c, _), do: {:ok, [%S.BookAdded{book_id: c.book_id, title: c.title}]}

  def execute(%S.LendBook{book_id: "refused"}, _), do: {:error, :not_on_shelf}

  def execute(%S.LendBook{} = c, _),
    do: {:ok, [%S.BookLent{book_id: c.book_id, member_id: c.member_id}]}

  def execute(%S.ReviewBook{} = c, _),
    do: {:ok, [%S.BookReviewed{book_id: c.book_id, text: c.text}]}

  def execute(%S.RetireBook{} = c, _), do: {:ok, [%S.BookRetired{book_id: c.book_id}]}
end

defmodule Datumo.LiveTest.Screens.Books do
  @behaviour Datumo.StateView
  @impl true
  def query(_), do: Datumo.Query.types(["BookAdded", "BookRetired"])
  @impl true
  def initial_state, do: []
  @impl true
  def apply_event(rows, %{"event_type" => "BookAdded", "event_data" => d}),
    do: rows ++ [%{book_id: d["book_id"], title: d["title"]}]

  def apply_event(rows, %{"event_data" => d}),
    do: Enum.reject(rows, &(&1.book_id == d["book_id"]))
end

defmodule Datumo.LiveTest.Screens.Book do
  @behaviour Datumo.StateView
  @impl true
  def query(_), do: Datumo.Query.types(["BookAdded"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(_, %{"event_data" => d}), do: %{book_id: d["book_id"], title: d["title"]}
end

defmodule Datumo.LiveTest.Screens.Model do
  use Datumo.Model,
    name: "Screens",
    identity: Datumo.LiveTest.Identity,
    store: {Datumo.LiveTest.Store, :get, []}

  alias Datumo.LiveTest.Screens, as: S

  actors do
    actor(:member, "Member")
  end

  chapter "Lending" do
    state_change "Add book" do
      command S.AddBook
      decider S.Decider
      produces S.BookAdded
      access :member
    end

    state_view "Books" do
      read_model S.Books, returns: :list, fields: [book_id: :string, title: :string]
      reads [S.BookAdded, S.BookRetired]
      access :member
      screen "Shelf"
    end

    state_change "Lend book" do
      screen "Shelf"
      command S.LendBook
      decider S.Decider
      produces S.BookLent
      access :member
    end

    state_change "Review book" do
      screen "Review"
      command S.ReviewBook
      decider S.Decider
      produces S.BookReviewed
      access :member
    end

    state_view "Book" do
      read_model S.Book,
        returns: :one,
        fields: [title: :string],
        args: [book_id: :string]

      reads [S.BookAdded]
      access :member
      screen "Book page"
    end

    state_change "Retire book" do
      screen "Book page"
      command S.RetireBook
      decider S.Decider
      produces S.BookRetired
      access :member
    end
  end
end

for {module, name} <- [
      {Datumo.LiveTest.Screens.Pages.Shelf, "Shelf"},
      {Datumo.LiveTest.Screens.Pages.Review, "Review"},
      {Datumo.LiveTest.Screens.Pages.BookPage, "Book page"}
    ] do
  defmodule module do
    use Phoenix.LiveView
    use Datumo.Live.Page, model: Datumo.LiveTest.Screens.Model, screen: name

    @impl true
    def render(assigns), do: ~H"<p>{@datumo.label}</p>"
  end
end

defmodule Datumo.LiveTest.Screens.Router do
  use Phoenix.Router
  import Phoenix.LiveView.Router

  scope "/", Datumo.LiveTest.Screens.Pages do
    live("/shelf", Shelf)
    live("/review", Review)
    live("/book", BookPage)
  end
end
