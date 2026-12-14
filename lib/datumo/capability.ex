defmodule Datumo.Capability do
  @moduledoc """
  What an app's code reaches outside the app with: sending mail, storing
  files, sending an SMS, calling an LLM (since 0.7.57). One implementation is
  an **adapter** (Lettermint, Resend…). A capability has no events and no
  slices, is set per environment, and is never copied into the app: that's
  what tells it from a pack, which brings domain (chapters and slices).

  ## Nothing about it goes in the model

  `model.ex` says how the domain works. Which outside systems the code uses,
  and how, is configuration. Datumo works out what an app needs from:

    * the **packs** it uses: each model version lists what it `requires:`;
    * the **code**: every call to a capability module in the app's modules
      and in the model's deciders, views and processors (read from each
      module's imports table, which stays in release builds).

  `used/1` returns both. Calling a capability through `apply/3` or a
  variable module escapes the scan: call it directly, or have the pack list
  it in `requires:`.

  The binding is the app's config, per environment, under the capability's
  module, with every secret as `{:env, "NAME"}`, read when it's used:

      # config/runtime.exs
      config :my_app, Datumo.Mail,
        adapter: {:env, "MAIL_ADAPTER"},
        api_key: {:env, "MAIL_API_KEY"},
        from: {:env, "MAIL_FROM"}

  ## Writing a capability

      defmodule Acme.Pdf do
        use Datumo.Capability,
          name: "acme.pdf",
          contract: 1,
          config: [renderer: :module, api_key: :secret, timeout: {:integer, 15_000}],
          env: [PDF_API_KEY: :secret],
          dev: [renderer: Acme.Pdf.Local],
          test: [renderer: Acme.Pdf.Test],
          prod: [renderer: Acme.Pdf.Cloud, api_key: {:env, "PDF_API_KEY"}],
          drill: []

        def render(html), do: ...   # reads Datumo.Capability.config(__MODULE__)
      end

    * `name:` `<owner>.<capability>`; `datumo.*` is the Datumo team's.
    * `contract:` an integer: the module's API and config keys. A pack
      requiring it names the contract it was written for.
    * `config:` the keys and their types: `:module`, `:atom`, `:string`,
      `:integer`, `:boolean`, `:list`, `:secret` (a string, usually
      `{:env, …}`), `{:adapter, short: [name: Module]}` (a module, or a short
      name from the list: `"lettermint"`, or `"none"` for off); `{type, default}` makes
      a key optional. Keys not listed pass through (an adapter's own).
    * `env:` the variables the deploy recipe writes in `/opt/<app>/.env`:
      `:secret` (the operator fills it), `:generated_secret` (setup makes
      one), `:placeholder`, `{:default, value}`.
    * `dev:`, `test:`, `prod:` what `mix datumo.capability.install` writes
      for each environment (`prod:` in `config/runtime.exs`); `drill:` the
      variables the weekly restore drill sets (mail: off).
    * `also:` other apps' config the installer writes, per file (`config:`,
      `dev:`, `test:`, `runtime:`), for the libraries the capability sits on:
      `also: [config: [swoosh: [api_client: Swoosh.ApiClient.Req]]]`. A key
      the file already sets is left alone.

  Optional callbacks, each given the resolved config:

    * `enabled?/1`: `false` when configured off. Required keys aren't asked
      for then, and preflight only warns.
    * `preflight/1`: `[{:error | :warning, message}]`, no network. An error
      refuses the start.
    * `live?/1`: gates `/up`. Only for local state the app can't serve
      without; an outside service never gates (an outage would roll back a
      good deploy).
    * `status/1`: a map shown by `Datumo.Health.status/1`, never gating.
    * `checks/2`: `[{name, :ok | {:skip, why} | {:error, why}}]`, may touch
      the network: `check/1` runs them for an operator.
    * `children/1`: child specs `Datumo.App` starts.
    * `backup_paths/1`, `instructions/1`: files the backup includes; lines
      printed after the server's setup (DNS records to add…).

  Every capability ships a test adapter (or a test mode) and test helpers.
  """

  defmodule Spec do
    @moduledoc "A capability's declaration (`use Datumo.Capability`)."
    defstruct module: nil,
              name: nil,
              contract: 1,
              config: [],
              env: [],
              dev: [],
              test: [],
              prod: [],
              drill: [],
              also: []

    @type t :: %__MODULE__{}
  end

  @type config :: keyword()
  @type check :: {String.t(), :ok | {:skip, String.t()} | {:error, String.t()}}

  @callback enabled?(config) :: boolean()
  @callback preflight(config) :: [{:error | :warning, String.t()}]
  @callback live?(config) :: boolean()
  @callback status(config) :: map()
  @callback checks(config, keyword()) :: [check]
  @callback children(config) :: [Supervisor.child_spec() | {module(), term()} | module()]
  @callback backup_paths(config) :: [Path.t()]
  @callback instructions(config) :: [String.t()]

  @optional_callbacks enabled?: 1,
                      preflight: 1,
                      live?: 1,
                      status: 1,
                      checks: 2,
                      children: 1,
                      backup_paths: 1,
                      instructions: 1

  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      @behaviour Datumo.Capability
      @datumo_capability_opts opts

      @doc false
      def __datumo_capability__,
        do: %Datumo.Capability.Spec{
          module: __MODULE__,
          name: Keyword.fetch!(@datumo_capability_opts, :name),
          contract: Keyword.get(@datumo_capability_opts, :contract, 1),
          config: Keyword.get(@datumo_capability_opts, :config, []),
          env: Keyword.get(@datumo_capability_opts, :env, []),
          dev: Keyword.get(@datumo_capability_opts, :dev, []),
          test: Keyword.get(@datumo_capability_opts, :test, []),
          prod: Keyword.get(@datumo_capability_opts, :prod, []),
          drill: Keyword.get(@datumo_capability_opts, :drill, []),
          also: Keyword.get(@datumo_capability_opts, :also, [])
        }
    end
  end

  @doc "Whether `module` is a capability (`use Datumo.Capability`)."
  def capability?(module) when is_atom(module),
    do: Code.ensure_loaded?(module) and function_exported?(module, :__datumo_capability__, 0)

  def capability?(_), do: false

  @doc "A capability's spec."
  def spec(module), do: module.__datumo_capability__()

  ## The app

  @doc """
  Makes `model`'s app the one `config/1` reads (`Datumo.App`,
  `Datumo.Verify` and `Datumo.Model.Test` call it, as they register packs).
  """
  def register(model) when is_atom(model) do
    case Application.get_application(model) do
      nil -> :ok
      app -> put_app(app)
    end
  end

  @doc false
  def put_app(app) do
    if :persistent_term.get({__MODULE__, :app}, nil) != app,
      do: :persistent_term.put({__MODULE__, :app}, app)

    :ok
  end

  @doc "The app whose config capabilities read (`register/1`)."
  def app do
    :persistent_term.get({__MODULE__, :app}, nil) ||
      raise ArgumentError, "no app registered for capabilities (Datumo.App registers it)"
  end

  ## Config

  @doc """
  The app's config for `capability`, resolved: `{:env, NAME}` read now (an
  empty variable is `nil`), short adapter names turned into modules (`"none"`
  into `:none`), defaults filled. `nil` when the app has no config for it.
  """
  def config(capability, app \\ app()) do
    case Application.get_env(app, capability) do
      nil -> nil
      raw -> resolve(spec(capability), raw)
    end
  end

  @doc "Whether the app has config for `capability` in this environment."
  def configured?(capability, app \\ app()), do: Application.get_env(app, capability) != nil

  @doc "Whether `capability` is configured and on (its `enabled?/1`)."
  def enabled?(capability, app \\ app()) do
    case config(capability, app) do
      nil -> false
      config -> on?(capability, config)
    end
  end

  defp on?(capability, config) do
    not function_exported?(capability, :enabled?, 1) or capability.enabled?(config)
  end

  @doc false
  def resolve(%Spec{config: schema}, raw) do
    resolved =
      Enum.map(raw, fn {key, value} ->
        value = env_value(value)

        case Keyword.get(schema, key) do
          nil -> {key, value}
          type -> {key, cast(base(type), value)}
        end
      end)

    defaults =
      for {key, {_type, default}} <- schema,
          not Keyword.has_key?(resolved, key),
          do: {key, default}

    resolved ++ defaults
  end

  defp env_value({:env, name}) do
    case System.get_env(name) do
      nil -> nil
      "" -> nil
      value -> value
    end
  end

  defp env_value(value), do: value

  defp base({:adapter, _} = type), do: type
  defp base({type, _default}), do: type
  defp base(type), do: type

  defp cast({:adapter, opts}, value) when is_binary(value) do
    case String.downcase(value) do
      "none" -> :none
      name -> opts |> Keyword.get(:short, []) |> Keyword.get(String.to_atom(name), value)
    end
  end

  defp cast(:integer, value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} -> n
      _ -> value
    end
  end

  defp cast(:boolean, value) when value in ["true", "false"], do: value == "true"
  defp cast(_type, value), do: value

  @doc """
  What's wrong with `capability`'s config in `app`: required keys missing
  (the variable named when it comes from `{:env, …}`), values of the wrong
  type. Required keys aren't asked for when the capability is off.
  """
  def config_problems(capability, app \\ app()) do
    case Application.get_env(app, capability) do
      nil -> ["no `config #{inspect(app)}, #{inspect(capability)}`"]
      raw -> config_problems(capability, spec(capability), raw, resolve(spec(capability), raw))
    end
  end

  defp config_problems(capability, %Spec{config: schema}, raw, config) do
    on = on?(capability, config)

    Enum.flat_map(schema, fn {key, type} ->
      value = config[key]

      cond do
        value == nil and required?(type) and on ->
          case raw[key] do
            {:env, name} -> ["#{name} isn't set (#{inspect(capability)} `#{key}:`)"]
            _ -> ["#{inspect(capability)} `#{key}:` is required"]
          end

        value == nil ->
          []

        not type?(base(type), value) ->
          ["#{inspect(capability)} `#{key}:` is #{describe(base(type))}, not #{inspect(value)}"]

        true ->
          []
      end
    end)
  end

  defp required?({:adapter, _}), do: true
  defp required?({_type, _default}), do: false
  defp required?(_type), do: true

  defp type?({:adapter, _}, v), do: v == :none or (is_atom(v) and Code.ensure_loaded?(v))
  defp type?(:module, v), do: is_atom(v) and Code.ensure_loaded?(v)
  defp type?(:atom, v), do: is_atom(v)
  defp type?(:string, v), do: is_binary(v)
  defp type?(:secret, v), do: is_binary(v)
  defp type?(:integer, v), do: is_integer(v)
  defp type?(:boolean, v), do: is_boolean(v)
  defp type?(:list, v), do: is_list(v)
  defp type?(_type, _v), do: true

  defp describe({:adapter, _}), do: "an adapter module (or a short name, or \"none\")"
  defp describe(:module), do: "a module that exists"
  defp describe(type), do: "#{inspect(type)}"

  ## What the app uses

  @doc """
  The capabilities `model` (a module with `use Datumo.Model`) uses, each
  with who needs it: `%{Datumo.Mail => ["pack datumo.auth v2",
  "MyApp.Slices.Remind.Processor"]}`. From its packs' `requires:` and from
  the calls in its app's modules and its model's slice modules.
  """
  def used(model) when is_atom(model) do
    data = model.__datumo_model__()

    from_packs =
      for %Datumo.Pack.Use{module: pack, version: version, retired: nil} = use <- data.packs,
          {capability, _opts} <- Datumo.Pack.requires(pack, version),
          do: {capability, "pack #{use.name} v#{version}"}

    from_code =
      for module <- code_modules(model, data),
          capability <- calls(module),
          do: {capability, inspect(module)}

    (from_packs ++ from_code)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {capability, who} -> {capability, Enum.uniq(who)} end)
  end

  # At run time the code doesn't change: `/up` and the app's start read the
  # list once.
  defp cached_used(model) do
    key = {__MODULE__, :used, model}

    case :persistent_term.get(key, nil) do
      nil ->
        used = used(model)
        :persistent_term.put(key, used)
        used

      used ->
        used
    end
  end

  defp code_modules(model, data) do
    # Datumo's own modules aren't an app's code (its test models live there).
    app_modules =
      case Application.get_application(model) do
        nil -> []
        :datumo -> []
        app -> Application.spec(app, :modules) || []
      end

    Enum.uniq(app_modules ++ slice_modules(data))
  end

  @doc false
  # The modules a model's slices name: deciders, read models, processors.
  def slice_modules(%Datumo.Model{} = data) do
    for {_chapter, slice} <- Datumo.Model.slices(data),
        module <- [
          slice.decider,
          slice.read_model && slice.read_model.module,
          slice.processor && slice.processor.module
        ],
        is_atom(module) and module != nil,
        do: module
  end

  @doc """
  The capabilities `module` calls, read from its compiled imports. `[]` when
  its object code can't be read.
  """
  def calls(module) do
    with path when is_list(path) <- :code.which(module),
         {:ok, {_, [imports: imports]}} <- :beam_lib.chunks(path, [:imports]) do
      imports
      |> Enum.map(&elem(&1, 0))
      |> Enum.uniq()
      |> Enum.filter(&(&1 != module and capability?(&1)))
    else
      _ -> []
    end
  end

  ## Checks

  @doc """
  The problems `mix datumo.check` fails on: a capability used and not
  configured in this environment (a test needs its test adapter); a decider
  or a view calling a capability (they're pure); a pack requiring a
  contract the installed capability doesn't have.
  """
  def problems(model, app) when is_atom(model) do
    data = model.__datumo_model__()

    unconfigured =
      for {capability, who} <- used(model),
          not configured?(capability, app),
          do:
            "#{inspect(capability)} is used (#{Enum.join(who, ", ")}) and has no " <>
              "`config #{inspect(app)}, #{inspect(capability)}` here"

    impure =
      for {_chapter, slice} <- Datumo.Model.slices(data),
          {kind, module} <- [
            decider: slice.decider,
            view: slice.read_model && slice.read_model.module
          ],
          is_atom(module) and module != nil,
          capability <- calls(module),
          do:
            "the #{kind} #{inspect(module)} calls #{inspect(capability)}: only an " <>
              "automation's processor (or a transport) may reach outside"

    contracts =
      for %Datumo.Pack.Use{module: pack, version: version, retired: nil} = use <- data.packs,
          {capability, opts} <- Datumo.Pack.requires(pack, version),
          problem <- contract_problem(use.name, capability, opts[:contract]),
          do: problem

    unconfigured ++ impure ++ contracts
  end

  defp contract_problem(_pack, _capability, nil), do: []

  defp contract_problem(pack, capability, wanted) do
    cond do
      not capability?(capability) ->
        ["pack #{pack} requires #{inspect(capability)}, which isn't installed (add its package)"]

      spec(capability).contract != wanted ->
        [
          "pack #{pack} requires #{inspect(capability)} contract #{wanted}; " <>
            "the installed one has contract #{spec(capability).contract}"
        ]

      true ->
        []
    end
  end

  @doc """
  The start's checks for `app`'s `model`, no network: `{errors, warnings}`.
  An error refuses the start (`Datumo.Release.preflight/2`): a capability
  used with no config, a variable it needs unset, the capability's own
  `preflight/1` errors. A capability configured off is a warning: what it
  would do waits (a drill turns mail off on purpose).
  """
  def preflight(model, app) when is_atom(model) do
    results =
      for {capability, who} <- used(model) do
        cond do
          not capability?(capability) ->
            {[], []}

          not configured?(capability, app) ->
            {[
               "#{inspect(capability)} is used (#{Enum.join(who, ", ")}) and has no " <>
                 "`config #{inspect(app)}, #{inspect(capability)}`"
             ], []}

          true ->
            config = config(capability, app)
            problems = config_problems(capability, app)

            own =
              if function_exported?(capability, :preflight, 1),
                do: capability.preflight(config),
                else: []

            off =
              if on?(capability, config),
                do: [],
                else: ["#{inspect(capability)} is off here: what needs it waits"]

            {problems ++ for({:error, m} <- own, do: m), off ++ for({:warning, m} <- own, do: m)}
        end
      end

    {Enum.flat_map(results, &elem(&1, 0)), Enum.flat_map(results, &elem(&1, 1))}
  end

  @doc """
  What `Datumo.Health.status/1` shows for each capability the app uses and
  has config for: `%{"datumo.mail" => %{on: true, ...its status/1}}`.
  """
  def status(model, app \\ app()) when is_atom(model) do
    for {capability, _who} <- cached_used(model),
        capability?(capability),
        config = config(capability, app),
        config != nil,
        into: %{} do
      own =
        if function_exported?(capability, :status, 1), do: capability.status(config), else: %{}

      {spec(capability).name, Map.put(own, :on, on?(capability, config))}
    end
  end

  @doc """
  Whether every capability that gates `/up` (`live?/1`) is live; the names
  of those that aren't.
  """
  def not_live(model, app \\ app()) when is_atom(model) do
    for {capability, _who} <- cached_used(model),
        capability?(capability),
        function_exported?(capability, :live?, 1),
        config = config(capability, app),
        config != nil,
        not capability.live?(config),
        do: spec(capability).name
  end

  @doc "The child specs of the capabilities the app uses (`children/1`), for `Datumo.App`."
  def children(model, app \\ app()) when is_atom(model) do
    for {capability, _who} <- cached_used(model),
        capability?(capability),
        function_exported?(capability, :children, 1),
        config = config(capability, app),
        config != nil,
        child <- capability.children(config),
        do: child
  end

  @doc """
  Runs each used capability's `checks/2` and prints a line per check, for
  an operator on the server:

      bin/my_app eval 'Datumo.Capability.check(MyApp.Model, send_to: "me@example.com")'

  `opts` go to every capability's `checks/2`. `:ok` when none fails.
  """
  def check(model, opts \\ []) when is_atom(model) do
    app = Application.get_application(model) || app()
    put_app(app)

    results =
      for {capability, _who} <- used(model), capability?(capability) do
        name = spec(capability).name

        lines =
          cond do
            not configured?(capability, app) ->
              [{"configured", {:error, "no config #{inspect(app)}, #{inspect(capability)}"}}]

            (problems = config_problems(capability, app)) != [] ->
              for p <- problems, do: {"config", {:error, p}}

            function_exported?(capability, :checks, 2) ->
              capability.checks(config(capability, app), opts)

            true ->
              [{"config", :ok}]
          end

        {name, lines, instructions(capability, app, lines)}
      end

    for {name, lines, todo} <- results do
      for {check, outcome} <- lines do
        case outcome do
          :ok -> IO.puts("ok    #{name}: #{check}")
          {:skip, why} -> IO.puts("skip  #{name}: #{check}: #{why}")
          {:error, why} -> IO.puts("FAIL  #{name}: #{check}: #{why}")
        end
      end

      for line <- todo, do: IO.puts("      to do: #{line}")
    end

    if Enum.any?(results, fn {_, lines, _} -> Enum.any?(lines, &match?({_, {:error, _}}, &1)) end),
      do: :error,
      else: :ok
  end

  # A capability's setup steps (`instructions/1`), when one of its checks
  # failed or was skipped.
  defp instructions(capability, app, lines) do
    if function_exported?(capability, :instructions, 1) and configured?(capability, app) and
         Enum.any?(lines, fn {_, outcome} -> outcome != :ok end),
       do: capability.instructions(config(capability, app)),
       else: []
  end
end
