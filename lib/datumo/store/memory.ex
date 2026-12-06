defmodule Datumo.Store.Memory do
  @moduledoc """
  A store in a process's memory, with the same contract as `Datumo.Store.Fact`:
  records with the same fields, the same DCB append condition, all-or-nothing
  appends. For tests and experiments; nothing survives the process.

      {:ok, store} = Datumo.Store.Memory.start_link()
      Datumo.Decide.execute(store, MyDecider, cmd)

  `start_link/1` returns `{:ok, {Datumo.Store.Memory, pid}}`, a store every
  Datumo function accepts.
  """

  @behaviour Datumo.Store

  use Agent

  @doc "Starts an empty store. Returns `{:ok, {#{inspect(__MODULE__)}, pid}}`."
  def start_link(opts \\ []) do
    with {:ok, pid} <- Agent.start_link(fn -> {[], 0, []} end, opts) do
      {:ok, {__MODULE__, pid}}
    end
  end

  @impl true
  def read(pid, query) do
    Agent.get(pid, fn {records, _last, _subscribers} ->
      records |> Enum.reverse() |> Enum.filter(&Datumo.Query.selects?(query, &1))
    end)
  end

  @impl true
  def append(pid, events, {query, position}) do
    Agent.get_and_update(pid, fn {records, last, subscribers} = state ->
      conflict? =
        Enum.any?(records, fn r ->
          r["store_position"] > position and Datumo.Query.selects?(query, r)
        end)

      if conflict? do
        {{:error, :conflict}, state}
      else
        new =
          events
          |> Enum.with_index(last + 1)
          |> Enum.map(fn {event, pos} -> record(event, pos) end)

        subscribers = Enum.filter(subscribers, fn {sub, _} -> Process.alive?(sub) end)

        for {sub, query} <- subscribers,
            record <- new,
            Datumo.Query.selects?(query, record),
            do: send(sub, {:datumo_event, record})

        last = last + length(events)
        {{:ok, last}, {Enum.reverse(new) ++ records, last, subscribers}}
      end
    end)
  end

  @impl true
  def subscribe(pid, query) do
    subscriber = self()

    Agent.update(pid, fn {records, last, subscribers} ->
      {records, last, [{subscriber, query} | subscribers]}
    end)
  end

  defp record(event, position) do
    %{
      "event_id" => Ecto.UUID.generate(),
      "event_type" => event.type,
      "event_tags" => Map.get(event, :tags, []),
      "event_data" => event |> Map.get(:data, %{}) |> Jason.encode!() |> Jason.decode!(),
      "event_metadata" => event |> Map.get(:metadata, %{}) |> Jason.encode!() |> Jason.decode!(),
      "store_position" => position,
      "store_timestamp" => System.os_time(:microsecond)
    }
  end
end
