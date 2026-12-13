defmodule Mix.Tasks.Datumo.Store.Copy do
  @shortdoc "Copies the app's FACT store into a new one (once: adopting personal values)"
  @moduledoc """
  Copies every event of a FACT store into a new one, in order, and checks
  the copy event by event (`Datumo.Store.Copy`). Run it with the app
  stopped, then point the app at the new store.

      mix datumo.store.copy --from data/fact_db --to data/copy/fact_db

  Once per event type, to move the personal values its old records hold in
  the clear into the vault (the app declared them `personal:` after they
  were deployed):

      mix datumo.store.copy --from data/fact_db --to data/copy/fact_db --adopt-personal \\
        --vault data/vault --ledger data/ledger/erasures.jsonl --secret-env APP_VAULT_SECRET

  Then it records `personal_adopted "Type", on: <today>, fields: [...]` in `model.ex`, so
  `mix datumo.freeze --check` takes the change.

  Options:

    * `--from PATH`, `--to PATH`: the FACT databases (`--to` mustn't exist:
      the task creates it). FACT names a database after its folder and the
      app opens it by that name, so `--to` ends in `--from`'s name
      (`--from data/fact_db --to data/copy/fact_db`; refused otherwise since
      0.7.47). FACT records `--to`'s absolute path in it: don't move or
      rename it afterwards, point the app at it (its `:fact_path`, or a
      symlink at the old path).
    * `--adopt-personal`: move values in the clear into the vault.
    * `--vault PATH`, `--ledger PATH`, `--secret-env NAME`: the app's
      `Datumo.Vault.Files`, `Datumo.Ledger.Files` and the variable that holds
      its secret, as the app starts them; needed when the model declares
      personal fields.
    * `--log PATH`: the report (default `<to>.copy.json`). It holds no
      personal data: keep it as the copy's evidence.

  With `--adopt-personal` it also records the deployed types that became
  personal and have no events in the store: nothing in the clear to move,
  but `mix datumo.freeze --check` asks for them too (since 0.7.47).

  Both databases are closed when it ends, so neither keeps its lock.

  Afterwards: check the app on the new store, switch, and destroy the old
  database (and its backups) after the window you stated.
  """
  use Mix.Task

  @switches [
    from: :string,
    to: :string,
    adopt_personal: :boolean,
    vault: :string,
    ledger: :string,
    secret_env: :string,
    log: :string
  ]

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: @switches)
    from = opts[:from] || Mix.raise("--from PATH is required")
    to = opts[:to] || Mix.raise("--to PATH is required")

    cond do
      not File.dir?(from) ->
        Mix.raise("#{from} isn't a FACT database")

      File.exists?(to) ->
        Mix.raise("#{to} exists: the copy goes into a new database")

      true ->
        :ok
    end

    Mix.Task.run("compile")
    Mix.Task.run("app.config")
    {:ok, _} = Application.ensure_all_started(:fact)
    ctx = Mix.DatumoGen.setup()
    module = ctx.config.model

    try do
      Datumo.Store.Copy.with_fact(from, to, fn from_db, to_db ->
        copy(opts, ctx, module, from, to, from_db, to_db)
      end)
    rescue
      e in ArgumentError -> Mix.raise(Exception.message(e))
    end
  end

  defp copy(opts, ctx, module, from, to, from_db, to_db) do
    layer =
      if Datumo.Model.personal(ctx.model) != %{} do
        secret =
          (opts[:secret_env] || Mix.raise("the model declares personal fields: --secret-env NAME"))
          |> System.get_env()
          |> Kernel.||(Mix.raise("#{opts[:secret_env]} isn't set"))

        {:ok, pid} =
          Datumo.Store.Personal.start_link(
            model: module,
            inner: to_db,
            vault:
              {Datumo.Vault.Files,
               path: opts[:vault] || Mix.raise("the model declares personal fields: --vault PATH")},
            ledger: opts[:ledger] && {Datumo.Ledger.Files, path: opts[:ledger]},
            secret: secret
          )

        {pid, {Datumo.Store.Personal, module}}
      end

    {pid, layer} = layer || {nil, nil}

    try do
      run_copy(opts, ctx, module, from, to, from_db, to_db, layer)
    after
      if pid, do: GenServer.stop(pid)
    end
  end

  defp run_copy(opts, ctx, module, from, to, from_db, to_db, layer) do
    case Datumo.Store.Copy.run(from_db, to_db,
           model: module,
           personal: layer,
           adopt: opts[:adopt_personal] || false
         ) do
      {:ok, report} ->
        log = opts[:log] || to <> ".copy.json"

        # Deployed types that became personal with no events here: nothing
        # to move, but the freeze check asks for their adoption too.
        without_events =
          if opts[:adopt_personal],
            do: Datumo.Freeze.contracts(ctx.model) |> Datumo.Freeze.unadopted(ctx.lock),
            else: []

        without_events = without_events -- report["adopted"]

        report =
          Map.merge(report, %{
            "from" => from,
            "to" => to,
            "on" => Date.to_iso8601(Date.utc_today()),
            "adopted_without_events" => without_events
          })

        File.write!(log, Jason.encode!(report, pretty: true) <> "\n")
        adopted = record_adoption(ctx, Enum.sort(report["adopted"] ++ without_events))

        Mix.shell().info("""
        Copied #{report["copied"]} events into #{to}, checked one by one. Report: #{log}
        #{if adopted != [], do: "Adopted (recorded in #{ctx.model_file}): #{Enum.join(adopted, ", ")}\n", else: ""}#{for f <- report["forgotten_unheld"], do: "Forgotten, held by nobody: #{f["type"]}.#{f["field"]} in #{f["events"]} event(s)\n"}
        Next: start the app on #{to} (point its fact_path, or a symlink, at it: FACT recorded this path, so don't move or rename it), check it, switch; destroy #{from} and its backups after the window you stated.
        """)

      {:error, {:personal_in_the_clear, types}} ->
        Mix.raise(
          "#{Enum.join(types, ", ")}: old records hold personal values in the clear; " <>
            "copy with --adopt-personal to move them into the vault"
        )

      {:error, {:tags_unknown, types}} ->
        Mix.raise(
          "#{Enum.join(types, ", ")}: the model doesn't say its tags, so the copy would drop them all; " <>
            "give its `retired` line `tags:` (`[]` for none)"
        )

      {:error, reason} ->
        Mix.raise("the copy failed (#{to} may hold part of it: delete it): #{inspect(reason)}")
    end
  end

  defp record_adoption(_ctx, []), do: []

  defp record_adoption(ctx, types) do
    known = MapSet.new(ctx.model.personal_adopted, & &1.type)
    new = Enum.reject(types, &MapSet.member?(known, &1))
    today = inspect(Date.utc_today())
    personal = Datumo.Model.personal(ctx.model)

    lines =
      for t <- new do
        fields = personal |> Map.get(t, []) |> Keyword.keys() |> Enum.sort()
        "personal_adopted #{inspect(t)}, on: #{today}, fields: #{inspect(fields)}"
      end

    case Datumo.Gen.Edit.add_model_lines(File.read!(ctx.model_file), lines, ctx.lwp) do
      {:ok, source} -> File.write!(ctx.model_file, source)
      {:error, message} -> Mix.raise("copied, but #{ctx.model_file} not updated: #{message}")
    end

    new
  end
end
