# Events for test/datumo/decide_anchor_test.exs (the `next_query` anchor
# repro). Here and not in the test: `Datumo.Event` is consolidated first.
defmodule Datumo.DecideAnchorTest.Opened do
  @derive {Datumo.Event, type: "AnchorLotOpened", tags: [:lot_id, :venue_id]}
  defstruct [:lot_id, :venue_id]
end

defmodule Datumo.DecideAnchorTest.Reserved do
  @derive {Datumo.Event, type: "AnchorSeatReserved", tags: [:lot_id]}
  defstruct [:lot_id, :who]
end

defmodule Datumo.DecideAnchorTest.Inspected do
  @derive {Datumo.Event, type: "AnchorVenueInspected", tags: [:venue_id]}
  defstruct [:venue_id]
end
