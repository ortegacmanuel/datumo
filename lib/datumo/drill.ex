defmodule Datumo.Drill do
  @moduledoc """
  The restore drill: proves a backup cut (`Datumo.Backup`) brings the app
  back, on a throwaway machine (the deploy recipe's `drill.yml` runs it
  weekly on a GitHub runner, after restic restores the latest snapshot):

      bin/shop eval 'Datumo.Drill.run(:shop, from: "/opt/shop/backup/cut")'

  It checks the cut against its manifest (`Datumo.Backup.verify/1`), puts
  the store where the app keeps it (FACT works at the path it recorded, so
  the drill machine uses the server's paths), opens it with FACT, waits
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
    settings = Backup.settings(app, opts)
    cut = Path.join(from, "fact_db")

    with {:ok, manifest} <- Backup.verify(from),
         :ok <- place(settings.store, cut),
         :ok <- copy(cut, settings.store),
         {:ok, count} <- count(settings.store) do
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

  defp place(store, cut) do
    cond do
      File.exists?(store) ->
        {:error, "#{store} already exists: the drill runs on a machine without the app's data"}

      true ->
        case Datumo.Store.Fact.recorded_path(cut) do
          {:ok, recorded} ->
            if Datumo.Release.resolve(recorded) == store,
              do: :ok,
              else:
                {:error,
                 "the cut's store was created at #{recorded}, and the app keeps it at #{store}: " <>
                   "run the drill with the server's paths"}

          {:error, :no_store} ->
            {:error, "the cut has no store"}
        end
    end
  end

  defp copy(cut, store) do
    File.mkdir_p!(Path.dirname(store))
    File.cp_r!(cut, store)
    :ok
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
