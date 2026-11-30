# A one-slice app for Datumo's own tests: lend a book that exists and isn't
# already lent.
defmodule Datumo.Lending.BookAdded do
  @derive {Datumo.Event, type: "BookAdded", tags: [:book_id]}
  defstruct [:book_id, :title]
end

defmodule Datumo.Lending.BookLent do
  @derive {Datumo.Event, type: "BookLent", tags: [:book_id, :member_id]}
  defstruct [:loan_id, :book_id, :member_id]
end

defmodule Datumo.Lending.LendBook do
  use Datumo.Command

  embedded_schema do
    field(:loan_id, :string)
    field(:book_id, :string)
    field(:member_id, :string)
  end
end

defmodule Datumo.Lending.Decider do
  use Datumo.StateChange

  alias Datumo.Lending.{BookLent, LendBook}

  @impl true
  def query(%LendBook{book_id: book_id}) do
    Fact.QueryItem.types(["BookAdded", "BookLent"]) |> Fact.QueryItem.tags(["book:#{book_id}"])
  end

  @impl true
  def initial_state, do: %{added: false, lent: false}

  @impl true
  def apply_event(state, %{"event_type" => "BookAdded"}), do: %{state | added: true}
  def apply_event(state, %{"event_type" => "BookLent"}), do: %{state | lent: true}

  @impl true
  def execute(%LendBook{} = cmd, state) do
    cond do
      not state.added ->
        {:error, :book_not_found}

      state.lent ->
        {:error, :book_already_lent}

      true ->
        {:ok, [%BookLent{loan_id: cmd.loan_id, book_id: cmd.book_id, member_id: cmd.member_id}]}
    end
  end
end
