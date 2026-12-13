defmodule Mix.Tasks.Datumo.Store.Copy do
  @shortdoc "Copies the app's FACT store into a new one (once: adopting personal values)"
  @moduledoc """
  Copies every event of a FACT store into a new one, in order, and checks
  the copy event by event (`Datumo.Store.Copy`). Run it with the app
  stopped, then point the app at the new store.

      mix datumo.store.copy --from data/fact_db --to data/fact_db_2

  Once per event type, to move the personal values its old records hold in
  the clear into the vault (the app declared them `personal:` after they
  were deployed):

      mix datumo.store.copy --from data/fact_db --to data/fact_db_2 --adopt-personal \\
        --vault data/vault --ledger data/ledger/erasures.jsonl --secret-env APP_VAULT_SECRET

  Then it records `personal_adopted "Type", on: <today>, fields: [...]` in `model.ex`, so
  `mix datumo.freeze --check` takes the change.

  Options:

    * `--from PATH`, `--to PATH`: the FACT databases (`--to` mustn't exist:
      the task creates it).
    * `--adopt-personal`: move values in the clear into the vault.
    * `--vault PATH`, `--ledger PATH`, `--secret-env NAME`: the app's
      `Datumo.Vault.Files`, `Datumo.Ledger.Files` and the variable that holds
      its secret, as the app starts them; needed when the model declares
      personal fields.
    * `--log PATH`: the report (default `<to>.copy.json`). It holds no
      personal data: keep it as the copy's evidence.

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

    {:ok, from_db} = Fact.open(from)
    Mix.Task.run("fact.create", ["--path", to, "--name", Path.basename(to), "--quiet"])
    {:ok, to_db} = Fact.open(to)

    layer =
      if Datumo.Model.personal(ctx.model) != %{} do
        secret =
          (opts[:secret_env] || Mix.raise("the model declares personal fields: --secret-env NAME"))
          |> System.get_env()
          |> Kernel.||(Mix.raise("#{opts[:secret_env]} isn't set"))

        {:ok, _} =
          Datumo.Store.Personal.start_link(
            model: module,
            inner: to_db,
            vault:
              {Datumo.Vault.Files,
               path: opts[:vault] || Mix.raise("the model declares personal fields: --vault PATH")},
            ledger: opts[:ledger] && {Datumo.Ledger.Files, path: opts[:ledger]},
            secret: secret
          )

        {Datumo.Store.Personal, module}
      end

    case Datumo.Store.Copy.run(from_db, to_db,
           model: module,
           personal: layer,
           adopt: opts[:adopt_personal] || false
         ) do
      {:ok, report} ->
        log = opts[:log] || to <> ".copy.json"

        report =
          Map.merge(report, %{
            "from" => from,
            "to" => to,
            "on" => Date.to_iso8601(Date.utc_today())
          })

        File.write!(log, Jason.encode!(report, pretty: true) <> "\n")
        adopted = record_adoption(ctx, report["adopted"])

        Mix.shell().info("""
        Copied #{report["copied"]} events into #{to}, checked one by one. Report: #{log}
        #{if adopted != [], do: "Adopted (recorded in #{ctx.model_file}): #{Enum.join(adopted, ", ")}\n", else: ""}#{for f <- report["forgotten_unheld"], do: "Forgotten, held by nobody: #{f["type"]}.#{f["field"]} in #{f["events"]} event(s)\n"}
        Next: start the app on #{to}, check it, switch; destroy #{from} and its backups after the window you stated.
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
