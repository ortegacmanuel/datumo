defmodule Datumo.Ledger.Mirror do
  @moduledoc """
  A `Datumo.Ledger` kept on the machine and mirrored off it, so losing the
  machine doesn't lose the erasures (a restore on a new one would bring
  erased people back otherwise).

      ledger:
        {Datumo.Ledger.Mirror,
         local: {Datumo.Ledger.Files, path: "/opt/shop/ledger/erasures.jsonl"},
         remote: [
           endpoint: "https://fsn1.your-objectstorage.com",
           bucket: "shop-ledger",
           access_key_id: {:env, "LEDGER_KEY_ID"},
           secret_access_key: {:env, "LEDGER_SECRET"}
         ]}

  `remote:` takes `Datumo.Ledger.S3`'s options (or `{module, opts}` with
  `put/2` and `get/1` like it).

  How:

    * An entry is written to `local:` first, durably, as without a mirror:
      the erasure never waits for the network and never fails because of it.
    * Then the whole ledger is uploaded as one object (JSON lines), newest
      wins. A failed upload is tried again, waiting longer each time (up to a
      minute). Keep the bucket versioned or locked against deletion.
    * It never uploads fewer entries than the remote holds: when it starts,
      it reads the remote, and if the remote has more, the local ledger was
      lost or restored from somewhere old, and it refuses to start. Bring the
      local one back first: `fetch/1`. A remote it can't reach doesn't stop
      it from starting.

  `status/1` says how far the mirror is behind (`Datumo.Health.status/1`
  shows it).
  """
  @behaviour Datumo.Ledger
  use GenServer
  require Logger

  @max_backoff 60_000

  @impl Datumo.Ledger
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @impl Datumo.Ledger
  def append(pid, entry), do: GenServer.call(pid, {:append, entry})

  @impl Datumo.Ledger
  def entries(pid), do: GenServer.call(pid, :entries)

  @doc """
  `%{local: n, mirrored: n, lag: n, last_error: term}`: entries here, entries
  known to be in the remote, and the last upload error (`nil` once one
  succeeds).
  """
  def status(pid), do: GenServer.call(pid, :status)

  @doc """
  Brings the local ledger up to the remote's, before starting the app on a
  machine whose ledger was lost (`opts` as `start_link/1`'s). Appends the
  remote's entries the local one lacks. `{:ok, added}`; `{:error,
  :diverged}` when the local ledger isn't the start of the remote's.
  """
  def fetch(opts) do
    {adapter, local_opts} = Keyword.fetch!(opts, :local)
    {:ok, pid} = adapter.start_link(local_opts)

    try do
      local = Datumo.Ledger.entries({adapter, pid})

      with {:ok, remote} <- remote_entries(remote(opts)) do
        cond do
          length(local) >= length(remote) -> {:ok, 0}
          Enum.take(remote, length(local)) != local -> {:error, :diverged}
          true -> add(remote, local, {adapter, pid})
        end
      end
    after
      GenServer.stop(pid)
    end
  end

  defp add(remote, local, ledger) do
    missing = Enum.drop(remote, length(local))
    Enum.each(missing, &(:ok = Datumo.Ledger.append(ledger, &1)))
    {:ok, length(missing)}
  end

  @impl GenServer
  def init(opts) do
    {adapter, local_opts} = Keyword.fetch!(opts, :local)
    {:ok, pid} = adapter.start_link(local_opts)
    local = {adapter, pid}
    remote = remote(opts)
    count = length(Datumo.Ledger.entries(local))

    {:ok, tasks} = Task.Supervisor.start_link()

    state = %{
      local: local,
      remote: remote,
      tasks: tasks,
      count: count,
      mirrored: 0,
      error: nil,
      backoff: 1_000,
      uploading: nil,
      retry: nil
    }

    case remote_entries(remote) do
      {:ok, entries} when length(entries) > count ->
        {:stop,
         {:ledger_behind_mirror,
          "the local erasure ledger has #{count} entries and its mirror #{length(entries)}: " <>
            "it was lost or restored from an old copy. Bring it back first with " <>
            "Datumo.Ledger.Mirror.fetch/1"}}

      {:ok, entries} ->
        {:ok, %{state | mirrored: length(entries)}, {:continue, :upload}}

      {:error, reason} ->
        Logger.warning("erasure ledger mirror unreachable at start: #{inspect(reason)}")
        {:ok, %{state | error: reason}, {:continue, :upload}}
    end
  end

  @impl GenServer
  def handle_continue(:upload, state), do: {:noreply, upload(state)}

  @impl GenServer
  def handle_call({:append, entry}, _from, state) do
    :ok = Datumo.Ledger.append(state.local, entry)
    {:reply, :ok, upload(%{state | count: state.count + 1})}
  end

  def handle_call(:entries, _from, state),
    do: {:reply, Datumo.Ledger.entries(state.local), state}

  def handle_call(:status, _from, state) do
    {:reply,
     %{
       local: state.count,
       mirrored: state.mirrored,
       lag: state.count - state.mirrored,
       last_error: state.error
     }, state}
  end

  @impl GenServer
  def handle_info(:upload, state), do: {:noreply, upload(state)}
  def handle_info(:retry, state), do: {:noreply, upload(%{state | retry: nil})}

  def handle_info({ref, result}, %{uploading: {ref, sent}} = state) do
    Process.demonitor(ref, [:flush])
    state = %{state | uploading: nil}

    case result do
      :ok ->
        upload(%{state | mirrored: max(state.mirrored, sent), error: nil, backoff: 1_000})

      {:error, reason} ->
        Logger.warning(
          "erasure ledger mirror: upload failed (#{inspect(reason)}), " <>
            "trying again in #{div(state.backoff, 1000)} s"
        )

        retry = state.retry || Process.send_after(self(), :retry, state.backoff)
        %{state | error: reason, retry: retry, backoff: min(state.backoff * 2, @max_backoff)}
    end
    |> then(&{:noreply, &1})
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{uploading: {ref, _}} = state),
    do: handle_info({ref, {:error, {:crashed, reason}}}, state)

  def handle_info(_other, state), do: {:noreply, state}

  # One upload at a time, off this process: an append never waits for the
  # network, and an older ledger never lands after a newer one. What's
  # appended meanwhile goes up next. While waiting to retry, nothing new.
  defp upload(%{uploading: {_, _}} = state), do: state
  defp upload(%{retry: retry} = state) when retry != nil, do: state
  defp upload(%{count: count, mirrored: count} = state), do: state

  defp upload(state) do
    entries = Datumo.Ledger.entries(state.local)
    body = IO.iodata_to_binary(Enum.map(entries, &[Jason.encode!(&1), ?\n]))
    {module, opts} = state.remote
    task = Task.Supervisor.async_nolink(state.tasks, fn -> module.put(opts, body) end)
    %{state | uploading: {task.ref, length(entries)}}
  end

  defp remote(opts) do
    case Keyword.fetch!(opts, :remote) do
      {module, remote_opts} when is_atom(module) -> {module, remote_opts}
      remote_opts when is_list(remote_opts) -> {Datumo.Ledger.S3, remote_opts}
    end
  end

  defp remote_entries({module, opts}) do
    case module.get(opts) do
      {:ok, body} ->
        {:ok,
         body
         |> String.split("\n", trim: true)
         |> Enum.flat_map(fn line ->
           case Jason.decode(line) do
             {:ok, %{} = entry} -> [entry]
             _ -> []
           end
         end)}

      {:error, :not_found} ->
        {:ok, []}

      {:error, _} = error ->
        error
    end
  end
end
