defmodule Datumo.Store do
  @moduledoc """
  Where the events live. Datumo is built for [FACT](https://hexdocs.pm/fact),
  and FACT is the store it supports: pass the FACT database id wherever Datumo
  asks for a store, and `Datumo.Store.Fact` serves it.

  This behaviour is the seam that keeps the rest of Datumo, and every slice,
  from naming the store. It is **unstable**: it exists so a second store can be
  added if FACT ever reaches a limit, not as a plugin API. Its only other
  implementation, `Datumo.Store.Memory`, keeps the seam honest and runs tests.

  A store is either a FACT database id (a string) or `{adapter, ref}`.

  ## The contract

  * `read/2` returns the events `query` selects, in position order, as
    records: `"event_id"`, `"event_type"`, `"event_tags"`, `"event_data"`
    (string keys, as JSON gives them back), `"event_metadata"` and
    `"store_position"`. It sees every event whose append has returned.
  * `append/3` writes the events (`%{type:, data:, tags:}`, what
    `Datumo.Event.to_event/1` gives) all or nothing, **only if** no event
    selected by the condition's query was written after the condition's
    position. It returns the position of the last event written,
    `{:error, :conflict}` when the condition fails, `{:error, :retry}` when the
    store couldn't check it in time and wrote nothing, or another error.
  """

  @type t :: String.t() | {module(), term()}
  @type record :: %{required(String.t()) => term()}
  @type event :: %{type: String.t(), data: map(), tags: [String.t()]}
  @type condition :: {Datumo.Query.t(), non_neg_integer()}

  @callback read(ref :: term(), Datumo.Query.t()) :: [record()]
  @callback append(ref :: term(), [event()], condition()) ::
              {:ok, pos_integer()} | {:error, :conflict | :retry | term()}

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
    adapter.append(ref, events, condition)
  end

  defp resolve(db) when is_binary(db), do: {Datumo.Store.Fact, db}
  defp resolve({adapter, _ref} = store) when is_atom(adapter), do: store
end
