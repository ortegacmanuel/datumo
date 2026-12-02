# Slices laid out as the kit lays them out, for the generator's tests.
defmodule Datumo.Gen.Slices.LendBook.LendBook do
  use Datumo.Command

  embedded_schema do
    field(:book_id, :string)
  end
end

defmodule Datumo.Gen.Slices.LendBook.Lent do
  @derive {Datumo.Event, type: "Lent", tags: [:book_id]}
  defstruct [:book_id]
end

defmodule Datumo.Gen.Slices.LendBook.Decider do
  use Datumo.StateChange
  def query(_cmd), do: Datumo.Query.types(["Lent"])
  def initial_state, do: nil
  def apply_event(state, _event), do: state
  def execute(_cmd, _state), do: {:ok, []}
end

defmodule Datumo.Gen.Slices.ReturnBook.Returned do
  @derive {Datumo.Event, type: "Returned", tags: [:book_id]}
  defstruct [:book_id]
end

defmodule Datumo.Gen.Slices.MemberSLoans.ReadModel do
  @behaviour Datumo.StateView
  # "Archived" has no struct: a retired slice's events, still folded.
  def query(_args), do: Datumo.Query.types(["Lent", "Returned", "Archived"])
  def initial_state, do: %{}
  def apply_event(state, _event), do: state
end

defmodule Datumo.Gen.Slices.SendReminder.Processor do
  def start_link(_opts), do: :ignore
end

defmodule Datumo.Gen.Slices.SendReminder.SendReminder do
  use Datumo.Command

  embedded_schema do
    field(:book_id, :string)
  end
end

defmodule Datumo.Gen.Slices.SendReminder.Reminded do
  @derive {Datumo.Event, type: "Reminded", tags: [:book_id]}
  defstruct [:book_id]
end

defmodule Datumo.Gen.Slices.SendReminder.Decider do
  use Datumo.StateChange
  def query(_cmd), do: Datumo.Query.types(["Reminded"])
  def initial_state, do: nil
  def apply_event(state, _event), do: state
  def execute(_cmd, _state), do: {:ok, []}
end
