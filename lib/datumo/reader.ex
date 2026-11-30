defmodule Datumo.Reader do
  @moduledoc """
  Reads events from a store: the read that contexts use outside the decide and
  view loops.

  `read/2` is `Datumo.Store.read/2`: with a FACT database id it reads by index
  (see `Datumo.Store.Fact`). `selects?/2` is `Datumo.Query.selects?/2`, the
  in-memory match every store and `Datumo.Scenario` share.
  """

  @doc "The events `query` selects, in position order. See `Datumo.Store`."
  defdelegate read(store, query), to: Datumo.Store

  @doc "Whether `query` selects `event`. See `Datumo.Query.selects?/2`."
  defdelegate selects?(query, event), to: Datumo.Query
end
