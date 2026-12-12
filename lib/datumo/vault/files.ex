defmodule Datumo.Vault.Files do
  @moduledoc """
  A `Datumo.Vault` in a directory, beside the event store: the default for
  an app with no database (since 0.7.40). `{Datumo.Vault.Files, path:
  "/opt/app/data/vault"}`.

      <path>/subjects/<subject_key>/<purpose>.json   ref => value, state, written_at
      <path>/subjects/<subject_key>/claims.json      the subject's unique claims
      <path>/unique/<ns>/<digest>                    the holder and the value's ref
      <path>/restricted/<subject_key>                the subject's restricted purposes

  Names are keyed hashes, so the file system shows neither ids nor values.
  Every write goes to a temporary file, synced, then renamed over the old
  one. One process owns the directory and serializes the writes, which is
  what makes a claim atomic: run one per directory, on one node.

  Back the directory up with the event store, on the same schedule. An
  erasure or a restriction an older backup undoes is applied again from
  the ledger (`Datumo.Ledger`) when the personal layer starts.
  """
  @behaviour Datumo.Vault
  use GenServer

  alias Datumo.Vault

  @impl Vault
  def start_link(opts) do
    path = Keyword.fetch!(opts, :path)
    GenServer.start_link(__MODULE__, path, Keyword.take(opts, [:name]))
  end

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
  def sweep(pid, older_than), do: GenServer.call(pid, {:sweep, older_than}, 60_000)
  @impl Vault
  def restrict(pid, subject_key, purpose),
    do: GenServer.call(pid, {:restrict, subject_key, purpose})

  @impl Vault
  def restrictions(pid), do: GenServer.call(pid, :restrictions, 60_000)

  @impl GenServer
  def init(path) do
    Process.flag(:sensitive, true)
    File.mkdir_p!(Path.join(path, "subjects"))
    File.mkdir_p!(Path.join(path, "unique"))
    File.mkdir_p!(Path.join(path, "restricted"))
    {:ok, path}
  end

  @impl GenServer
  def handle_call({:put, list}, _from, path) do
    now = now()

    for {{sk, purpose}, entries} <- Enum.group_by(list, &Vault.split_ref(&1.ref)) do
      update(path, sk, purpose, fn file ->
        Enum.reduce(entries, file, fn %{ref: ref, value: v}, acc ->
          Map.put(acc, ref, %{"v" => v, "s" => "pending", "at" => now})
        end)
      end)
    end

    {:reply, :ok, path}
  end

  def handle_call({:commit, refs}, _from, path) do
    for {{sk, purpose}, refs} <- Enum.group_by(refs, &Vault.split_ref/1) do
      update(path, sk, purpose, fn file ->
        Enum.reduce(refs, file, fn ref, acc ->
          case acc do
            %{^ref => entry} -> Map.put(acc, ref, %{entry | "s" => "committed"})
            _ -> acc
          end
        end)
      end)
    end

    {:reply, :ok, path}
  end

  def handle_call({:fetch, refs}, _from, path) do
    found =
      for {{sk, purpose}, refs} <- Enum.group_by(refs, &Vault.split_ref/1),
          file = load(purpose_file(path, sk, purpose)),
          ref <- refs,
          %{"v" => v} <- [file[ref]],
          into: %{},
          do: {ref, v}

    {:reply, found, path}
  end

  def handle_call({:erase, sk, purpose}, _from, path) do
    dir = subject_dir(path, sk)

    files =
      if purpose == :all,
        do: Path.wildcard(Path.join(dir, "*.json")) -- [Path.join(dir, "claims.json")],
        else: [purpose_file(path, sk, purpose)]

    Enum.each(files, &File.rm/1)

    {gone, kept} =
      Enum.split_with(claims(path, sk), fn [_ns, _d, p] -> purpose == :all or p == purpose end)

    for [ns, digest, _] <- gone, do: File.rm(claim_file(path, ns, digest))
    write_claims(path, sk, kept)

    case restricted(path, sk) -- if(purpose == :all, do: restricted(path, sk), else: [purpose]) do
      [] -> File.rm(restricted_file(path, sk))
      left -> write(restricted_file(path, sk), left)
    end

    {:reply, :ok, path}
  end

  def handle_call({:restrict, sk, purpose}, _from, path) do
    write(restricted_file(path, sk), Enum.uniq(restricted(path, sk) ++ [purpose]))
    {:reply, :ok, path}
  end

  def handle_call(:restrictions, _from, path) do
    found =
      for file <- Path.wildcard(Path.join([path, "restricted", "*"])),
          not String.ends_with?(file, ".tmp"),
          sk = Path.basename(file),
          purpose <- load(file, []),
          do: {sk, purpose}

    {:reply, found, path}
  end

  def handle_call({:claim, ns, digest, subject, ref}, _from, path) do
    file = claim_file(path, ns, digest)

    case load(file, nil) do
      nil ->
        {sk, purpose} = Vault.split_ref(ref)
        File.mkdir_p!(Path.dirname(file))
        write(file, %{"subject" => subject, "ref" => ref})
        write_claims(path, sk, Enum.uniq(claims(path, sk) ++ [[ns, digest, purpose]]))
        {:reply, {:ok, :new}, path}

      %{"subject" => ^subject} ->
        {:reply, {:ok, :held}, path}

      _ ->
        {:reply, {:error, :taken}, path}
    end
  end

  def handle_call({:release, ns, digest}, _from, path) do
    drop_claim(path, ns, digest)
    {:reply, :ok, path}
  end

  def handle_call({:lookup, ns, digest}, _from, path) do
    case load(claim_file(path, ns, digest), nil) do
      %{"subject" => subject} -> {:reply, {:ok, subject}, path}
      nil -> {:reply, :error, path}
    end
  end

  def handle_call({:sweep, older_than}, _from, path) do
    cutoff = now() - older_than

    for file <- Path.wildcard(Path.join([path, "subjects", "*", "*.json"])),
        Path.basename(file) != "claims.json" do
      entries =
        file
        |> load()
        |> Map.reject(fn {_, %{"s" => s, "at" => at}} -> s == "pending" and at < cutoff end)

      if entries == %{}, do: File.rm(file), else: write(file, entries)
    end

    for file <- Path.wildcard(Path.join([path, "unique", "*", "*"])),
        %{"ref" => ref} <- [load(file, nil)],
        {sk, purpose} = Vault.split_ref(ref),
        not Map.has_key?(load(purpose_file(path, sk, purpose)), ref) do
      drop_claim(path, Path.basename(Path.dirname(file)), Path.basename(file))
    end

    {:reply, :ok, path}
  end

  defp drop_claim(path, ns, digest) do
    file = claim_file(path, ns, digest)

    with %{"ref" => ref} <- load(file, nil) do
      {sk, _} = Vault.split_ref(ref)
      write_claims(path, sk, Enum.reject(claims(path, sk), &match?([^ns, ^digest, _], &1)))
    end

    File.rm(file)
  end

  defp update(path, sk, purpose, fun) do
    file = purpose_file(path, sk, purpose)
    File.mkdir_p!(Path.dirname(file))
    write(file, fun.(load(file)))
  end

  defp claims(path, sk), do: load(Path.join(subject_dir(path, sk), "claims.json"), [])

  defp write_claims(path, sk, []), do: File.rm(Path.join(subject_dir(path, sk), "claims.json"))

  defp write_claims(path, sk, list) do
    File.mkdir_p!(subject_dir(path, sk))
    write(Path.join(subject_dir(path, sk), "claims.json"), list)
  end

  defp subject_dir(path, sk), do: Path.join([path, "subjects", safe(sk)])

  defp purpose_file(path, sk, purpose),
    do: Path.join(subject_dir(path, sk), "#{safe(purpose)}.json")

  defp claim_file(path, ns, digest), do: Path.join([path, "unique", safe(ns), safe(digest)])

  defp restricted_file(path, sk), do: Path.join([path, "restricted", safe(sk)])
  defp restricted(path, sk), do: load(restricted_file(path, sk), [])

  # Names come from hashes and the model's atoms; refuse anything that could leave the directory.
  defp safe(name) do
    if name =~ ~r/\A[A-Za-z0-9_\-\.]+\z/ and name not in [".", ".."],
      do: name,
      else: raise(ArgumentError, "not a vault name: #{inspect(name)}")
  end

  defp load(file, default \\ %{}) do
    case File.read(file) do
      {:ok, body} -> Jason.decode!(body)
      {:error, :enoent} -> default
    end
  end

  defp write(file, data) do
    tmp = file <> ".tmp"
    File.write!(tmp, Jason.encode!(data), [:sync])
    File.rename!(tmp, file)
  end

  defp now, do: System.system_time(:millisecond)
end
