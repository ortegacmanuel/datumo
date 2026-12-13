defmodule Datumo.Store.Fact do
  @moduledoc """
  The FACT store. Reads by picking the right index instead of walking the
  ledger, appends with FACT's DCB condition, and doesn't return from an append
  until a read can see it.

  ## Reading by index

  `Fact.read(db, {:query, item})` turns the query into a function and **walks
  the entire ledger**, applying it event by event: O(n) on store size.
  Measured:

      tag query, store of    200 events →   1.3 ms
      tag query, store of 20,000 events → 235.0 ms
      the same, via the tag index       →   0.07 ms   (3,300×)

  FACT keeps indices on disk (`indices/event_tags`, `indices/event_type`); they
  just aren't used unless you ask. This adapter picks the most selective one and
  filters in memory, with `Datumo.Query.selects?/2`, whatever the index can't
  express:

    * **With tags** → the first tag's index, then the other tags and the types
      in memory. Almost every slice: tags carry ids, so the index returns a
      handful of events.
    * **Types only** → one index per type, merged by position.
    * **Anything else** (`:all`, `:none`, `data` queries) → FACT's scan.

  `data` queries: **avoid them.** Without the matching indexer their behaviour
  depends on store state. Classify with tags, which are indexed.

  The result is identical to the scan: same events, same order, same fields.
  `test/datumo/store_test.exs` holds it, query by query.

  ## Reading what you just wrote

  `Fact.append/3` returns a few milliseconds before the event is visible to an
  index read (measured: 7–10 ms). `append/3` here waits until it is, so a
  LiveView that writes and immediately re-reads shows the new state. The wait
  reads by the events' own type and tags, which carry a unique id, so it's
  cheap.

  ## Errors

  `%Fact.ConcurrencyError{}` becomes `{:error, :conflict}`. `:index_timeout`
  (FACT 0.4.2+ waits for every index to reach the ledger before checking a
  condition, and gives up without writing if they don't in time) becomes
  `{:error, :retry}`.
  """

  @behaviour Datumo.Store

  require Logger

  # The measured delay is around 10 ms; 2 s is a deliberately absurd margin, so
  # it only runs out if something is badly wrong.
  @visibility_attempts 400
  @visibility_wait_ms 5

  @boot_attempts 100
  @boot_wait_ms 20

  @doc """
  Creates a FACT store in the folder `path`, named after it (FACT names a
  database after its folder, and the app opens it by that name). The same as
  `mix fact.create --path path --quiet`, without Mix: a release can run it.
  """
  @spec create(Path.t()) :: :ok | {:error, term()}
  def create(path) do
    path = Path.expand(path)
    File.mkdir_p!(Path.dirname(path))

    command = %Fact.Genesis.Command.CreateDatabase.V1{
      args: [path: path, name: Path.basename(path)]
    }

    with {:ok, [genesis], encryption} <-
           Fact.Genesis.Decider.decide(Fact.Genesis.Decider.initial_state(), command) do
      Fact.Genesis.TheCreator.let_there_be_light(genesis, encryption)
      :ok
    end
  end

  @doc """
  The absolute path FACT recorded in the store at `path` when it was created
  (its `.bootstrap`). FACT works there, whatever folder the store is opened
  from: a copy or a restore anywhere else still reads and writes the
  original. `{:error, :no_store}` when `path` holds no store.
  """
  @spec recorded_path(Path.t()) :: {:ok, Path.t()} | {:error, :no_store}
  def recorded_path(path) do
    with true <- File.exists?(Path.join(path, ".bootstrap")),
         {:ok, bootstrap} <- File.read(Path.join(path, ".bootstrap")),
         {:ok, %{"storage" => %{"options" => %{"path" => recorded}}}} <- Jason.decode(bootstrap) do
      {:ok, recorded}
    else
      _ -> {:error, :no_store}
    end
  end

  @doc """
  Waits until FACT's indexes hold every event in the store, up to `timeout`
  ms. FACT rebuilds them in the background when it opens (all of them
  after a restore, which leaves them out): until then a query misses
  events, and a decision on it would be on part of the history.
  `:ok` or `{:error, :index_timeout}`.
  """
  @spec await_indexes(String.t(), timeout()) :: :ok | {:error, :index_timeout}
  def await_indexes(db, timeout \\ 60_000) do
    case Fact.Database.last_position(db) do
      position when is_integer(position) -> Fact.Database.await_indexed(db, position, timeout)
      _ -> :ok
    end
  end

  @doc false
  # `Datumo.App`'s first child: returns once the indexes are complete,
  # starting nothing. `store` may be a function (the store still booting).
  def start_when_indexed(store, timeout) do
    case if(is_function(store, 0), do: store.(), else: store) do
      db when is_binary(db) ->
        case await_indexes(db, timeout) do
          :ok -> :ignore
          {:error, reason} -> {:error, reason}
        end

      _other ->
        :ignore
    end
  end

  @doc """
  The id of the FACT database named `name`, once it can take an append.

  It waits for the `Fact.EventLedger` to be alive, not just for the id to
  appear. FACT boots in two steps: first the database is registered, and there
  is already an id; then the ledger starts and takes the file lock. Returning
  the id in between looks like it works and fails on the first append with a
  "no process". Raises after two seconds.

  An app's `fact_db/0` is this, with its database's name:

      def fact_db, do: Datumo.Store.Fact.database_id!("fact_db")
  """
  @spec database_id!(String.t()) :: String.t()
  def database_id!(name, attempts \\ @boot_attempts) do
    with {:ok, db} <- Fact.Registry.get_database_id(name),
         true <- ledger_alive?(db) do
      db
    else
      _ when attempts > 0 ->
        Process.sleep(@boot_wait_ms)
        database_id!(name, attempts - 1)

      _ ->
        raise "the FACT database #{inspect(name)} did not start in time " <>
                "(no id and no ledger after #{@boot_attempts * @boot_wait_ms} ms)"
    end
  end

  # The per-database registry is also created during boot, so there's an
  # instant where it doesn't exist; `Registry.lookup/2` on a registry that
  # doesn't exist raises rather than returning `[]`, hence the `whereis` first.
  defp ledger_alive?(db) do
    registry = Fact.Registry.registry(db)

    case Process.whereis(registry) do
      nil -> false
      _pid -> match?([{_pid, _}], Registry.lookup(registry, Fact.EventLedger))
    end
  rescue
    # The registry is registered a moment before its table is: not yet.
    ArgumentError -> false
  end

  @impl true
  def read(db, query) do
    ensure_data_indexer(query)
    query |> Datumo.Query.items() |> read_items(db)
  end

  @impl true
  def append(db, events, {query, position}) do
    ensure_data_indexer(query)

    case Fact.append(
           db,
           events,
           condition(Datumo.Query.join(Datumo.Query.items(query)), position)
         ) do
      {:ok, last} ->
        await_visibility(db, events, last)
        {:ok, last}

      {:error, %Fact.ConcurrencyError{}} ->
        {:error, :conflict}

      {:error, :index_timeout} ->
        {:error, :retry}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # A relay between FACT's catch-up subscription and the subscriber: FACT
  # sends `{:record, {id, record}}` and `:caught_up`; the subscriber gets
  # `{:datumo_event, record}`, as from every store. The relay watches the
  # subscriber and stops with it; the FACT subscription is linked to the relay
  # and stops with it too. `subscribe/2` returns once FACT has caught up (from
  # `:end`, so with nothing to replay): from then on, no append is missed.
  @subscribe_timeout 5_000

  @impl true
  def subscribe(_db, :none), do: :ok

  def subscribe(db, query) do
    ensure_data_indexer(query)

    source =
      case query |> Datumo.Query.items() |> Datumo.Query.join() do
        :all -> :all
        items -> {:query, items |> to_fact() |> List.wrap()}
      end

    subscriber = self()
    ack = make_ref()

    {:ok, relay} =
      Task.start(fn ->
        Process.monitor(subscriber)
        {:ok, _} = Fact.subscribe(db, source, position: :end, subscriber: self())
        relay(subscriber, ack)
      end)

    receive do
      {^ack, :ok} -> :ok
    after
      @subscribe_timeout ->
        Process.exit(relay, :kill)
        {:error, :timeout}
    end
  end

  defp relay(subscriber, ack) do
    receive do
      :caught_up ->
        send(subscriber, {ack, :ok})
        relay(subscriber, ack)

      {:record, {_id, record}} ->
        send(subscriber, {:datumo_event, record})
        relay(subscriber, ack)

      {:DOWN, _, :process, ^subscriber, _} ->
        :ok
    end
  end

  # FACT's `append/3` takes query items or a function, not `:all`/`:none`.
  defp condition(:none, _position), do: nil
  defp condition(:all, position), do: {Fact.QueryItem.to_function(:all), position}
  defp condition(query, position), do: {to_fact(query), position}

  # FACT checks `function_exported?(Fact.EventDataIndexer, :child_spec, 1)`
  # without loading the module first (database.ex:37, :137), so the first data
  # query of a VM where nothing has loaded it fails with
  # `{:error, :invalid_indexer_module}`. Loading it here avoids that.
  defp ensure_data_indexer(query) do
    if query |> Datumo.Query.items() |> Enum.any?(&match?(%Datumo.Query{data: [_ | _]}, &1)),
      do: Code.ensure_loaded(Fact.EventDataIndexer)

    :ok
  end

  @doc "A `Datumo.Query` as FACT's query items."
  def to_fact(:all), do: :all
  def to_fact(:none), do: :none

  def to_fact(items) when is_list(items),
    do: items |> Enum.map(&to_fact/1) |> Fact.QueryItem.join()

  def to_fact(%Datumo.Query{types: types, tags: tags, data: data}) do
    item = %Fact.QueryItem{}
    item = if types == [], do: item, else: Fact.QueryItem.types(item, types)
    item = if tags == [], do: item, else: Fact.QueryItem.tags(item, tags)
    if data == [], do: item, else: Fact.QueryItem.data(item, data)
  end

  # Composite: each item is an alternative. Union them and sort by position so
  # the fold sees the same sequence a scan would.
  defp read_items([item], db), do: read_item(db, item)

  defp read_items(items, db) do
    items
    |> Enum.flat_map(&read_item(db, &1))
    |> Enum.uniq_by(& &1["event_id"])
    |> Enum.sort_by(& &1["store_position"])
  end

  defp read_item(_db, :none), do: []
  defp read_item(db, %Datumo.Query{data: [_ | _]} = query), do: scan(db, query)

  defp read_item(db, %Datumo.Query{tags: [tag | _]} = query) do
    db
    |> index(Fact.EventTagsIndexer, tag)
    |> Enum.filter(&Datumo.Query.selects?(query, &1))
  end

  defp read_item(db, %Datumo.Query{tags: [], types: [type]}) do
    index(db, Fact.EventTypeIndexer, type)
  end

  defp read_item(db, %Datumo.Query{tags: [], types: [_ | _] = types}) do
    types
    |> Enum.flat_map(&index(db, Fact.EventTypeIndexer, &1))
    |> Enum.sort_by(& &1["store_position"])
  end

  defp read_item(db, query), do: scan(db, query)

  defp scan(db, query), do: db |> Fact.read({:query, to_fact(query)}) |> Enum.to_list()

  # An index file can hold the same event twice: an indexer whose checkpoint
  # was lost (emptied by a kill mid-write) or lagged behind its lines when the
  # BEAM died re-indexes from there and appends lines it already had. FACT's
  # own scan only uses the index as a set of ids, so it is immune; reading the
  # index directly is not, and a fold would apply the event twice. The first
  # copy is in store order, so keeping it keeps the order.
  defp index(db, indexer, key) do
    db |> Fact.read({:index, {indexer, nil}, key}) |> Enum.uniq_by(& &1["event_id"])
  end

  defp await_visibility(db, events, position) do
    query =
      events
      |> Enum.map(fn e -> Datumo.Query.types([e.type]) |> Datumo.Query.tags(e.tags) end)
      |> Datumo.Query.join()

    await(db, query, position, @visibility_attempts)
  end

  defp await(_db, _query, position, 0) do
    Logger.warning("the event at position #{position} did not become visible in time")
    :timeout
  end

  defp await(db, query, position, attempts) do
    visible =
      db
      |> read(query)
      |> Enum.reduce(0, fn event, highest -> max(event["store_position"] || 0, highest) end)

    if visible >= position do
      :ok
    else
      Process.sleep(@visibility_wait_ms)
      await(db, query, position, attempts - 1)
    end
  end
end
