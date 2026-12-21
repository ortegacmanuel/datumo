# The `next_query` anchor (formal verification plan, step 1, 2026-12-21).
#
# Decide anchors the append condition at the position of the last event it
# folded, across the first read and the `next_query` follow-ups. If another
# writer appends E (matching the first query) and then F (matching a
# follow-up) between the two reads, the follow-up read sees F, the anchor
# moves past E, and E is neither folded nor caught by the condition: a lost
# update. This test plays exactly that interleaving against the memory store.
# The events live in test/support/decide_anchor.ex: protocols are consolidated
# before the tests compile.
defmodule Datumo.DecideAnchorTest.Reserve do
  use Datumo.Command

  embedded_schema do
    field(:lot_id, :string)
    field(:who, :string)
  end
end

# One seat per lot. The first query reads the lot; the follow-up reads its
# venue, which the lot names (a venue event never changes the answer here:
# it only has to be read).
defmodule Datumo.DecideAnchorTest.Decider do
  use Datumo.StateChange

  alias Datumo.DecideAnchorTest.{Reserve, Reserved}

  @impl true
  def query(%Reserve{lot_id: lot}) do
    Datumo.Query.types(["AnchorLotOpened", "AnchorSeatReserved"])
    |> Datumo.Query.tags(["lot:#{lot}"])
  end

  @impl true
  def next_query(%{venue: nil}), do: nil

  def next_query(%{venue: venue}),
    do: Datumo.Query.types(["AnchorVenueInspected"]) |> Datumo.Query.tags(["venue:#{venue}"])

  @impl true
  def initial_state, do: %{venue: nil, reserved: 0}

  @impl true
  def apply_event(state, %{"event_type" => "AnchorLotOpened", "event_data" => data}),
    do: %{state | venue: data["venue_id"]}

  def apply_event(state, %{"event_type" => "AnchorSeatReserved"}),
    do: %{state | reserved: state.reserved + 1}

  def apply_event(state, _event), do: state

  @impl true
  def execute(%Reserve{} = cmd, state) do
    cond do
      state.venue == nil -> {:error, :no_lot}
      state.reserved >= 1 -> {:error, :full}
      true -> {:ok, [%Reserved{lot_id: cmd.lot_id, who: cmd.who}]}
    end
  end
end

# The memory store, with a hook: before the second read (the follow-up),
# another writer appends what `before_follow_up` gives, once.
defmodule Datumo.DecideAnchorTest.Interleaving do
  @behaviour Datumo.Store

  def start(memory, before_follow_up) do
    {:ok, reads} = Agent.start_link(fn -> 0 end)
    {__MODULE__, {memory, reads, before_follow_up}}
  end

  @impl true
  def read({memory, reads, before_follow_up}, query) do
    if Agent.get_and_update(reads, &{&1 + 1, &1 + 1}) == 2 do
      for events <- before_follow_up do
        {:ok, _} = Datumo.Store.append(memory, events, {:none, 0})
      end
    end

    Datumo.Store.read(memory, query)
  end

  @impl true
  def append({memory, _, _}, events, condition),
    do: Datumo.Store.append(memory, events, condition)

  @impl true
  def subscribe({memory, _, _}, query), do: Datumo.Store.subscribe(memory, query)
end

defmodule Datumo.DecideAnchorTest do
  use ExUnit.Case, async: true

  alias Datumo.DecideAnchorTest.{Decider, Inspected, Interleaving, Opened, Reserve, Reserved}

  defp event(struct), do: Datumo.Event.to_event(struct)

  defp reserve(who) do
    {:ok, cmd} = Reserve.new(%{"lot_id" => "l1", "who" => who})
    cmd
  end

  defp reservations(memory) do
    Datumo.Store.read(memory, Datumo.Query.types(["AnchorSeatReserved"]))
  end

  setup do
    {:ok, memory} = Datumo.Store.Memory.start_link()

    {:ok, _} =
      Datumo.Store.append(memory, [event(%Opened{lot_id: "l1", venue_id: "v1"})], {:none, 0})

    {:ok, memory: memory}
  end

  test "without interleaving, the second reservation is refused", %{memory: memory} do
    assert {:ok, [%Reserved{}]} = Datumo.Decide.execute(memory, Decider, reserve("ana"))
    assert {:error, :full} = Datumo.Decide.execute(memory, Decider, reserve("bea"))
    assert length(reservations(memory)) == 1
  end

  test "a reservation written between the first read and the follow-up is not lost",
       %{memory: memory} do
    # E matches the first query; F, after it, matches the follow-up.
    store =
      Interleaving.start(memory, [
        [event(%Reserved{lot_id: "l1", who: "ana"})],
        [event(%Inspected{venue_id: "v1"})]
      ])

    # Right: the condition catches E, Decide retries, sees the seat taken.
    assert {:error, :full} = Datumo.Decide.execute(store, Decider, reserve("bea"))
    assert length(reservations(memory)) == 1
  end

  test "E alone between the reads is caught (the follow-up sees nothing new)",
       %{memory: memory} do
    store = Interleaving.start(memory, [[event(%Reserved{lot_id: "l1", who: "ana"})]])

    assert {:error, :full} = Datumo.Decide.execute(store, Decider, reserve("bea"))
    assert length(reservations(memory)) == 1
  end
end
