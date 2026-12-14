defmodule Datumo.Drill do
  @moduledoc """
  The restore drill: proves a backup cut (`Datumo.Backup`) brings the app
  back, on a throwaway machine (the deploy recipe's `drill.yml` runs it
  weekly on a GitHub runner, after restic restores the latest snapshot):

      bin/shop eval 'Datumo.Drill.run(:shop, from: "/opt/shop/backup/cut")'

  It checks the cut against its manifest (`Datumo.Backup.verify/1`), puts
  the store at the path FACT recorded (and, when the app's `:fact_path` is
  another one, a symlink there to it, as on the server), opens it, waits
  for the indexes to hold every event and compares the count with the
  manifest's. It refuses a place that already holds a store: a drill never
  replaces data.

  The erasure ledger and the vault's secret aren't in a cut, so the drill
  doesn't start the app for a model with personal fields (the workflow
  starts the others and waits for `/up`).

  `{:ok, %{events: n, taken_at: iso8601}}` or `{:error, problems}`.
  """

  alias Datumo.Backup

  def run(app, opts) do
    from = opts |> Keyword.fetch!(:from) |> Path.expand()
    Backup.settings(app, opts)
    path = Keyword.get(opts, :fact_path) || Application.get_env(app, :fact_path)
    cut = Path.join(from, "fact_db")

    with {:ok, manifest} <- Backup.verify(from),
         {:ok, recorded} <- place(path && Path.expand(path), cut),
         {:ok, count} <- count(recorded) do
      expected = manifest["events"]["count"]

      if count == expected,
        do: {:ok, %{events: count, taken_at: manifest["taken_at"]}},
        else:
          {:error, ["the restored store holds #{count} events, the manifest says #{expected}"]}
    else
      {:error, problems} when is_list(problems) -> {:error, problems}
      {:error, problem} -> {:error, [problem]}
    end
  end

  @doc "As `run/2`, for `bin/app eval`: prints the outcome, halts non-zero on failure."
  def run!(app, opts) do
    case run(app, opts) do
      {:ok, %{events: n, taken_at: at}} ->
        IO.puts("drill: ok, #{n} events (cut taken #{at})")

      {:error, problems} ->
        IO.puts(:stderr, "drill failed:\n" <> Enum.map_join(problems, "\n", &"  * #{&1}"))
        System.halt(1)
    end
  end

  defp place(nil, _cut), do: {:error, "the app has no `:fact_path`"}

  # The store goes where FACT recorded it; when the app's path is another
  # one (a symlink on the server, e.g. NAMU's data/fact_db -> fase_c/fact_db),
  # the same symlink is made here.
  defp place(path, cut) do
    case Datumo.Store.Fact.recorded_path(cut) do
      {:ok, recorded} ->
        taken = Enum.find([path, recorded], &match?({:ok, _}, File.lstat(&1)))

        if taken do
          {:error, "#{taken} already exists: the drill runs on a machine without the app's data"}
        else
          File.mkdir_p!(Path.dirname(recorded))
          File.cp_r!(cut, recorded)

          if path != recorded do
            File.mkdir_p!(Path.dirname(path))
            File.ln_s!(recorded, path)
          end

          {:ok, recorded}
        end

      {:error, :no_store} ->
        {:error, "the cut has no store"}
    end
  end

  # The ledger's count includes the genesis event, as the manifest's does.
  defp count(store) do
    {:ok, _} = Application.ensure_all_started(:fact)
    {:ok, db} = Fact.open(store)

    try do
      case Datumo.Store.Fact.await_indexes(db, 120_000) do
        :ok -> {:ok, db |> Fact.read(:all, eager: false, result: :record_id) |> Enum.count()}
        {:error, :index_timeout} -> {:error, "the indexes didn't catch up within 120 s"}
      end
    after
      Fact.close(db)
    end
  end
end
