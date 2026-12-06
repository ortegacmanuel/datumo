# The model the entry point's and the web's tests share.
defmodule Datumo.EntryTest.Borrow do
  use Datumo.Command, generated: [:loan_id, :member_id]

  embedded_schema do
    field(:loan_id, :string)
    field(:book_id, :string)
    field(:member_id, :string)
  end

  def generated(:system), do: generated(%{member_id: "system"})

  def generated(%{member_id: member}),
    do: %{loan_id: "l#{System.unique_integer([:positive])}", member_id: member}
end

defmodule Datumo.EntryTest.Decider do
  use Datumo.StateChange

  alias Datumo.EntryTest.Borrow
  alias Datumo.Lending.BookLent

  @impl true
  def query(%Borrow{book_id: book}),
    do: Datumo.Query.types(["BookAdded", "BookLent"]) |> Datumo.Query.tags(["book:#{book}"])

  @impl true
  def initial_state, do: %{added: false, lent: false}

  @impl true
  def apply_event(state, %{"event_type" => "BookAdded"}), do: %{state | added: true}
  def apply_event(state, %{"event_type" => "BookLent"}), do: %{state | lent: true}

  @impl true
  def execute(%Borrow{}, %{added: false}), do: {:error, :unknown_book}
  def execute(%Borrow{}, %{lent: true}), do: {:error, :book_already_lent}

  def execute(%Borrow{} = cmd, _state),
    do: {:ok, [%BookLent{loan_id: cmd.loan_id, book_id: cmd.book_id, member_id: cmd.member_id}]}
end

defmodule Datumo.EntryTest.MyLoans do
  @behaviour Datumo.StateView

  @impl true
  def query(_args), do: Datumo.Query.types(["BookLent"])

  @impl true
  def initial_state, do: []

  @impl true
  def apply_event(loans, %{"event_data" => d}), do: loans ++ [d]

  @impl true
  def project(loans, %{member_id: member}), do: Enum.filter(loans, &(&1["member_id"] == member))

  @impl true
  def scope(%{member_id: member}), do: %{member_id: member}
end

defmodule Datumo.EntryTest.Shelf do
  @behaviour Datumo.StateView

  @impl true
  def query(_args), do: Datumo.Query.types(["BookAdded"])

  @impl true
  def initial_state, do: []

  @impl true
  def apply_event(books, %{"event_data" => d}), do: books ++ [d["book_id"]]

  @impl true
  def project(books, limit), do: Enum.take(books, limit)

  @impl true
  def args(params), do: params |> Map.get("limit", "10") |> String.to_integer()
end

defmodule Datumo.EntryTest.BorrowScenarios do
  use Datumo.Model.Scenarios, slice: "Borrow book"

  alias Datumo.EntryTest.Borrow

  scenario "A book never added can't be borrowed" do
    decide %Borrow{loan_id: "l1", book_id: "b9", member_id: "m1"}
    expect {:error, :unknown_book}
  end
end

defmodule Datumo.EntryTest.MyLoansById do
  @behaviour Datumo.StateView

  @impl true
  def query(_member), do: Datumo.Query.types(["BookLent"])

  @impl true
  def initial_state, do: []

  @impl true
  def apply_event(loans, %{"event_data" => d}), do: loans ++ [d]

  @impl true
  def project(loans, member), do: Enum.filter(loans, &(&1["member_id"] == member))

  @impl true
  def scope(%{member_id: member}), do: member
end

defmodule Datumo.EntryTest.Loan do
  @behaviour Datumo.StateView

  @impl true
  def query(_loan), do: Datumo.Query.types(["BookLent"])

  @impl true
  def initial_state, do: []

  @impl true
  def apply_event(loans, %{"event_data" => d}), do: loans ++ [d]

  @impl true
  def project(loans, loan), do: Enum.find(loans, &(&1["loan_id"] == loan))

  @impl true
  def args(params), do: params["loan_id"]

  @impl true
  def visible?(%{"member_id" => member}, actor), do: member == actor[:member_id]
end

defmodule Datumo.EntryTest.Identity do
  @behaviour Datumo.Identity

  @impl true
  def allowed?(%{member_id: id}, :member), do: is_binary(id)
  def allowed?(_actor, _access), do: false

  @impl true
  def audit(%{member_id: id}), do: %{"member_id" => id}

  @impl true
  def identify(conn) do
    case Plug.Conn.get_req_header(conn, "x-member") do
      [id] -> %{member_id: id}
      _ -> nil
    end
  end
end

defmodule Datumo.EntryTest.Model do
  use Datumo.Model,
    name: "Entry",
    store: {Process, :get, [:entry_store]},
    identity: Datumo.EntryTest.Identity

  alias Datumo.EntryTest
  alias Datumo.Lending

  produced_elsewhere [Lending.BookAdded]

  chapter "Lending" do
    state_change "Borrow book" do
      command EntryTest.Borrow
      decider EntryTest.Decider
      produces Lending.BookLent
      scenarios EntryTest.BorrowScenarios
      access(:member)
    end

    state_change "Borrow book, undeclared" do
      command EntryTest.Borrow, name: "Borrow"
      decider EntryTest.Decider
      produces Lending.BookLent
    end

    state_view "My loans" do
      read_model EntryTest.MyLoans
      reads [Lending.BookLent]
      access(:member)
    end

    state_view "My loans, by id" do
      read_model EntryTest.MyLoansById
      reads [Lending.BookLent]
      access(:member)
    end

    state_view "Loan" do
      read_model EntryTest.Loan
      reads [Lending.BookLent]
      access(:member)
    end

    state_view "Shelf's books" do
      read_model EntryTest.Shelf
      reads [Lending.BookAdded]
      access(:public)
    end
  end
end

defmodule Datumo.EntryTest.Boom do
  def store, do: raise("the FACT database \"x\" did not start in time")
end

defmodule Datumo.EntryTest.BootingModel do
  use Datumo.Model,
    name: "Entry, booting",
    store: {Datumo.EntryTest.Boom, :store, []},
    identity: Datumo.EntryTest.Identity

  alias Datumo.EntryTest
  alias Datumo.Lending

  produced_elsewhere [Lending.BookAdded]

  chapter "Lending" do
    state_change "Borrow book" do
      command EntryTest.Borrow
      decider EntryTest.Decider
      produces Lending.BookLent
      access(:member)
    end

    state_view "My loans" do
      read_model EntryTest.MyLoans
      reads [Lending.BookLent]
      access(:member)
    end
  end
end
