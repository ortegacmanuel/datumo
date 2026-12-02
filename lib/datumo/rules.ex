defmodule Datumo.Rules do
  @moduledoc """
  The architecture rules: what keeps an app built from slices made of slices.
  Each rule reads the app's files (and, for two of them, the board's
  `slice.json`) and reports what breaks it.

  An app runs them all from one test file:

      defmodule MyApp.RulesTest do
        use Datumo.Rules.Test, app: :my_app
      end

  and configures them in `config/`, not in the test:

      config :my_app, Datumo.Rules,
        domain: ~w(Catalogue Catalogue.Calendar),
        pending: [slice_contract: ~w(lend_book)],
        off: [:context_api]

  ## The rules

  | Rule | What it holds |
  |---|---|
  | `:slice_isolation` | `Datumo.Rules.SliceIsolation` — a slice names only itself, the app's shared modules and the declared domain modules |
  | `:domain_purity` | `Datumo.Rules.DomainPurity` — a declared domain module reads no store, folds no events, reads no clock |
  | `:slice_contract` | `Datumo.Rules.SliceContract` — `decider.ex` and `read_model.ex` define only the contract's functions |
  | `:context_api` | `Datumo.Rules.ContextApi` — a slice's `Context` exposes its role's function |
  | `:automation_queue` | `Datumo.Rules.AutomationQueue` — every automation's TODO queue exposes its queue function |
  | `:no_persistence` | `Datumo.Rules.NoPersistence` — no Repo, persisted schema or migration under `lib/` |
  | `:event_spec` | `Datumo.Rules.EventSpec` — every event's type and tags match the board |
  | `:board_scenarios` | `Datumo.Rules.BoardScenarios` — a slice's tests are its board scenarios, one `describe` each |
  | `:scenario_shape` | `Datumo.Rules.ScenarioShape` — a scenario is `given \\|> decide/read \\|> expect`, with no helpers |
  | `:board_model` | `Datumo.Rules.BoardModel` — the model in code (`Datumo.Model`) declares every board slice as the board draws it |

  ## Options

    * `:app` (required) — the OTP app. Gives the paths (`lib/<app>/slices`,
      `test/<app>/slices`) and the namespace (`:my_app` → `MyApp`).
    * `:namespace` — when the app's modules aren't the camelized app name.
    * `:domain` — the declared domain modules, without the namespace: shared
      knowledge that folds no events (a catalogue, a calendar rule).
    * `:shared` — app modules any slice may name. Default
      `~w(Application TaskSupervisor)`.
    * `:pending` — per rule, what doesn't comply yet: slice folders, or event
      types for `:event_spec`, or domain modules for `:domain_purity`, or files
      for `:no_persistence`. **An entry that complies breaks the rule**, so the
      list only shrinks: take it out when it's fixed.
    * `:off` — rules this app doesn't hold.
    * `:queue_function` — what a TODO queue's `Context` exposes. Default
      `:pending`.
    * `:queue_alias` — how a processor aliases its queue. Default `:Queue`.
    * `:board` — where the board's slices are. Default `.build-kit/.slices`.
    * `:model` — the app's `Datumo.Model` module, for `:board_model`. Without
      it that rule has nothing to compare and passes.
    * `:root` — the app's root. Default `"."`, where `mix test` runs.

  Options passed to `use Datumo.Rules.Test` override those in `config`.
  """

  @rules [
    Datumo.Rules.SliceIsolation,
    Datumo.Rules.DomainPurity,
    Datumo.Rules.SliceContract,
    Datumo.Rules.ContextApi,
    Datumo.Rules.AutomationQueue,
    Datumo.Rules.NoPersistence,
    Datumo.Rules.EventSpec,
    Datumo.Rules.BoardScenarios,
    Datumo.Rules.ScenarioShape,
    Datumo.Rules.BoardModel
  ]

  @type offence :: {subject :: String.t(), message :: String.t()}

  @doc "The rule's name, as `:pending` and `:off` take it."
  @callback name() :: atom()
  @doc "What the rule holds, in one line."
  @callback description() :: String.t()
  @doc "Every breach, each with the subject a `:pending` entry would name."
  @callback check(t()) :: [offence()]

  defstruct [
    :app,
    :namespace,
    root: ".",
    domain: [],
    shared: ~w(Application TaskSupervisor),
    pending: [],
    off: [],
    queue_function: :pending,
    queue_alias: :Queue,
    board: ".build-kit/.slices",
    model: nil
  ]

  @type t :: %__MODULE__{}

  @doc "Every rule module, in the order they run."
  def all, do: @rules

  @doc """
  The configuration: `config :app, Datumo.Rules, …` with `opts` on top.
  Raises on an unknown option or rule name, so a typo can't switch a rule off.
  """
  def config(opts) do
    app = Keyword.fetch!(opts, :app)
    opts = app |> Application.get_env(__MODULE__, []) |> Keyword.merge(opts)

    known = %__MODULE__{} |> Map.from_struct() |> Map.keys()
    unknown = Keyword.keys(opts) -- known
    if unknown != [], do: raise(ArgumentError, "unknown Datumo.Rules option: #{inspect(unknown)}")

    names = Enum.map(@rules, & &1.name())

    for name <- Keyword.get(opts, :off, []) ++ Keyword.keys(Keyword.get(opts, :pending, [])),
        name not in names,
        do: raise(ArgumentError, "unknown Datumo rule #{inspect(name)}; rules: #{inspect(names)}")

    config = struct!(__MODULE__, opts)
    %{config | namespace: config.namespace || app |> to_string() |> Macro.camelize()}
  end

  @doc "The rules `config` doesn't switch off."
  def enabled(%__MODULE__{off: off}), do: Enum.reject(@rules, &(&1.name() in off))

  @doc """
  Runs one rule. Returns its messages: the breaches not in `:pending`, and the
  `:pending` entries that no longer breach it.
  """
  def run(rule, %__MODULE__{} = config) do
    offences = rule.check(config)
    pending = config.pending |> Keyword.get(rule.name(), []) |> Enum.map(&to_string/1)
    offending = MapSet.new(offences, &elem(&1, 0))

    kept = for {subject, message} <- offences, subject not in pending, uniq: true, do: message

    stale =
      for subject <- pending,
          not MapSet.member?(offending, subject),
          do: "#{subject}: pending for #{inspect(rule.name())}, but it complies; take it out"

    kept ++ stale
  end

  # Paths, for the rules.

  @doc false
  def path(%__MODULE__{root: "."}, relative), do: relative
  def path(%__MODULE__{root: root}, relative), do: Path.join(root, relative)

  @doc false
  def relative(%__MODULE__{root: "."}, path), do: path
  def relative(%__MODULE__{root: root}, path), do: Path.relative_to(path, root)

  @doc false
  def lib(config), do: path(config, "lib/#{config.app}")

  @doc false
  def slices(config), do: path(config, "lib/#{config.app}/slices")

  @doc false
  def test_slices(config), do: path(config, "test/#{config.app}/slices")

  @doc false
  def board(config), do: path(config, config.board)

  @doc false
  def slice_of(file), do: file |> Path.dirname() |> Path.basename()

  @doc false
  def read_json!(file), do: file |> File.read!() |> Jason.decode!()
end
