defmodule Datumo.Restore do
  @moduledoc """
  Puts a backup cut (`Datumo.Backup`) back in place, with the app stopped:

      bin/shop eval 'Datumo.Restore.run(:shop, from: "/opt/shop/backup/restored")'

  It refuses, changing nothing, when:

    * the cut doesn't match its manifest (`Datumo.Backup.verify/1`);
    * the cut's store was created somewhere else than where this app keeps
      its store (FACT works at the path it recorded, so a store restored
      elsewhere would read and write the old one);
    * the store is open: its lock is held (the app is running);
    * the app keeps personal data and its erasure ledger has fewer entries
      than at the cut, or is missing: bring it back from its mirror first
      (`Datumo.Ledger.Mirror`), or a restore would bring back people who
      asked to be erased.

  Then it moves what's there aside (`<path>.before-restore-<time>`) and
  copies the cut in: the store, the vault and the app's backed-up folders.
  A symlink in the store's path is kept: the copy goes where it points.
  Start the app next; the personal layer applies the ledger again before
  the app serves (`/up`).
  """

  alias Datumo.Backup

  @doc """
  `{:ok, %{moved_aside: paths}}` or `{:error, problems}`. Options: `from:`
  (the cut), and the app's settings to override, as `Datumo.Backup.run/2`.
  """
  def run(app, opts) do
    from = opts |> Keyword.fetch!(:from) |> Path.expand()
    settings = Backup.settings(app, opts)

    with {:ok, manifest} <- Backup.verify(from),
         [] <- problems(settings, manifest, from) do
      stamp = DateTime.utc_now() |> Calendar.strftime("%Y%m%dT%H%M%SZ")

      places =
        [{Path.join(from, "fact_db"), settings.store}] ++
          if(settings.vault, do: [{Path.join(from, "vault"), settings.vault}], else: []) ++
          for {name, path} <- settings.folders,
              Map.has_key?(manifest["folders"] || %{}, name),
              do: {Path.join([from, "folders", name]), path}

      aside =
        for {_source, target} <- places, File.exists?(target) do
          moved = "#{target}.before-restore-#{stamp}"
          File.rename!(target, moved)
          moved
        end

      for {source, target} <- places do
        File.mkdir_p!(Path.dirname(target))
        File.cp_r!(source, target)
      end

      {:ok, %{moved_aside: aside}}
    else
      {:error, problems} -> {:error, problems}
      problems when is_list(problems) -> {:error, problems}
    end
  end

  defp problems(settings, manifest, from) do
    Enum.reject(
      [
        place(settings.store, Path.join(from, "fact_db")),
        lock(settings.store),
        ledger(settings, manifest)
      ],
      &is_nil/1
    )
  end

  defp place(nil, _cut), do: "the app has no `:fact_path`"

  defp place(store, cut) do
    case Datumo.Store.Fact.recorded_path(cut) do
      {:ok, recorded} ->
        if Datumo.Release.resolve(recorded) != store,
          do:
            "the cut's store was created at #{recorded} and this app keeps its store at " <>
              "#{store}: FACT would work at #{recorded}. Restore it on a machine where the " <>
              "store lives at #{recorded}"

      {:error, :no_store} ->
        "the cut has no store"
    end
  end

  defp lock(store) do
    socket = Path.join(store, "lock.sock")

    case File.exists?(socket) &&
           :gen_tcp.connect({:local, socket}, 0, [:binary, active: false], 1_000) do
      {:ok, conn} ->
        :gen_tcp.close(conn)
        "the store at #{store} is open (its lock is held): stop the app first"

      _ ->
        nil
    end
  end

  defp ledger(%{ledger: nil}, %{"erasures" => n}) when is_integer(n) and n > 0,
    do: "the cut was taken with #{n} erasure(s) in the ledger, and this app has no `ledger:`"

  defp ledger(%{ledger: nil}, _manifest), do: nil

  defp ledger(%{ledger: {adapter, opts}}, manifest) do
    expected = manifest["erasures"] || 0
    path = opts[:path]

    cond do
      (path && not File.exists?(path)) and expected > 0 ->
        "the erasure ledger #{path} is missing and had #{expected} entries at the cut: " <>
          "bring it back from its mirror first"

      true ->
        {:ok, pid} = adapter.start_link(opts)

        try do
          count = length(Datumo.Ledger.entries({adapter, pid}))

          if count < expected,
            do:
              "the erasure ledger has #{count} entries and had #{expected} at the cut: it's " <>
                "older than the backup. Bring it back from its mirror first"
        after
          if Process.alive?(pid), do: GenServer.stop(pid)
        end
    end
  end
end
