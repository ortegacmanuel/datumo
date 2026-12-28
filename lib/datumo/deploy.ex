defmodule Datumo.Deploy do
  @moduledoc """
  The deploy recipe's files, rendered from Datumo's templates
  (`priv/templates/deploy`): what `mix datumo.gen.deploy` writes into the
  app and what `mix datumo.deploy.setup` installs on the server.

  Every file carries a stamp with the Datumo version that wrote it, so a
  newer Datumo can tell what changed (`mix datumo.gen.deploy --check`).
  """

  @otp "27.3.4.19"
  @elixir "1.18.1"
  @memory "1G"

  @doc """
  The assigns for an app: `app` (atom or string) and, optionally, `domain:`,
  `proxy:`, `ci_key:`, `personal:` (does its model declare personal
  fields), `assets:` (does it have `mix assets.deploy`).
  """
  def assigns(app, opts \\ []) do
    app = to_string(app)

    %{
      app: app,
      base: "/opt/#{app}",
      stamp: stamp(),
      domain: Keyword.get(opts, :domain, ""),
      proxy: Keyword.get(opts, :proxy, "auto"),
      ci_key: Keyword.get(opts, :ci_key, ""),
      personal: Keyword.get(opts, :personal, false),
      assets: Keyword.get(opts, :assets, true),
      vault_secret_var: String.upcase(app) <> "_VAULT_SECRET",
      env: Keyword.get(opts, :env, []),
      drill: Keyword.get(opts, :drill, []),
      memory: Keyword.get(opts, :memory, @memory),
      otp: @otp,
      elixir: @elixir
    }
  end

  @doc """
  The variables `/opt/<app>/.env` needs beyond the ones the setup always
  writes, each `%{name:, kind:, for:}`: the erasure ledger's mirror (when
  the model has personal fields), each capability's `env:` (those the app
  uses) and each pack's `env:` (the app's name in front: `SHOP_TOKEN_SECRET`).
  Kinds as in `Datumo.Capability`: `:secret`, `:generated_secret`,
  `:placeholder`, `{:default, value}`. The setup adds the missing ones to an
  existing `.env` too.
  """
  def env(model, app) when is_atom(model) do
    data = model.__datumo_model__()

    ledger =
      if Datumo.Model.personal(data) != %{} do
        for name <-
              ~w(LEDGER_ENDPOINT LEDGER_BUCKET LEDGER_REGION LEDGER_ACCESS_KEY_ID LEDGER_SECRET_ACCESS_KEY),
            do: %{
              name: name,
              kind: :placeholder,
              for: "the erasure ledger's copy off the server (optional)"
            }
      else
        []
      end

    capabilities =
      for {capability, _who} <- Enum.sort(Datumo.Capability.used(model)),
          Datumo.Capability.capability?(capability),
          spec = Datumo.Capability.spec(capability),
          {name, kind} <- spec.env,
          do: %{name: to_string(name), kind: kind, for: spec.name}

    packs =
      for %Datumo.Pack.Use{module: pack, version: version, retired: nil} = use <- data.packs,
          {name, kind} <- Datumo.Pack.env(pack, version),
          do: %{
            name: String.upcase(to_string(app)) <> "_" <> to_string(name),
            kind: kind,
            for: "pack #{use.name}"
          }

    entries = Enum.uniq_by(ledger ++ capabilities ++ packs, & &1.name)

    for %{name: name} <- entries, not Regex.match?(~r/^[A-Z_][A-Z0-9_]*$/, name) do
      raise ArgumentError, "#{inspect(name)} isn't a variable name (A-Z, 0-9, _)"
    end

    entries
  end

  @doc """
  The variables the weekly restore drill sets when it starts the app: each
  used capability's `drill:` (mail off), and a throwaway value for each
  generated secret. `{name, value}`, a value `:random` for a new secret.
  """
  def drill_env(model, env) when is_atom(model) do
    drill =
      for {capability, _who} <- Enum.sort(Datumo.Capability.used(model)),
          Datumo.Capability.capability?(capability),
          {name, value} <- Datumo.Capability.spec(capability).drill,
          do: {to_string(name), to_string(value)}

    secrets = for %{name: name, kind: :generated_secret} <- env, do: {name, :random}
    Enum.uniq_by(drill ++ secrets, &elem(&1, 0))
  end

  @doc false
  # The setup's lines that add each variable to .env when it isn't there.
  def env_script(env) do
    Enum.map_join(env, "", fn %{name: name, kind: kind, for: for} ->
      case kind do
        :generated_secret ->
          "add_secret #{name} #{sq(for)}\n"

        {:default, value} ->
          "add_env #{name} #{sq(name <> "=" <> quote_value(to_string(value)))} #{sq(for)}\n"

        _ ->
          "add_env #{name} #{sq("#" <> name <> "=")} " <>
            sq(for <> ": fill in and uncomment (quote a value with spaces: \"…\")") <>
            "\nunset_env #{name}\n"
      end
    end)
  end

  @doc false
  def drill_exports(drill) do
    Enum.map_join(drill, "", fn
      {name, :random} -> "          export #{name}=$(openssl rand -base64 48 | tr -d '\\n')\n"
      {name, value} -> "          export #{name}=#{sq(value)}\n"
    end)
  end

  # .env is read by systemd and by the shell (`. .env`): a value with
  # spaces or shell characters goes in double quotes.
  defp quote_value(value) do
    if Regex.match?(~r/^[A-Za-z0-9_.,:\/@+=-]*$/, value),
      do: value,
      else: ~s(") <> String.replace(value, ~r/(["\\$`])/, "\\\\\\1") <> ~s(")
  end

  defp sq(text), do: "'" <> String.replace(text, "'", "'\\''") <> "'"

  @doc "The stamp on every generated file."
  def stamp, do: "Generated by Datumo #{Application.spec(:datumo, :vsn)} (mix datumo.gen.deploy)."

  @doc "The files the app's repo gets, `{path, content}`."
  def repo_files(a) do
    a = Map.put(a, :drill_exports, drill_exports(a.drill))

    [
      {"rel/env.sh.eex", render("repo/env.sh.eex", a)},
      {".github/workflows/deploy.yml", render("repo/deploy.yml.eex", a)},
      {".github/workflows/drill.yml", render("repo/drill.yml.eex", a)},
      {"deploy/README.md", render("repo/README.md.eex", a)}
    ] ++
      if(a.assets,
        do: [{"deploy/fetch_assets.sh", render("repo/fetch_assets.sh.eex", a)}],
        else: []
      )
  end

  @doc "The script `mix datumo.deploy.setup` runs on the server, as root."
  def setup_script(a) do
    files = %{
      activate: render("server/activate.sh.eex", a),
      backup: render("server/backup.sh.eex", a),
      service: render("server/app.service.eex", a),
      backup_service: render("server/backup.service.eex", a),
      backup_timer: render("server/backup.timer.eex", a),
      sudoers: render("server/sudoers.eex", a),
      nginx: render("server/nginx.conf.eex", a),
      caddy: render("server/caddy.eex", a)
    }

    for {name, content} <- files, String.contains?(content, "DATUMO_EOF") do
      raise ArgumentError, "the #{name} template contains the heredoc delimiter"
    end

    a
    |> Map.put(:files, files)
    |> Map.put(:env_script, env_script(a.env))
    |> then(&render("server/setup.sh.eex", &1))
  end

  @doc """
  The `config/runtime.exs` block for the personal layer in production: the
  vault and ledger paths the setup writes into `.env`, and the ledger's
  mirror when `LEDGER_BUCKET` is set.
  """
  def personal_runtime(a) do
    """
      # The personal data, out of the events (Datumo.Store.Personal); the paths
      # and the secret are in #{a.base}/.env (mix datumo.deploy.setup). With
      # LEDGER_BUCKET set, the erasure ledger is mirrored off the server
      # (Datumo.Ledger.Mirror). Written by mix datumo.gen.deploy.
      ledger =
        {Datumo.Ledger.Files,
         path: System.get_env("LEDGER_PATH") || "#{a.base}/ledger/erasures.jsonl"}

      config :#{a.app}, :personal,
        vault: {Datumo.Vault.Files, path: System.get_env("VAULT_PATH") || "#{a.base}/data/vault"},
        ledger:
          (if System.get_env("LEDGER_BUCKET") do
             {Datumo.Ledger.Mirror,
              local: ledger,
              remote: [
                endpoint: System.fetch_env!("LEDGER_ENDPOINT"),
                bucket: System.fetch_env!("LEDGER_BUCKET"),
                key: "#{a.app}/erasures.jsonl",
                region: System.get_env("LEDGER_REGION", "us-east-1"),
                access_key_id: {:env, "LEDGER_ACCESS_KEY_ID"},
                secret_access_key: {:env, "LEDGER_SECRET_ACCESS_KEY"}
              ]}
           else
             ledger
           end),
        secret: {:env, "#{a.vault_secret_var}"}
    """
  end

  defp render(name, a) do
    :datumo
    |> Application.app_dir("priv/templates/deploy/#{name}")
    |> EEx.eval_file(assigns: Map.to_list(a))
    |> ensure_newline()
  end

  defp ensure_newline(text), do: if(String.ends_with?(text, "\n"), do: text, else: text <> "\n")
end
