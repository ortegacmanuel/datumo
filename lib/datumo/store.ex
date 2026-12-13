defmodule Datumo.Store do
  @moduledoc """
  Where the events live. Datumo is built for [FACT](https://hexdocs.pm/fact),
  and FACT is the store it supports: pass the FACT database id wherever Datumo
  asks for a store, and `Datumo.Store.Fact` serves it.

  This behaviour is the seam that keeps the rest of Datumo, and every slice,
  from naming the store. Since 0.7.38 its contract (below) is fixed and
  tested: `Datumo.Store.Conformance` runs it against FACT and
  `Datumo.Store.Memory`, and any other adapter (UmaDB, a Postgres store) is
  one that passes the same tests. Layers over it (`Datumo.Store.Personal`) are
  written against the contract, never against FACT.

  A store is either a FACT database id (a string) or `{adapter, ref}`.

  ## The contract

  * `read/2` returns the events `query` selects, in position order, as
    records: `"event_id"`, `"event_type"`, `"event_tags"`, `"event_data"`
    (string keys, as JSON gives them back), `"event_metadata"` and
    `"store_position"`. It sees every event whose append has returned.
  * `append/3` writes the events (`%{type:, data:, tags:}`, what
    `Datumo.Event.to_event/1` gives, plus an optional `metadata:` map that
    comes back as `"event_metadata"`) all or nothing, **only if** no event
    selected by the condition's query was written after the condition's
    position. It returns the position of the last event written,
    `{:error, :conflict}` when the condition fails, `{:error, :retry}` when the
    store couldn't check it in time and wrote nothing, or another error.
  * `subscribe/2` (since 0.7.3) makes the calling process hear of every event
    `query` selects that is appended **after** the call returns: one
    `{:datumo_event, record}` message per event, in position order, the record
    as `read/2` gives it. Nothing from before the call is replayed (read for
    that). The subscription ends when the subscriber does. It is a wake-up
    signal, not a delivery guarantee: a subscriber that must not miss work
    also reads on a timer (`Datumo.Processor` does).
  """

  @type t :: String.t() | {module(), term()}
  @type record :: %{required(String.t()) => term()}
  @type event :: %{
          required(:type) => String.t(),
          required(:data) => map(),
          required(:tags) => [String.t()],
          optional(:metadata) => map()
        }
  @type condition :: {Datumo.Query.t(), non_neg_integer()}

  @callback read(ref :: term(), Datumo.Query.t()) :: [record()]
  @callback append(ref :: term(), [event()], condition()) ::
              {:ok, pos_integer()} | {:error, :conflict | :retry | term()}
  @callback subscribe(ref :: term(), Datumo.Query.t()) :: :ok | {:error, term()}

  @doc "Reads the records `query` selects, in position order."
  @spec read(t(), Datumo.Query.t()) :: [record()]
  def read(store, query) do
    {adapter, ref} = resolve(store)
    adapter.read(ref, query)
  end

  @doc "Appends `events` if `condition` holds. See the moduledoc."
  @spec append(t(), [event()], condition()) ::
          {:ok, pos_integer()} | {:error, :conflict | :retry | term()}
  def append(store, events, condition) do
    {adapter, ref} = resolve(store)
    # Held for a backup's moment (`Datumo.Store.Fence`).
    Datumo.Store.Fence.within(fn -> adapter.append(ref, events, condition) end)
  end

  @doc """
  Subscribes the calling process to the events `query` selects, from now on.
  See the moduledoc.
  """
  @spec subscribe(t(), Datumo.Query.t()) :: :ok | {:error, term()}
  def subscribe(store, query) do
    {adapter, ref} = resolve(store)
    adapter.subscribe(ref, query)
  end

  defp resolve(db) when is_binary(db), do: {Datumo.Store.Fact, db}
  defp resolve({adapter, _ref} = store) when is_atom(adapter), do: store
end
