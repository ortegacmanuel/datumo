defmodule Datumo.Vault.Memory do
  @moduledoc """
  A `Datumo.Vault` in a process: for tests and scenarios. Gone when the
  process stops.
  """
  @behaviour Datumo.Vault
  use GenServer

  alias Datumo.Vault

  @impl Vault
  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, :ok, Keyword.take(opts, [:name]))

  @impl Vault
  def put(pid, entries), do: GenServer.call(pid, {:put, entries})
  @impl Vault
  def commit(pid, refs), do: GenServer.call(pid, {:commit, refs})
  @impl Vault
  def fetch(pid, refs), do: GenServer.call(pid, {:fetch, refs})
  @impl Vault
  def erase(pid, subject_key, purpose), do: GenServer.call(pid, {:erase, subject_key, purpose})
  @impl Vault
  def claim(pid, ns, digest, subject, ref),
    do: GenServer.call(pid, {:claim, ns, digest, subject, ref})

  @impl Vault
  def release(pid, ns, digest), do: GenServer.call(pid, {:release, ns, digest})
  @impl Vault
  def lookup(pid, ns, digest), do: GenServer.call(pid, {:lookup, ns, digest})
  @impl Vault
  def sweep(pid, older_than), do: GenServer.call(pid, {:sweep, older_than})
  @impl Vault
  def restrict(pid, subject_key, purpose),
    do: GenServer.call(pid, {:restrict, subject_key, purpose})

  @impl Vault
  def restrictions(pid), do: GenServer.call(pid, :restrictions)

  @impl GenServer
  def init(:ok) do
    Process.flag(:sensitive, true)

    # entries: ref => {value, :pending | :committed, written_at}; claims: {ns, digest} => {subject, ref}
    {:ok, %{entries: %{}, claims: %{}, restricted: MapSet.new()}}
  end

  @impl GenServer
  def handle_call({:put, list}, _from, s) do
    now = now()

    entries =
      Enum.reduce(list, s.entries, fn %{ref: ref, value: value}, acc ->
        Map.put(acc, ref, {Vault.json(value), :pending, now})
      end)

    {:reply, :ok, %{s | entries: entries}}
  end

  def handle_call({:commit, refs}, _from, s) do
    entries =
      Enum.reduce(refs, s.entries, fn ref, acc ->
        case acc do
          %{^ref => {v, _, at}} -> Map.put(acc, ref, {v, :committed, at})
          _ -> acc
        end
      end)

    {:reply, :ok, %{s | entries: entries}}
  end

  def handle_call({:fetch, refs}, _from, s) do
    found = for ref <- refs, {v, _state, _} <- [s.entries[ref]], into: %{}, do: {ref, v}
    {:reply, found, s}
  end

  def handle_call({:erase, subject_key, purpose}, _from, s) do
    gone? = fn ref ->
      {sk, p} = Vault.split_ref(ref)
      sk == subject_key and (purpose == :all or p == purpose)
    end

    entries = Map.reject(s.entries, fn {ref, _} -> gone?.(ref) end)
    claims = Map.reject(s.claims, fn {_, {_, ref}} -> gone?.(ref) end)

    restricted =
      MapSet.reject(s.restricted, fn {sk, p} ->
        sk == subject_key and (purpose == :all or p == purpose)
      end)

    {:reply, :ok, %{s | entries: entries, claims: claims, restricted: restricted}}
  end

  def handle_call({:restrict, sk, purpose}, _from, s),
    do: {:reply, :ok, %{s | restricted: MapSet.put(s.restricted, {sk, purpose})}}

  def handle_call(:restrictions, _from, s), do: {:reply, MapSet.to_list(s.restricted), s}

  def handle_call({:claim, ns, digest, subject, ref}, _from, s) do
    case s.claims[{ns, digest}] do
      nil -> {:reply, {:ok, :new}, put_in(s.claims[{ns, digest}], {subject, ref})}
      {^subject, _} -> {:reply, {:ok, :held}, s}
      _ -> {:reply, {:error, :taken}, s}
    end
  end

  def handle_call({:release, ns, digest}, _from, s),
    do: {:reply, :ok, %{s | claims: Map.delete(s.claims, {ns, digest})}}

  def handle_call({:lookup, ns, digest}, _from, s) do
    case s.claims[{ns, digest}] do
      {subject, _} -> {:reply, {:ok, subject}, s}
      nil -> {:reply, :error, s}
    end
  end

  def handle_call({:sweep, older_than}, _from, s) do
    cutoff = now() - older_than

    entries =
      Map.reject(s.entries, fn {_, {_, state, at}} -> state == :pending and at < cutoff end)

    claims = Map.filter(s.claims, fn {_, {_, ref}} -> Map.has_key?(entries, ref) end)
    {:reply, :ok, %{s | entries: entries, claims: claims}}
  end

  defp now, do: System.system_time(:millisecond)
end
