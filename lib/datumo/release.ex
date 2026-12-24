defmodule Datumo.Release do
  @moduledoc """
  What a deploy runs on the server, from the app's release, without Mix:

      bin/shop eval "Datumo.Release.setup(:shop)"
      bin/shop eval "Datumo.Release.preflight(:shop)"
      bin/shop eval 'Datumo.Release.freeze_check(:shop, against: "/opt/shop/state/events.lock.json")'
      bin/shop eval 'Datumo.Release.freeze(:shop, to: "/opt/shop/state/events.lock.json")'

  Each loads the app's configuration (`config/runtime.exs` included, as a
  release does) and raises with every problem it finds, so `eval` exits
  non-zero and the deploy, or systemd's `ExecStartPre`, stops there.

  What it reads of the app:

    * `:fact_path`: where the store is (`config :shop, fact_path: …`).
    * `:personal`: the personal layer's options, `[vault:, ledger:, secret:]`,
      when the model declares personal fields.
    * `config :shop, Datumo.Rules, model: Shop.Model`: the model.

  Each also takes them as options (`fact_path:`, `personal:`, `model:`).

  The Mix tasks `datumo.setup` and `datumo.freeze` do the same on a
  developer's machine.
  """

  alias Datumo.Store.Fact, as: Store

  # FACT's lock is a Unix socket in the store's folder; a socket's path is at
  # most 108 bytes on Linux and 104 on macOS.
  @socket_room 100

  @doc """
  Creates the store at the app's `:fact_path` unless it's there.
  `{:ok, :created}` or `{:ok, :exists}`. Refuses a relative path (a release
  runs from its own folder) and one not ending in `/fact_db`.
  """
  def setup(app, opts \\ []) do
    load(app)
    path = fact_path(app, opts)

    case path_problems(path) do
      [] -> :ok
      problems -> fail("setup", problems)
    end

    if File.exists?(Path.join(path, ".bootstrap")) do
      {:ok, :exists}
    else
      case Store.create(path) do
        :ok -> {:ok, :created}
        {:error, reason} -> fail("setup", ["FACT couldn't create #{path}: #{inspect(reason)}"])
      end
    end
  end

  @doc """
  Checks that the app can start safely, before it starts (systemd's
  `ExecStartPre`). `:ok`, or raises listing every problem:

    * the store's path: absolute, ending in `/fact_db`, short enough for
      FACT's lock socket;
    * the store exists, and FACT recorded it where the app opens it (a
      store copied or restored elsewhere still works at its old path);
    * when the model declares personal fields: the personal layer is
      configured, its secret is set and 32 bytes or more, the ledger is
      outside the folder the store and vault live in (so backups don't
      carry it), and there is a ledger whenever the vault holds anything;
    * every capability the app uses (`Datumo.Capability.preflight/2`) has
      its config and the variables it needs; one configured off is printed,
      not refused.
  """
  def preflight(app, opts \\ []) do
    load(app)
    path = fact_path(app, opts)

    problems =
      case path_problems(path) do
        [] -> store_problems(path)
        problems -> problems
      end ++ personal_problems(app, opts, path) ++ capability_problems(app, opts)

    case problems do
      [] -> :ok
      problems -> fail("preflight", problems)
    end
  end

  @doc """
  Fails when the release's model changes an event frozen in the deployed
  lock (`against:`). `:ok` when nothing is frozen there yet.
  """
  def freeze_check(app, opts) do
    load(app)
    file = Keyword.fetch!(opts, :against)

    case Datumo.Freeze.read(file) do
      nil ->
        :ok

      lock ->
        case model(app, opts) |> Datumo.Freeze.contracts() |> Datumo.Freeze.breaches(lock) do
          [] -> :ok
          breaches -> fail("freeze check", Enum.map(breaches, &elem(&1, 1)))
        end
    end
  end

  @doc """
  Freezes the model's events in the deployed lock (`to:`), after the
  release started healthy. `{:ok, added}`, the event types frozen now. The
  lock is written whenever it changed, also when only the field types of
  events frozen before were recorded.
  """
  def freeze(app, opts) do
    load(app)
    file = Keyword.fetch!(opts, :to)
    lock = Datumo.Freeze.read(file) || %{}
    contracts = model(app, opts) |> Datumo.Freeze.contracts()

    case Datumo.Freeze.breaches(contracts, lock) do
      [] ->
        {frozen, added} = Datumo.Freeze.freeze(lock, contracts, Date.utc_today())
        # Written whenever it changed: an event frozen now, or the field
        # types of one frozen before types were recorded (0.7.91).
        if frozen != lock, do: Datumo.Freeze.write(file, frozen)
        {:ok, added}

      breaches ->
        fail("freeze", Enum.map(breaches, &elem(&1, 1)))
    end
  end

  @doc false
  # The problems with the store's path itself, before anything is opened.
  def path_problems(path) do
    [
      if(Path.type(path) != :absolute,
        do: "the store's path #{inspect(path)} isn't absolute: a release runs from its own folder"
      ),
      if(Path.basename(path) != "fact_db",
        do:
          "the store's path #{inspect(path)} doesn't end in /fact_db: FACT names a database " <>
            "after its folder, and the app opens it by that name"
      ),
      if(byte_size(Path.join(path, "lock.sock")) > @socket_room,
        do:
          "the store's path #{inspect(path)} is too long for FACT's lock socket " <>
            "(#{@socket_room} bytes with /lock.sock): use a shorter one, e.g. /opt/<app>/data/fact_db"
      )
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp store_problems(path) do
    case Store.recorded_path(path) do
      {:error, :no_store} ->
        ["there is no store at #{path}: run Datumo.Release.setup first"]

      {:ok, recorded} ->
        if resolve(recorded) == resolve(path),
          do: [],
          else: [
            "the store at #{path} was created at #{recorded}, and FACT works there, not " <>
              "where it's opened: put it back at #{recorded} (a symlink from #{path} is fine)"
          ]
    end
  end

  # The capabilities the app uses (Datumo.Capability): config and variables
  # present. One configured off is printed, not refused.
  defp capability_problems(app, opts) do
    module = Keyword.get(opts, :model) || Datumo.Rules.config(app: app).model

    if module do
      {errors, warnings} = Datumo.Capability.preflight(module, app)
      for w <- warnings, do: IO.puts(:stderr, "Datumo preflight: " <> w)
      errors
    else
      []
    end
  end

  defp personal_problems(app, opts, store_path) do
    model = model(app, opts)

    if Datumo.Model.personal(model) == %{} do
      []
    else
      case Keyword.get(opts, :personal, Application.get_env(app, :personal)) do
        nil ->
          ["the model declares personal fields: configure `config #{inspect(app)}, :personal`"]

        personal ->
          data = store_path |> resolve() |> Path.dirname()

          secret_problems(personal[:secret]) ++
            ledger_problems(personal[:ledger], personal[:vault], data)
      end
    end
  end

  defp secret_problems({:env, name}) do
    case System.get_env(name) do
      nil -> ["the vault's secret #{name} isn't set"]
      value -> secret_problems(value, name)
    end
  end

  defp secret_problems(nil), do: ["the personal layer has no `secret:`"]
  defp secret_problems(value), do: secret_problems(value, "secret")

  defp secret_problems(value, _name) when is_binary(value) and byte_size(value) >= 32, do: []

  defp secret_problems(_value, name),
    do: ["the vault's #{name} is shorter than 32 bytes"]

  defp ledger_problems(ledger, vault, data) do
    ledger_path = file_option(ledger)
    vault_path = file_option(vault)

    cond do
      ledger == nil and vault_path != nil and not empty_dir?(vault_path) ->
        [
          "the vault at #{vault_path} holds values but there is no `ledger:`: a restored " <>
            "backup would bring back what was erased"
        ]

      ledger_path != nil and inside?(resolve(ledger_path), data) ->
        [
          "the ledger #{ledger_path} is inside #{data}, with the store: backups would " <>
            "carry it, and a restore would roll it back. Keep it outside, e.g. /opt/<app>/ledger/"
        ]

      true ->
        []
    end
  end

  # A mirrored ledger's file is its local one (`Datumo.Ledger.Mirror`).
  defp file_option({Datumo.Ledger.Mirror, opts}) when is_list(opts), do: file_option(opts[:local])
  defp file_option({_adapter, opts}) when is_list(opts), do: opts[:path]
  defp file_option(_), do: nil

  defp empty_dir?(path), do: not File.dir?(path) or File.ls!(path) == []

  defp inside?(path, dir), do: path == dir or String.starts_with?(path, dir <> "/")

  @doc false
  # The path with every symlink in it followed, as FACT's recorded one is.
  def resolve(path) do
    path
    |> Path.expand()
    |> Path.split()
    |> Enum.reduce("/", fn part, acc ->
      next = Path.join(acc, part)

      case File.read_link(next) do
        {:ok, target} -> target |> Path.expand(acc) |> resolve()
        {:error, _} -> next
      end
    end)
  end

  defp fact_path(app, opts) do
    Keyword.get(opts, :fact_path) || Application.get_env(app, :fact_path) ||
      fail("setup", ["no `:fact_path` in `config #{inspect(app)}`"])
  end

  defp model(app, opts) do
    module =
      Keyword.get(opts, :model) || Datumo.Rules.config(app: app).model ||
        fail("release", [
          "no model: set `model:` in `config #{inspect(app)}, Datumo.Rules`"
        ])

    Code.ensure_loaded!(module)
    module.__datumo_model__()
  end

  defp load(app) do
    case Application.load(app) do
      :ok -> :ok
      {:error, {:already_loaded, ^app}} -> :ok
      {:error, reason} -> fail("release", ["couldn't load #{inspect(app)}: #{inspect(reason)}"])
    end
  end

  defp fail(step, problems) do
    raise RuntimeError,
          "Datumo #{step} failed:\n" <> Enum.map_join(problems, "\n", &("  * " <> &1))
  end
end
