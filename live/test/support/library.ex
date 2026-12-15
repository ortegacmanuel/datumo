# A model for next steps and row actions across chapters (next_step_test).
defmodule Datumo.LiveNextStepTest.Lend do
  use Datumo.Command, generated: [:member_id]

  embedded_schema do
    field(:book_id, :string)
    field(:member_id, :string)
  end

  def generated(%{account_id: id}), do: %{member_id: id}
end

defmodule Datumo.LiveNextStepTest.Queue do
  use Datumo.Command, generated: [:member_id]

  embedded_schema do
    field(:book_id, :string)
    field(:member_id, :string)
  end

  def generated(%{account_id: id}), do: %{member_id: id}
end

defmodule Datumo.LiveNextStepTest.Move do
  use Datumo.Command

  embedded_schema do
    field(:book_id, :string)
    field(:shelf_id, :string)
  end
end

defmodule Datumo.LiveNextStepTest.Retire do
  use Datumo.Command

  embedded_schema do
    field(:book_id, :string)
  end
end

defmodule Datumo.LiveNextStepTest.Decider do
  use Datumo.StateChange
  @impl true
  def query(_cmd), do: Datumo.Query.types(["BookAdded"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(state, _event), do: state
  @impl true
  def execute(_cmd, _state), do: {:error, :no}
end

defmodule Datumo.LiveNextStepTest.BookAdded do
  @derive {Datumo.Event, type: "BookAdded", tags: [:book_id]}
  defstruct [:book_id, :title, :copies]
end

# A book with copies leads to lending it; one without, to the queue.
defmodule Datumo.LiveNextStepTest.Shelf do
  @behaviour Datumo.StateView
  @impl true
  def query(_), do: Datumo.Query.types(["BookAdded"])
  @impl true
  def initial_state, do: []
  @impl true
  def apply_event(rows, %{"event_data" => d}) do
    step = if d["copies"] > 0, do: "Lend book", else: "Join queue"
    rows ++ [%{book_id: d["book_id"], title: d["title"], next_step: step}]
  end
end

defmodule Datumo.LiveNextStepTest.ShelfScenarios do
  use Datumo.Model.Scenarios, slice: "Shelf"

  alias Datumo.LiveNextStepTest.BookAdded

  scenario "A book with copies is lent, one without is queued for" do
    given [
      %BookAdded{book_id: "b1", title: "Dune", copies: 1},
      %BookAdded{book_id: "b2", title: "Emma", copies: 0}
    ]

    read nil

    expect [
      %{book_id: "b1", next_step: "Lend book"},
      %{book_id: "b2", next_step: "Join queue"}
    ]
  end
end

defmodule Datumo.LiveNextStepTest.Identity do
  @behaviour Datumo.Identity
  @impl true
  def allowed?(%{roles: roles}, access), do: to_string(access) in roles
  def allowed?(_, _), do: false
  @impl true
  def audit(_), do: %{}
  @impl true
  def identify(_), do: nil
end

defmodule Datumo.LiveNextStepTest.Model do
  use Datumo.Model, name: "Library", identity: Datumo.LiveNextStepTest.Identity

  alias Datumo.LiveNextStepTest, as: T

  chapter "Lending" do
    state_view "Shelf" do
      read_model T.Shelf,
        returns: :list,
        fields: [book_id: :string, title: :string, next_step: :string],
        next_step: :next_step

      reads [T.BookAdded]
      scenarios T.ShelfScenarios
      access :member
    end

    state_view "Loans" do
      read_model T.Shelf,
        returns: :list,
        fields: [book_id: :string, title: :string]

      reads [T.BookAdded]
      access :member
    end

    state_change "Lend book" do
      command T.Lend
      decider T.Decider
      produces T.BookAdded
      access :member
    end

    state_change "Retire book" do
      command T.Retire
      decider T.Decider
      produces T.BookAdded
      access :member
    end
  end

  chapter "Queue" do
    state_change "Join queue" do
      command T.Queue
      decider T.Decider
      produces T.BookAdded
      access :member
    end
  end

  chapter "Shelves" do
    state_change "Move book" do
      command T.Move
      decider T.Decider
      produces T.BookAdded
      access :member
    end
  end
end
