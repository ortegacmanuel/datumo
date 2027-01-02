defmodule Datumo.Rules do
  @moduledoc """
  The architecture rules: what keeps an app built from slices made of slices.
  Each rule reads the app's files (and `:reference_model`, a reference model)
  and reports what breaks it.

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
  | `:scenario_shape` | `Datumo.Rules.ScenarioShape` — a scenario is `given \\|> decide/read \\|> expect`, with no helpers |
  | `:reference_model` | `Datumo.Rules.ReferenceModel` — the model in code (`Datumo.Model`) matches the reference model |
  | `:retired_slices` | `Datumo.Rules.RetiredSlices` — a retired slice's folder keeps only its events |
  | `:frozen_events` | `Datumo.Rules.FrozenEvents` — deployed events don't change (the events lock); it can't be pending or off |
  | `:slice_titles` | `Datumo.Rules.SliceTitles` — every slice title the app's code calls (`Model.execute("…")`) is a live slice of the right kind |
  | `:refusal_messages` | `Datumo.Rules.RefusalMessages` — every refusal a scenario expects has its words, once the model has a vocabulary |
  | `:actors` | `Datumo.Rules.Actors` — every slice's `access` is a declared actor, and every actor some slice's, once the model declares actors |
  | `:people` | `Datumo.Rules.People` — every person an actor names (`people:`) is at some step (`by`) (a warning, since 0.7.105) |
  | `:loop` | `Datumo.Rules.Loop` — every state change a person calls has a view they may read showing its result (a warning) |
  | `:screens` | `Datumo.Rules.Screens` — the steps on one screen are for one actor and one subject (a warning) |
  | `:example_types` | `Datumo.Rules.ExampleTypes` — a scenario's example values cast exactly to their declared types, and survive JSON (a warning) |
  | `:example_emails` | `Datumo.Rules.ExampleEmails` — a scenario's e-mail addresses use a domain kept for examples (a warning) |
  | `:stories` | `Datumo.Rules.Stories` — every state change, view and automation writes its lines with example values (a warning) |
  | `:carry` | `Datumo.Rules.Carry` — event lines carry the command's values, view rows the events', unless derived (a warning) |
  | `:left_only` | `Datumo.Rules.LeftOnly` — a view's step reads only events produced above it (an error since 0.7.97) |
  | `:reads_once` | `Datumo.Rules.ReadsOnce` — a view's step reads only what's new since its previous step (a warning) |
  | `:derived_modules` | `Datumo.Rules.DerivedModules` — command and event modules derived from their lines, or `own(…)` (a warning, since 0.7.95) |
  | `:view_reads` | `Datumo.Rules.ViewReads` — a view's steps read what its code reads, both ways (a warning) |
  | `:pure_slices` | `Datumo.Rules.PureSlices` — a decider or a view calls nothing impure: no clock, no ids, no effects (a warning, since 0.7.113) |

  ## Warnings

  A rule whose `severity/0` is `:warning` prints its breaches and fails
  nothing: not the rules test, not `mix datumo.verify`. A new rule starts
  this way while apps catch up, and becomes an error in a later release.

  An app that complies makes a warning rule an error for itself, so it
  stays complying: `strict: [:example_types, :example_emails]` (since
  0.7.91).

  ## Options

    * `:app` (required) — the OTP app. Gives the paths (`lib/<app>/slices`,
      `test/<app>/slices`) and the namespace (`:my_app` → `MyApp`).
    * `:namespace` — when the app's modules aren't the camelized app name.
    * `:domain` — the declared domain modules, without the namespace: shared
      knowledge that folds no events (a catalogue, a calendar rule).
    * `:shared` — app modules any slice may name. Default
      `~w(Application TaskSupervisor)`.
    * `:pending` — per rule, what doesn't comply yet: slice folders, or event
      names for `:reference_model`, or domain modules for `:domain_purity`, or
      files for `:no_persistence`. **An entry that complies breaks the rule**, so the
      list only shrinks: take it out when it's fixed.
    * `:off` — rules this app doesn't hold.
    * `:strict` — warning rules this app holds as errors.
    * `:pure` — what `:pure_slices` takes as pure, each with why:
      `{Module, "why"}` or `{{Module, :function}, "why"}`.
    * `:queue_function` — what a TODO queue's `Context` exposes. Default
      `:pending`.
    * `:freeze_lock` — the events lock, for `:frozen_events` and
      `mix datumo.freeze`. Default `priv/datumo/events.lock.json`.
    * `:queue_alias` — how a processor aliases its queue. Default `:Queue`.
    * `:model` — the app's `Datumo.Model` module.
    * `:reference` — a reference model (`Datumo.Model` JSON) the model in code
      must match, for `:reference_model` and `mix datumo.validate`: what a
      modelling tool's translator writes. Without it, or without the file,
      `:reference_model` has nothing to compare and passes.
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
    Datumo.Rules.ScenarioShape,
    Datumo.Rules.ReferenceModel,
    Datumo.Rules.RetiredSlices,
    Datumo.Rules.FrozenEvents,
    Datumo.Rules.SliceTitles,
    Datumo.Rules.RefusalMessages,
    Datumo.Rules.Actors,
    Datumo.Rules.People,
    Datumo.Rules.Loop,
    Datumo.Rules.Screens,
    Datumo.Rules.ExampleTypes,
    Datumo.Rules.ExampleEmails,
    Datumo.Rules.Stories,
    Datumo.Rules.Carry,
    Datumo.Rules.LeftOnly,
    Datumo.Rules.ReadsOnce,
    Datumo.Rules.DerivedModules,
    Datumo.Rules.ViewReads,
    Datumo.Rules.PureSlices
  ]

  # A rule no app can set aside: a deployed event never changes.
  @unconditional [:frozen_events]

  @type offence :: {subject :: String.t(), message :: String.t()}

  @doc "The rule's name, as `:pending` and `:off` take it."
  @callback name() :: atom()
  @doc "What the rule holds, in one line."
  @callback description() :: String.t()
  @doc "Every breach, each with the subject a `:pending` entry would name."
  @callback check(t()) :: [offence()]
  @doc "`:error` (the default: a breach fails) or `:warning` (a breach is printed)."
  @callback severity() :: :error | :warning
  @optional_callbacks severity: 0

  defstruct [
    :app,
    :namespace,
    root: ".",
    domain: [],
    shared: ~w(Application TaskSupervisor),
    pending: [],
    off: [],
    strict: [],
    pure: [],
    queue_function: :pending,
    queue_alias: :Queue,
    model: nil,
    reference: nil,
    freeze_lock: "priv/datumo/events.lock.json"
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

    for name <-
          Keyword.get(opts, :off, []) ++
            Keyword.keys(Keyword.get(opts, :pending, [])) ++ Keyword.get(opts, :strict, []),
        name not in names,
        do: raise(ArgumentError, "unknown Datumo rule #{inspect(name)}; rules: #{inspect(names)}")

    for name <- Keyword.get(opts, :off, []) ++ Keyword.keys(Keyword.get(opts, :pending, [])),
        name in @unconditional,
        do:
          raise(
            ArgumentError,
            "#{inspect(name)} can't be pending or off: a deployed event never changes. " <>
              "Undo the change, or record the new fact as a new event (see Datumo.Rules.FrozenEvents)"
          )

    config = struct!(__MODULE__, opts)
    %{config | namespace: config.namespace || app |> to_string() |> Macro.camelize()}
  end

  @doc """
  A rule's severity: its `severity/0`, `:error` when it has none, or when the
  app's `strict:` names it.
  """
  def severity(rule, config \\ nil)

  def severity(rule, %__MODULE__{strict: strict}) do
    if rule.name() in strict, do: :error, else: severity(rule)
  end

  def severity(rule, nil) do
    Code.ensure_loaded!(rule)
    if function_exported?(rule, :severity, 0), do: rule.severity(), else: :error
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

  @doc "The reference model, read from `:reference`; `nil` without one."
  def reference(%__MODULE__{reference: nil}), do: nil

  def reference(%__MODULE__{reference: file} = config) do
    path = path(config, file)
    if File.exists?(path), do: path |> read_json!() |> Datumo.Model.from_map()
  end

  @doc false
  def slice_of(file), do: file |> Path.dirname() |> Path.basename()

  @doc false
  def read_json!(file), do: file |> File.read!() |> Jason.decode!()
end
