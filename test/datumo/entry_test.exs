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

  def scope(%{member_id: member}), do: %{member_id: member}
end

defmodule Datumo.EntryTest.Identity do
  @behaviour Datumo.Identity

  @impl true
  def allowed?(%{member_id: id}, :member), do: is_binary(id)
  def allowed?(_actor, _access), do: false

  @impl true
  def audit(%{member_id: id}), do: %{"member_id" => id}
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

defmodule Datumo.EntryTest do
  use ExUnit.Case, async: true

  alias Datumo.EntryTest.Model
  alias Datumo.Lending.{BookAdded, BookLent}

  @ana %{member_id: "ana"}
  @bea %{member_id: "bea"}

  setup do
    {:ok, store} = Datumo.Store.Memory.start_link()
    Process.put(:entry_store, store)

    for book <- ["b1", "b2"] do
      {:ok, _} =
        Datumo.Store.append(store, [Datumo.Event.to_event(%BookAdded{book_id: book})], {:none, 0})
    end

    {:ok, store: store}
  end

  test "the actor's fields come from the server, never from the params", %{store: store} do
    params = %{"book_id" => "b1", "member_id" => "bea", "loan_id" => "forged"}

    assert {:ok, [%BookLent{member_id: "ana", loan_id: loan}]} =
             Model.execute("Borrow book", params, @ana)

    refute loan == "forged"

    [lent] = Datumo.Store.read(store, Datumo.Query.types(["BookLent"]))
    assert lent["event_data"]["member_id"] == "ana"
  end

  test "every event written carries who, the slice and a correlation id", %{store: store} do
    {:ok, _} = Model.execute("Borrow book", %{"book_id" => "b1"}, @ana)

    [lent] = Datumo.Store.read(store, Datumo.Query.types(["BookLent"]))

    assert %{"actor" => %{"member_id" => "ana"}, "slice" => "Borrow book", "correlation_id" => id} =
             lent["event_metadata"]

    assert is_binary(id)
  end

  test "access: an actor the identity refuses is forbidden, and nothing is written",
       %{store: store} do
    assert Model.execute("Borrow book", %{"book_id" => "b1"}, %{}) == {:error, :forbidden}
    assert Datumo.Store.read(store, Datumo.Query.types(["BookLent"])) == []
  end

  test "a slice without access can't be called from outside" do
    ExUnit.CaptureLog.capture_log(fn ->
      assert Model.execute("Borrow book, undeclared", %{"book_id" => "b1"}, @ana) ==
               {:error, :forbidden}
    end)
  end

  test ":system passes every access check, even a slice without access" do
    params = %{"book_id" => "b2", "member_id" => "forged"}

    assert {:ok, [%BookLent{member_id: "system"}]} =
             Model.execute("Borrow book, undeclared", params, :system)
  end

  test "the decider still has the last word" do
    {:ok, _} = Model.execute("Borrow book", %{"book_id" => "b1"}, @ana)

    assert Model.execute("Borrow book", %{"book_id" => "b1"}, @bea) ==
             {:error, :book_already_lent}

    assert Model.execute("Borrow book", %{"book_id" => "nope"}, @ana) == {:error, :unknown_book}
  end

  test "a view is scoped by the actor, whatever the args say" do
    {:ok, _} = Model.execute("Borrow book", %{"book_id" => "b1"}, @ana)
    {:ok, _} = Model.execute("Borrow book", %{"book_id" => "b2"}, @bea)

    assert [%{"book_id" => "b1"}] = Model.read("My loans", %{member_id: "bea"}, @ana)
    assert Model.read("My loans", %{}, %{}) == {:error, :forbidden}
  end

  test "unknown slices, and a view asked for as a state change" do
    assert Model.execute("Nope", %{}, @ana) == {:error, :unknown_slice}
    assert Model.execute("My loans", %{}, @ana) == {:error, :unknown_slice}
    assert Model.read("Borrow book", %{}, @ana) == {:error, :unknown_slice}
  end

  test "the model keeps each slice's access, and its JSON too" do
    model = Model.__datumo_model__()
    access = for {_, s} <- Datumo.Model.slices(model), into: %{}, do: {s.name, s.access}

    assert access == %{
             "Borrow book" => :member,
             "Borrow book, undeclared" => nil,
             "My loans" => :member
           }

    assert model
           |> Datumo.Model.to_map()
           |> Jason.encode!()
           |> Jason.decode!()
           |> Datumo.Model.from_map() ==
             model
  end

  test "validate: the reference's access must match; a reference without it says nothing" do
    model = Model.__datumo_model__()

    reference =
      update_in(model.chapters, fn chapters ->
        for c <- chapters do
          %{
            c
            | slices:
                for(
                  s <- c.slices,
                  do: %{s | access: if(s.name == "My loans", do: :admin, else: nil)}
                )
          }
        end
      end)

    assert [{"My loans", message}] = Datumo.Model.diff(model, reference)
    assert message =~ "access is :member in the model, :admin in the reference"
  end

  test "a store that isn't up is an error, not a crash" do
    ExUnit.CaptureLog.capture_log(fn ->
      assert Datumo.EntryTest.BootingModel.execute("Borrow book", %{"book_id" => "b1"}, @ana) ==
               {:error, :store_unavailable}

      assert Datumo.EntryTest.BootingModel.read("My loans", %{}, @ana) ==
               {:error, :store_unavailable}

      dead = spawn(fn -> :ok end)
      ref = Process.monitor(dead)
      assert_receive {:DOWN, ^ref, _, _, _}
      Process.put(:entry_store, {Datumo.Store.Memory, dead})

      assert Model.execute("Borrow book", %{"book_id" => "b1"}, @ana) ==
               {:error, :store_unavailable}

      assert Model.read("My loans", %{}, @ana) == {:error, :store_unavailable}
    end)
  end
end
