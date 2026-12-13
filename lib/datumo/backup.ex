defmodule Datumo.Backup do
  @moduledoc """
  A backup cut of a running app: the store, the vault and the app's own
  folders at one point, with a manifest to check it by. Run inside the
  app's node (the backup timer does it):

      bin/shop rpc 'Datumo.Backup.run(:shop, to: "/opt/shop/backup/cut")'

  Then a tool beside the app (restic) sends the folder off the machine and
  removes it.

  How:

    1. It holds the fence (`Datumo.Store.Fence`): new writes wait, writes in
       flight finish. FACT syncs each write to disk before it returns, so
       the files are then the store at one position.
    2. It copies the store without its indexes (FACT rebuilds them when it
       opens) or its lock, hard-linking the event records (written once,
       never changed; copied when the cut is on another disk); then the
       vault and the folders in `config :shop, Datumo.Backup, folders: […]`.
    3. It opens the fence (seconds, for a small app) and writes
       `manifest.json` (`verify/1` checks a cut against it).

  The cut holds no erasure ledger, on purpose: restoring a backup must never
  roll it back (`Datumo.Ledger.Mirror` keeps it off the machine). The
  manifest records how many erasures the ledger had at the cut, and
  `Datumo.Restore` refuses a ledger with fewer.

  The cut's layout:

      cut/
        manifest.json
        fact_db/      the store (.bootstrap, .ledger, events/, wal/…)
        vault/        when the app has one
        folders/<name>/
  """

  alias Datumo.Store.Fact, as: Store

  @skip ~w(indices lock lock.sock)

  @doc """
  Takes a cut into `to:` (a folder that mustn't exist yet). `{:ok,
  manifest}`, or `{:error, reason}`. Options: `wait:` how long writes in
  flight may take to finish (ms, 30 s), and the app's settings to override
  (`fact_path:`, `personal:`, `folders:`, `model:`).
  """
  def run(app, opts) do
    to = opts |> Keyword.fetch!(:to) |> Path.expand()
    settings = settings(app, opts)

    with :ok <- fresh(to),
         {:ok, recorded} <- recorded(settings.store),
         {:ok, :ok} <-
           Datumo.Store.Fence.hold(fn -> cut(settings, to) end, Keyword.get(opts, :wait, 30_000)) do
      manifest =
        to
        |> describe(settings)
        |> Map.merge(%{
          "format" => 1,
          "app" => to_string(app),
          "datumo" => to_string(Application.spec(:datumo, :vsn)),
          "taken_at" => DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601(),
          "recorded_path" => recorded,
          "erasures" => erasures(settings),
          "erasures_mirrored" => mirrored(settings)
        })

      File.write!(Path.join(to, "manifest.json"), Jason.encode_to_iodata!(manifest, pretty: true))
      {:ok, manifest}
    else
      {:error, :busy} ->
        File.rm_rf(to)
        {:error, :busy}

      {:error, _} = error ->
        error
    end
  end

  @doc """
  Checks a cut against its manifest: every event the store's ledger lists
  is there, and the store, the vault and each folder hold the same files
  with the same contents. `{:ok, manifest}` or `{:error, problems}`.
  Restored somewhere else by restic, a cut checks the same.
  """
  def verify(dir) do
    with {:ok, text} <- File.read(Path.join(dir, "manifest.json")),
         {:ok, manifest} <- Jason.decode(text) do
      now =
        describe(dir, {Map.keys(manifest["folders"] || %{}), manifest["vault"] != nil})

      problems =
        [
          if(now["events"]["missing"] > 0,
            do: "#{now["events"]["missing"]} event record(s) the store's ledger lists are missing"
          ),
          if(now["events"]["count"] != manifest["events"]["count"],
            do:
              "#{now["events"]["count"]} events, the manifest says #{manifest["events"]["count"]}"
          ),
          differs("the store", now["store"], manifest["store"]),
          differs("the vault", now["vault"], manifest["vault"])
        ] ++
          for {name, files} <- manifest["folders"] || %{},
              do: differs("the folder #{name}", now["folders"][name], files)

      case Enum.reject(problems, &is_nil/1) do
        [] -> {:ok, manifest}
        problems -> {:error, problems}
      end
    else
      _ -> {:error, ["no readable manifest.json in #{dir}"]}
    end
  end

  defp differs(_what, same, same), do: nil

  defp differs(what, now, was),
    do: "#{what} differs from the manifest: #{inspect(now)}, expected #{inspect(was)}"

  defp fresh(to) do
    if File.exists?(to),
      do: {:error, {:exists, to}},
      else: File.mkdir_p(to)
  end

  defp recorded(store) do
    with {:ok, recorded} <- Store.recorded_path(store) do
      if Datumo.Release.resolve(recorded) == store,
        do: {:ok, recorded},
        else: {:error, {:moved, recorded}}
    end
  end

  # Inside the fence: only copying.
  defp cut(settings, to) do
    copy_store(settings.store, Path.join(to, "fact_db"))
    if settings.vault, do: copy_tree(settings.vault, Path.join(to, "vault"))

    for {name, path} <- settings.folders,
        do: copy_tree(path, Path.join([to, "folders", name]))

    :ok
  end

  defp copy_store(from, to) do
    File.mkdir_p!(to)

    for name <- File.ls!(from), name not in @skip do
      source = Path.join(from, name)

      if name == "events",
        do: link_tree(source, Path.join(to, name)),
        else: File.cp_r!(source, Path.join(to, name))
    end
  end

  defp copy_tree(from, to) do
    File.mkdir_p!(Path.dirname(to))
    if File.dir?(from), do: File.cp_r!(from, to), else: File.mkdir_p!(to)
  end

  # Hard links where the disk allows them, copies where it doesn't.
  defp link_tree(from, to) do
    File.mkdir_p!(to)

    for name <- File.ls!(from) do
      source = Path.join(from, name)
      target = Path.join(to, name)

      cond do
        File.dir?(source) -> link_tree(source, target)
        File.ln(source, target) == :ok -> :ok
        true -> File.cp!(source, target)
      end
    end
  end

  @doc false
  # What a cut holds, computed from its files: the manifest's checks.
  def describe(dir, settings_or_names) do
    names =
      case settings_or_names do
        %{folders: folders, vault: vault} -> {Enum.map(folders, &elem(&1, 0)), vault != nil}
        {names, vault?} -> {names, vault?}
      end

    {folders, vault?} = names
    store = Path.join(dir, "fact_db")

    %{
      "events" => events(store),
      "store" => tree(store),
      "vault" => if(vault?, do: tree(Path.join(dir, "vault"))),
      "folders" => Map.new(folders, &{&1, tree(Path.join([dir, "folders", &1]))})
    }
  end

  # The number of events and whether each one the ledger lists is there.
  defp events(store) do
    ids = ledger_ids(store)
    missing = Enum.count(ids, &(not File.exists?(record_path(store, &1))))
    %{"count" => length(ids), "missing" => missing}
  end

  defp ledger_ids(store) do
    case File.read(Path.join(store, ".ledger")) do
      {:ok, text} -> String.split(text, "\n", trim: true)
      {:error, _} -> []
    end
  end

  # FACT's standard storage: events/<first two characters>/<id> (v2) or
  # events/<id> (v1).
  defp record_path(store, id) do
    bucketed = Path.join([store, "events", String.slice(id, 0, 2), id])
    if File.exists?(bucketed), do: bucketed, else: Path.join([store, "events", id])
  end

  @doc false
  # The files under `dir` and one digest of their paths and contents.
  def tree(dir) do
    files =
      if File.dir?(dir),
        do:
          dir
          |> Path.join("**")
          |> Path.wildcard(match_dot: true)
          |> Enum.filter(&File.regular?/1),
        else: []

    digest =
      files
      |> Enum.map(&Path.relative_to(&1, dir))
      |> Enum.sort()
      |> Enum.reduce(:crypto.hash_init(:sha256), fn rel, acc ->
        file = :crypto.hash(:sha256, File.read!(Path.join(dir, rel)))
        :crypto.hash_update(acc, [rel, 0, file])
      end)
      |> :crypto.hash_final()
      |> Base.encode16(case: :lower)

    %{"files" => length(files), "sha256" => digest}
  end

  # The erasure ledger's entries at the cut, `nil` without one.
  defp erasures(%{model: model}) do
    case model && :persistent_term.get({Datumo.Store.Personal, model}, nil) do
      %{ledger: ledger} when ledger != nil -> length(Datumo.Ledger.entries(ledger))
      _ -> nil
    end
  end

  # How many of them its mirror holds (`Datumo.Ledger.Mirror`), `nil`
  # without one.
  defp mirrored(%{model: model}) do
    case model && :persistent_term.get({Datumo.Store.Personal, model}, nil) do
      %{ledger: {Datumo.Ledger.Mirror, pid}} -> Datumo.Ledger.Mirror.status(pid).mirrored
      _ -> nil
    end
  end

  @doc false
  # Where the app keeps what a backup copies, from its config and `opts`.
  def settings(app, opts) do
    load(app)
    store = Keyword.get(opts, :fact_path) || Application.get_env(app, :fact_path)
    personal = Keyword.get(opts, :personal, Application.get_env(app, :personal))
    config = Application.get_env(app, __MODULE__, [])
    folders = Keyword.get(opts, :folders, Keyword.get(config, :folders, []))

    model =
      Keyword.get_lazy(opts, :model, fn ->
        Datumo.Rules.config(app: app).model
      end)

    %{
      store: store && Datumo.Release.resolve(store),
      vault: file_option(personal && personal[:vault]),
      ledger: personal && personal[:ledger],
      folders: Enum.map(folders, &{Path.basename(&1), Datumo.Release.resolve(&1)}),
      model: model
    }
  end

  defp file_option({_adapter, opts}) when is_list(opts),
    do: opts[:path] && Datumo.Release.resolve(opts[:path])

  defp file_option(_), do: nil

  defp load(app) do
    case Application.load(app) do
      :ok -> :ok
      {:error, {:already_loaded, ^app}} -> :ok
      {:error, reason} -> raise ArgumentError, "couldn't load #{inspect(app)}: #{inspect(reason)}"
    end
  end
end
