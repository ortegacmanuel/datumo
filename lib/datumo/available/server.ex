defmodule Datumo.Available.Server do
  @moduledoc """
  What one actor can do now, kept up to date (since 0.7.81, experimental):
  the process behind `Datumo.Available.watch/3`. One per model and actor,
  under the model's `Datumo.App` when its `Datumo.Available` switch is on.

    * It works the list out when it starts (`Datumo.Available.compute/5`,
      for the actor's homes' actions, `Datumo.Available.home_actions/2`)
      and replies to each watcher with it.
    * It waits for the event types the dry runs read, and only those: a
      relay process subscribes to them in the store, and is replaced by a
      new one when the types change (a store has no unsubscribe).
    * After an event it waits for `quiet` ms with no other (50 by default,
      as `Datumo.Entry.watch/6`), works the list out again, and sends
      `{:datumo_available, list}` to every watcher if it changed.
    * It stops `idle` ms (30 s by default) after its last watcher is gone,
      so a page that reloads finds it still there.

  It runs on one node: a cluster would run one per node, each with its own
  subscription.
  """

  use GenServer, restart: :temporary

  require Logger

  @quiet 50
  @idle 30_000

  @doc false
  def watch(model, actor, opts) do
    case Process.whereis(Datumo.Available.supervisor(model)) do
      nil -> {:error, :not_started}
      _sup -> subscribe(model, actor, opts, 1)
    end
  end

  # A server that's stopping as the call arrives (idle) exits the call:
  # start another and ask again, once.
  defp subscribe(model, actor, opts, retries) do
    with {:ok, pid} <- server(model, actor, opts) do
      GenServer.call(pid, {:watch, self()}, 30_000)
    end
  catch
    :exit, _reason when retries > 0 -> subscribe(model, actor, opts, retries - 1)
  end

  defp server(model, actor, opts) do
    name = {:via, Registry, {Datumo.Available.registry(model), actor}}
    opts = opts |> Keyword.take([:quiet, :idle]) |> Keyword.merge(model: model, actor: actor)

    case DynamicSupervisor.start_child(
           Datumo.Available.supervisor(model),
           {__MODULE__, [name: name] ++ opts}
         ) do
      {:ok, pid} -> {:ok, pid}
      {:error, {:already_started, pid}} -> {:ok, pid}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: opts[:name])

  @impl true
  def init(opts) do
    state = %{
      model: Keyword.fetch!(opts, :model),
      actor: Keyword.fetch!(opts, :actor),
      quiet: Keyword.get(opts, :quiet, @quiet),
      idle: Keyword.get(opts, :idle, @idle),
      watchers: %{},
      list: nil,
      types: nil,
      relay: nil,
      timer: nil,
      idle_timer: nil
    }

    {:ok, state, {:continue, :compute}}
  end

  @impl true
  def handle_continue(:compute, state), do: {:noreply, recompute(state)}

  @impl true
  def handle_call({:watch, pid}, _from, state) do
    state =
      if Map.has_key?(state.watchers, pid),
        do: state,
        else: %{state | watchers: Map.put(state.watchers, pid, Process.monitor(pid))}

    {:reply, {:ok, state.list}, cancel_idle(state)}
  end

  @impl true
  def handle_info({:available_event, relay}, %{relay: relay} = state) do
    if state.timer, do: Process.cancel_timer(state.timer)
    {:noreply, %{state | timer: Process.send_after(self(), :recompute, state.quiet)}}
  end

  # From a relay already replaced: its types aren't the ones waited for.
  def handle_info({:available_event, _old}, state), do: {:noreply, state}

  def handle_info(:recompute, state) do
    old = state.list
    state = recompute(%{state | timer: nil})

    if state.list != old,
      do: for(pid <- Map.keys(state.watchers), do: send(pid, {:datumo_available, state.list}))

    {:noreply, state}
  end

  def handle_info({:DOWN, _ref, :process, pid, _reason}, state) do
    state = %{state | watchers: Map.delete(state.watchers, pid)}

    if state.watchers == %{},
      do: {:noreply, %{state | idle_timer: Process.send_after(self(), :idle, state.idle)}},
      else: {:noreply, state}
  end

  def handle_info(:idle, %{watchers: watchers} = state) when watchers == %{},
    do: {:stop, :normal, state}

  def handle_info(:idle, state), do: {:noreply, state}
  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, %{relay: relay}) do
    if relay, do: Process.exit(relay, :kill)
    :ok
  end

  defp cancel_idle(%{idle_timer: nil} = state), do: state

  defp cancel_idle(state) do
    Process.cancel_timer(state.idle_timer)
    %{state | idle_timer: nil}
  end

  defp recompute(%{model: model, actor: actor} = state) do
    store = Datumo.Store.Personal.over(model, model.__datumo_store__())
    start = System.monotonic_time()

    {list, types, folds} =
      Datumo.Available.compute(
        model.__datumo_model__(),
        store,
        model.__datumo_identity__(),
        actor,
        only: Datumo.Available.home_actions(model, actor)
      )

    :telemetry.execute(
      [:datumo, :available, :recompute],
      %{duration: System.monotonic_time() - start, actions: length(list), folds: folds},
      %{model: model, types: types}
    )

    follow(%{state | list: list}, types, store)
  end

  # Subscribes to `types` through a new relay when they changed.
  defp follow(%{types: types} = state, types, _store), do: state

  defp follow(state, types, store) do
    if state.relay, do: Process.exit(state.relay, :kill)

    case Datumo.Entry.resolve_store(store) do
      {:ok, store} -> %{state | types: types, relay: relay(store, query(types))}
      {:error, _} -> %{state | types: nil, relay: nil}
    end
  end

  defp query(:all), do: :all

  defp query(types) do
    if MapSet.size(types) == 0, do: :none, else: Datumo.Query.types(MapSet.to_list(types))
  end

  # A process that subscribes to `query` and tells the server about each
  # event; it ends with the server, or when the server replaces it.
  defp relay(_store, :none), do: nil

  defp relay(store, query) do
    server = self()

    spawn(fn ->
      ref = Process.monitor(server)

      case store_subscribe(store, query) do
        :ok ->
          forward(server, ref)

        {:error, reason} ->
          Logger.error("Datumo.Available: can't follow the store: #{inspect(reason)}")
      end
    end)
  end

  defp store_subscribe(store, query) do
    Datumo.Store.subscribe(store, query)
  catch
    :exit, reason -> {:error, reason}
  end

  defp forward(server, ref) do
    receive do
      {:DOWN, ^ref, _, _, _} ->
        :ok

      {:datumo_event, _record} ->
        send(server, {:available_event, self()})
        forward(server, ref)
    end
  end
end
