defmodule Datumo.App do
  @moduledoc """
  The app's runtime, read from its model: a supervisor that starts one
  `Datumo.Processor` per automation of the model.

      children = [
        {Fact.Supervisor, databases: [fact_path]},
        {Datumo.App,
         model: Library.Model,
         store: &Library.Application.fact_db/0,
         config: Application.get_env(:library, Datumo.App, %{})},
        LibraryWeb.Endpoint
      ]

  Options:

    * `:model` — the module that `use`s `Datumo.Model`.
    * `:store` — a store, or a function that returns one (each processor
      calls it once when it starts, so the store may still be booting).
    * `:config` — per automation, by slice name, options that override the
      processor's own: `%{"Send reminder" => [max_in_flight: 2]}`.
    * `:personal` — `[vault: {adapter, opts}, secret: …]`: keeps the
      model's personal fields out of the store (`Datumo.Store.Personal`).
      Add `ledger: {adapter, opts}` (`Datumo.Ledger`) to keep erasures
      through restores.
      Required when the model declares any.
    * `:index_wait` — how long to wait, at start, for FACT's indexes to hold
      every event before anything reads them (ms, default 60 s; FACT
      rebuilds them in the background, all of them after a restore). Past
      it the runtime doesn't start.
    * `:start?` — `false` starts every processor idle (tests: `config
      :library, Datumo.App, start?: false` and call `Datumo.Processor.run_once/2`).

  An automation runs here only if its `processor` uses `Datumo.Processor` and
  its `todo` names a view. The others are left to the app, so an app moves
  its hand-written processors over one at a time. Views are not processes:
  they are read on demand, through `Datumo.StateView.read/3`.
  """

  use Supervisor

  alias Datumo.Model.Slice

  def start_link(opts) do
    Supervisor.start_link(__MODULE__, opts, Keyword.take(opts, [:name]))
  end

  @doc """
  The running supervisor of `model`'s runtime, or `nil`. With every child up
  it's what `Datumo.Health` calls started.
  """
  def whereis(model) do
    case :persistent_term.get({__MODULE__, model}, nil) do
      pid when is_pid(pid) -> if Process.alive?(pid), do: pid
      _ -> nil
    end
  end

  @doc "The automations of `model` this supervisor would run, by slice name."
  def automations(model) do
    model = model.__datumo_model__()

    for {_chapter, %Slice{type: :automation} = slice} <- Datumo.Model.slices(model),
        automation = Datumo.Processor.automation(model, slice),
        automation != nil,
        do: automation
  end

  @impl true
  def init(opts) do
    model = Keyword.fetch!(opts, :model)
    :ok = Datumo.Pack.register(model)
    # Capabilities read this app's config (`Datumo.Capability`).
    :ok = Datumo.Capability.register(model)
    # Writes wait while a backup holds the fence (`Datumo.Backup`).
    :ok = Datumo.Store.Fence.init()
    # `Datumo.Health` finds the runtime by its model.
    :persistent_term.put({__MODULE__, model}, self())
    inner = Keyword.fetch!(opts, :store)
    personal = Keyword.get(opts, :personal)

    if personal == nil and Datumo.Model.personal(model.__datumo_model__()) != %{},
      do:
        raise(
          ArgumentError,
          "#{inspect(model)} declares personal fields: start Datumo.App with " <>
            "`personal: [vault: …, secret: …]` to keep them out of the store"
        )

    {layer, store} =
      if personal,
        do:
          {[{Datumo.Store.Personal, [model: model, inner: inner] ++ personal}],
           {Datumo.Store.Personal, model}},
        else: {[], inner}

    {config, global} = opts |> Keyword.get(:config, %{}) |> split_config()
    global = Keyword.merge(global, Keyword.take(opts, [:start?]))

    processors =
      for automation <- automations(model) do
        overrides = Keyword.merge(global, Map.get(config, automation.name, []))
        {Datumo.Processor, [automation: automation, store: store] ++ overrides}
      end

    # The counts behind the transports' `rate_limit:` (one table per node).
    # Nothing reads or decides before FACT's indexes hold every event
    # (`Datumo.Store.Fact.await_indexes/2`): children start in order.
    indexes = %{
      id: :indexes,
      start:
        {Datumo.Store.Fact, :start_when_indexed, [inner, Keyword.get(opts, :index_wait, 60_000)]},
      restart: :temporary
    }

    # The processes the capabilities the app uses need (`children/1`).
    capabilities = Datumo.Capability.children(model)

    # The actors' servers of what they can do now, when the switch is on
    # (`Datumo.Available.children/2`).
    available = Datumo.Available.children(model)

    children =
      [indexes | layer] ++ [Datumo.RateLimit | capabilities] ++ available ++ processors

    Supervisor.init(children, strategy: :one_for_one)
  end

  # Config may be a map by slice name, or a keyword list with the global
  # options and a `:slices` map (what `config :app, Datumo.App, …` gives).
  defp split_config(config) when is_map(config), do: {config, []}

  defp split_config(config) when is_list(config),
    do: {Keyword.get(config, :slices, %{}), Keyword.delete(config, :slices)}
end
