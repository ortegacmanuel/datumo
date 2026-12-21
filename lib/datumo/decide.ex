defmodule Datumo.Decide do
  @moduledoc """
  The engine behind every write: read → fold → decide → append, with DCB and
  optimistic concurrency.

  `store` is a FACT database id or any `Datumo.Store`.

  On a conflict (`{:error, :conflict}`) it repeats the whole cycle (re-read,
  re-fold, re-decide, re-append). Same on `{:error, :retry}`: the store
  couldn't check the condition in time and wrote nothing (FACT 0.4.2+ waits for
  every index to reach the ledger first).

  `execute/4` doesn't return until a read can see what it wrote: the store
  guarantees it (`Datumo.Store`). A LiveView that writes and immediately
  re-reads shows the new state.

  ## Where the append condition is anchored, and its ceiling

  The append is conditional: "fail if any event matching this query appeared
  **after position P**". Today `P` is the position of the last folded event,
  which is **0** when there's nothing to fold — and for a brand-new entity that
  is the normal case, because nobody has written about it before.

  With `P = 0`, FACT scans the **entire** ledger applying the query, inside the
  `handle_call` of the single writing process. It's linear in accumulated
  history. Measured:

      ledger of     531 events → decide  29 ms
      ledger of   7,591 events → decide 256 ms
      ledger of  37,651 events → decide  1.1 s
      ledger of 157,711 events → decide  4.5 s

  **It isn't solved here on purpose**, because most systems never reach those
  numbers. When it starts to hurt, **the seam is `read_and_fold/3`**: have it
  return `max(visibility_mark, last)` instead of `last`, where the mark is the
  position up to which every FACT index has caught up (FACT announces it over
  PubSub as `{:indexed, position}`).

  Ask for the mark **before** reading, not after: that way everything the read
  can return sits below it, and the condition still watches from the mark
  onwards — which is where a concurrent writer would be. With that, the same
  decision over 157,711 events drops from 4.5 s to 8 ms.

  And the anchor can't be the head of the ledger: `Datumo.Store.Fact` reads **by
  index**, and FACT's indices are maintained asynchronously. Anchoring at the
  head would be claiming to have seen events the index hadn't published yet.
  """

  require Logger

  @max_retries 3

  @doc """
  Decides `cmd` with `decider` and appends the events. Options:

    * `:metadata` — a JSON-able map stored with each event written
      (`"event_metadata"` when read back). `Datumo.Entry` puts who caused
      them there; `Datumo.Processor` puts the automation. Datumo adds
      `"recorded_at"`, the time it was written (ISO 8601, UTC).
    * `:extra_tags`, `:retries`.
  """
  def execute(db, decider, cmd, opts \\ []) do
    extra_tags = Keyword.get(opts, :extra_tags, [])
    retries = Keyword.get(opts, :retries, @max_retries)
    metadata = Keyword.get(opts, :metadata)

    do_execute(db, decider, cmd, {extra_tags, metadata}, retries)
  end

  defp do_execute(db, decider, cmd, extra, retries) do
    {state, last_position, follow_ups} = read_and_fold(db, decider, cmd)

    case decider.execute(cmd, state) do
      {:ok, events} ->
        unprotected(db, events) ||
          append(db, decider, cmd, extra, retries, events, last_position, follow_ups)

      {:error, reason} ->
        {:error, reason}
    end
  end

  # An event with personal fields goes only to a store that keeps them out
  # of the events (`Datumo.Store.Personal`): never written in the clear.
  defp unprotected(db, events) do
    personal =
      for event <- events,
          impl = Datumo.Event.impl_for(event),
          impl != nil and Datumo.Exported.exported?(impl, :spec, 0),
          Map.get(impl.spec(), :personal, []) != [],
          do: impl.spec().type

    if personal != [] and not Datumo.Store.Personal.protects?(db) do
      Logger.error(
        "#{Enum.join(Enum.uniq(personal), ", ")} hold personal data and the store doesn't keep it " <>
          "out of the events: start Datumo.App with `personal:` (nothing written)"
      )

      {:error, :personal_data_unprotected}
    end
  end

  defp append(
         db,
         decider,
         cmd,
         {extra_tags, metadata} = extra,
         retries,
         events,
         last_position,
         follow_ups
       ) do
    new_events =
      events
      |> Enum.map(&Datumo.Event.to_event/1)
      |> append_extra_tags(extra_tags)
      |> with_metadata(metadata)

    condition =
      {Datumo.Query.join(List.wrap(decider.append_condition(cmd)) ++ follow_ups), last_position}

    case Datumo.Store.append(db, new_events, condition) do
      {:ok, _position} ->
        {:ok, events}

      {:error, :conflict} when retries > 0 ->
        Logger.debug("concurrency conflict, retrying (#{retries} left)")
        do_execute(db, decider, cmd, extra, retries - 1)

      {:error, :retry} when retries > 0 ->
        Logger.warning(
          "the store couldn't check the condition in time, retrying (#{retries} left)"
        )

        do_execute(db, decider, cmd, extra, retries - 1)

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Returns the folded state, the anchor for the append condition and the
  # follow-up queries read through `next_query/1`, which join the condition: a
  # decision is invalidated by a change to anything it read.
  # See the moduledoc: today the anchor is the last folded event's position, and
  # this is where you raise it to the visibility mark once the ledger grows.
  defp read_and_fold(db, decider, cmd) do
    {state, last, first, follow_ups} = fold(decider, cmd, &Datumo.Store.read(db, &1))
    {state, last, Enum.reject(follow_ups, &(&1 in first))}
  end

  @doc """
  The read-and-fold loop, with the read passed in: `decider.query(cmd)`, then
  `next_query/1` until nothing new, folding with `apply_event/2`.

  Returns `{state, last_position, first_query_items, every_query_item_read}`.
  Production reads the store; `Datumo.Scenario` reads the scenario's `given`, so a
  test runs this same loop and a wrong query fails the scenario.
  """
  def fold(decider, cmd, read) do
    Code.ensure_loaded!(decider)
    first = List.wrap(decider.query(cmd))
    {state, last, items} = settle(read, decider, MapSet.new(first))
    {state, last, first, MapSet.to_list(items)}
  end

  # Each round reads **every** query item so far in one read and folds that
  # read from scratch; it stops when `next_query/1` asks for nothing new. So
  # the state and the anchor come from a single read of everything the
  # condition watches: anything written after it is past the anchor and the
  # condition catches it.
  #
  # Before 0.7.76 the follow-ups were read on their own and merged with the
  # first read, and the anchor was the newest event of either. An event for
  # the first query written between the two reads, followed by one for a
  # follow-up, fell below the anchor unseen: a lost update
  # (test/datumo/decide_anchor_test.exs). The fix costs no extra read: the
  # last round reads the first query again along with the follow-ups.
  defp settle(read_fun, decider, items) do
    events =
      items
      |> MapSet.to_list()
      |> read_fun.()
      |> Enum.uniq_by(& &1["event_id"])
      |> Enum.sort_by(& &1["store_position"])

    {state, last} =
      Enum.reduce(events, {decider.initial_state(), 0}, fn event, {state, _pos} ->
        {decider.apply_event(state, event), event["store_position"] || 0}
      end)

    new =
      if Datumo.Exported.exported?(decider, :next_query, 1),
        do:
          state |> decider.next_query() |> List.wrap() |> Enum.reject(&MapSet.member?(items, &1)),
        else: []

    case new do
      [] -> {state, last, items}
      more -> settle(read_fun, decider, MapSet.union(items, MapSet.new(more)))
    end
  end

  # Every event records when it was written (`"recorded_at"`, since 0.7.42):
  # a retention period may run from it.
  defp with_metadata(events, metadata) do
    metadata =
      Map.put(metadata || %{}, "recorded_at", DateTime.utc_now() |> DateTime.to_iso8601())

    Enum.map(events, &Map.put(&1, :metadata, metadata))
  end

  defp append_extra_tags(events, []), do: events

  defp append_extra_tags(events, extra_tags) do
    Enum.map(events, fn event ->
      Map.update(event, :tags, extra_tags, &(&1 ++ extra_tags))
    end)
  end
end
