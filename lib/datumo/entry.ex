defmodule Datumo.Entry do
  @moduledoc """
  The model's entry point: how anything outside a slice — a screen, a
  transport, a script — runs one. A model declared with `store:` and
  `identity:` gets `execute/3` and `read/3`, which call this module:

      Library.Model.execute("Lend book", %{"book_id" => id}, member)
      Library.Model.read("Catalogue", %{}, member)

  Every caller goes through the same steps, so a screen and a web request
  are checked alike:

    1. the slice is found by its name (the board's title);
    2. its `access` is checked against the actor (see `Datumo.Identity`);
    3. for a state change, the command is built from `params` **without** the
       fields it declares `generated:`, which come from its `generated(actor)`
       instead (see `Datumo.Command`); for a view, the read model's
       `scope(actor)`, when it has one, overrides `args` (merged over a map
       of args, replacing any other); after the read, the read model's
       `visible?(view, actor)`, when it has one, turns a view the actor may
       not see into `nil`, as if it didn't exist;
    4. the decider decides (`Datumo.Decide`), and every event it writes carries
       in its metadata the actor (`audit/1`), the slice and a correlation id;
       or the view is read (`Datumo.StateView`).

  A retired slice (`status :retired`) isn't run: its name gives
  `{:error, :retired_slice}`, not `:unknown_slice`, so a caller can tell a
  slice that's gone from one that never was. A deprecated one runs as any
  other, and its first call after boot logs a warning.

  Results: `{:ok, events}` / the view; `{:error, :unknown_slice}`,
  `{:error, :retired_slice}`,
  `{:error, :forbidden}`, `{:error, %Ecto.Changeset{}}` for params that don't
  make a command, `{:error, :store_unavailable}` when the store can't be
  reached (logged), or the decider's `{:error, reason}`. A view's errors are
  `{:error, :unknown_slice}`, `{:error, :forbidden}` and
  `{:error, :store_unavailable}`; otherwise `read/6`
  returns the view itself, as `Datumo.StateView.read/3` does.

  ## For screens (since 0.7.59)

  Three calls a screen needs besides running a slice, also on the model:

    * `can?/4` (`Library.Model.can?("Lend book", member)`): whether the actor
      may call the slice, the same check `execute` and `read` make, without
      running anything. It answers for the slice's `access`; whether this
      actor may act on this record is still the decider's (or `visible?`'s)
      to say.
    * `validate/3` (`Library.Model.validate("Lend book", params)`): the
      command's changeset from what a form holds so far, with the
      `generated:` fields left out and their errors dropped, so a form can
      show errors as the person types without minting ids or instants.
      `{:ok, changeset}` (with `action: :validate`), or the slice's error.
    * `watch/5` (`Library.Model.watch("Loans", member)`): the calling process
      hears `{:datumo_view_changed, "Loans"}` after events the view reads are
      appended (a burst of them gives one message), and reads again. It
      checks the view's access first; it ends when the caller does.

  `:store` is a store, an MFA that returns one (`{Library.Application,
  :fact_db, []}`: the store may still be booting when the model compiles), or
  a function of arity 0.
  """

  require Logger

  alias Datumo.Model.Slice

  @doc "Decides the state change named `name`. See the moduledoc."
  def execute(%Datumo.Model{} = model, store, identity, name, params, actor) do
    with {:ok, slice} <- find(model, name, :state_change),
         :ok <- authorize(identity, slice, actor),
         {:ok, command} <- command(slice.command.module, params, actor),
         {:ok, store} <- resolve_store(store) do
      with_store(name, fn ->
        Datumo.Decide.execute(store, slice.decider, command,
          metadata: metadata(identity, slice, actor)
        )
      end)
    end
  end

  @doc """
  Tries the state change named `name` without writing anything (since
  0.7.79): what `execute/6` would answer now, as advice. Experimental.

  The access check and the command are as in `execute/6`, except that the
  command's required fields may be empty: the person hasn't said them yet.
  The decider folds and decides as it would; nothing is appended. What only
  the real run decides (uniqueness, personal-data protection, a race with
  another writer) isn't checked, so the answer can still change.

    * `:available`: the decider would write events;
    * `:nothing_to_do`: it would accept and write nothing (`{:ok, []}`);
    * `{:refused, reason}`: it refuses with every required field given;
    * `:unknown`: it can't tell yet. Some required fields are empty and the
      decider didn't accept, or the decider (or the command's `generated/1`
      for this actor) raised (logged);
    * `{:error, reason}`: as `execute/6` (`:unknown_slice`, `:retired_slice`,
      `:forbidden`, `:store_unavailable`), or `{:error, %Ecto.Changeset{}}`
      for params that don't make a command for any reason but being empty.
  """
  def try(%Datumo.Model{} = model, store, identity, name, params, actor, opts \\ []) do
    fold = Keyword.get(opts, :fold, &Datumo.Decide.fold/3)

    with {:ok, slice} <- find(model, name, :state_change),
         :ok <- authorize(identity, slice, actor),
         {:ok, command, empty} <- trial_command(slice, params, actor),
         {:ok, store} <- resolve_store(store) do
      with_store(name, fn -> dry_run(store, slice, command, empty, fold) end)
    end
  end

  # The command from what the person has said so far: when the only errors
  # are required fields left empty, the command is built anyway, with those
  # fields nil, and they're returned.
  # A command whose `generated/1` raises for this actor is unknown too
  # (logged): `execute` would raise; a list of what's available shouldn't.
  defp trial_command(%Slice{name: name, command: %{module: module}}, params, actor) do
    case command(module, params, actor) do
      {:ok, command} ->
        {:ok, command, []}

      {:error, %Ecto.Changeset{errors: errors} = changeset} ->
        if Enum.all?(errors, fn {_, {_, opts}} -> opts[:validation] == :required end),
          do: {:ok, Ecto.Changeset.apply_changes(changeset), Keyword.keys(errors)},
          else: {:error, changeset}
    end
  rescue
    e ->
      Logger.warning(
        "#{inspect(name)}: its command can't be built for this actor, so it's unknown: " <>
          Exception.message(e)
      )

      :unknown
  end

  # `fold` is `Datumo.Decide.fold/3` or one that wraps it (`Datumo.Available`
  # shares folds and learns what was read).
  defp dry_run(store, %Slice{decider: decider, name: name}, command, empty, fold) do
    {state, _last, _first, _read} = fold.(decider, command, &Datumo.Store.read(store, &1))

    case {decider.execute(command, state), empty} do
      {{:ok, [_ | _]}, _} -> :available
      {{:ok, []}, []} -> :nothing_to_do
      {{:error, reason}, []} -> {:refused, reason}
      {_, _empty} -> :unknown
    end
  rescue
    e ->
      # With fields still empty a decider may well trip over a nil; with
      # every field given, raising is a bug worth a warning.
      text =
        "#{inspect(name)}: the decider raised trying it, so it's unknown: " <>
          Exception.message(e)

      if empty == [], do: Logger.warning(text), else: Logger.debug(text)
      :unknown
  end

  @doc "Reads the state view named `name`. See the moduledoc."
  def read(%Datumo.Model{} = model, store, identity, name, args, actor) do
    with {:ok, slice} <- find(model, name, :state_view),
         :ok <- authorize(identity, slice, actor),
         {:ok, store} <- resolve_store(store) do
      read_model = slice.read_model.module

      args =
        if Datumo.Exported.exported?(read_model, :scope, 1),
          do: scoped(args, read_model.scope(actor)),
          else: args

      args = Datumo.StateView.with_generated(read_model, args, actor)
      store = Datumo.Store.Personal.for_purposes(store, slice.reads_purposes)

      name
      |> with_store(fn -> Datumo.StateView.read(store, read_model, args) end)
      |> visible(read_model, actor)
    end
  end

  # A view of one record the actor may not see reads as one that doesn't
  # exist: `nil`, so nothing about it is revealed. `:system` sees everything.
  defp visible({:error, _} = error, _read_model, _actor), do: error
  defp visible(nil, _read_model, _actor), do: nil
  defp visible(view, _read_model, :system), do: view

  defp visible(view, read_model, actor) do
    if Datumo.Exported.exported?(read_model, :visible?, 2) and
         not read_model.visible?(view, actor),
       do: nil,
       else: view
  end

  # A map of args takes the scope's keys over the caller's; anything else
  # (a single id, nil) is replaced by the scope.
  defp scoped(args, scope) when is_map(args) and is_map(scope), do: Map.merge(args, scope)
  defp scoped(nil, scope) when is_map(scope), do: scope
  defp scoped(_args, scope), do: scope

  @doc """
  Builds `module`'s command from untrusted `params` for `actor`: the fields
  the command declares `generated:` are dropped from `params` and come from
  `module.generated(actor)`.
  """
  def command(module, params, actor) do
    Code.ensure_loaded!(module)

    generated_fields =
      if Datumo.Exported.exported?(module, :__datumo_generated__, 0),
        do: module.__datumo_generated__(),
        else: []

    params = Map.drop(params || %{}, generated_fields ++ Enum.map(generated_fields, &to_string/1))

    generated =
      if Datumo.Exported.exported?(module, :generated, 1),
        do: module.generated(actor),
        else: %{}

    module.new(params, generated)
  end

  @doc "Whether `actor` may call the slice named `name`. See the moduledoc."
  def can?(%Datumo.Model{} = model, identity, name, actor) do
    case Enum.find(Datumo.Model.slices(model), fn {_, s} -> s.name == name end) do
      {_, %Slice{type: type} = slice} when type in [:state_change, :state_view] ->
        allowed?(identity, slice, actor)

      _ ->
        false
    end
  end

  @doc """
  Whether `actor` may call `slice`: `:system` always; anyone a `:public`
  slice; nobody one without `access`, or when the model names no identity;
  otherwise the identity's `allowed?/2`. What `execute`, `read`, `can?` and
  the transports all ask.
  """
  def allowed?(_identity, _slice, :system), do: true
  def allowed?(_identity, %Slice{access: :public}, _actor), do: true
  def allowed?(_identity, %Slice{access: nil}, _actor), do: false
  def allowed?(nil, _slice, _actor), do: false

  def allowed?(identity, %Slice{access: access}, actor),
    do: identity.allowed?(actor, access) == true

  @doc "A command's changeset from a form's params so far. See the moduledoc."
  def validate(%Datumo.Model{} = model, name, params) do
    with {:ok, slice} <- find(model, name, :state_change) do
      module = slice.command.module
      Code.ensure_loaded!(module)

      generated =
        if Datumo.Exported.exported?(module, :__datumo_generated__, 0),
          do: module.__datumo_generated__(),
          else: []

      params =
        Map.drop(params || %{}, generated ++ Enum.map(generated, &to_string/1))

      changeset = module.changeset(params, %{})
      errors = Enum.reject(changeset.errors, fn {field, _} -> field in generated end)

      {:ok, %{changeset | errors: errors, valid?: errors == [], action: :validate}}
    end
  end

  @doc "Tells the caller when the view `name` may have changed. See the moduledoc."
  def watch(%Datumo.Model{} = model, store, identity, name, actor, opts \\ []) do
    with {:ok, slice} <- find(model, name, :state_view),
         :ok <- authorize(identity, slice, actor),
         {:ok, store} <- resolve_store(store) do
      caller = self()
      ack = make_ref()
      quiet = Keyword.get(opts, :quiet, 50)
      query = Datumo.Query.types(Enum.map(slice.reads, &to_string/1))

      {:ok, _pid} =
        Task.start(fn ->
          result =
            try do
              Datumo.Store.subscribe(store, query)
            catch
              :exit, reason -> {:error, reason}
            end

          send(caller, {ack, result})
          if result == :ok, do: relay(caller, Process.monitor(caller), name, quiet)
        end)

      receive do
        {^ack, :ok} ->
          :ok

        {^ack, {:error, reason}} ->
          Logger.error("#{inspect(name)}: can't watch the store: #{inspect(reason)}")
          {:error, :store_unavailable}
      after
        5_000 -> {:error, :store_unavailable}
      end
    end
  end

  # Waits for an event, then for `quiet` ms of no more, and says so once.
  defp relay(caller, monitor, name, quiet) do
    receive do
      {:DOWN, ^monitor, _, _, _} ->
        :ok

      {:datumo_event, _record} ->
        settle(quiet)
        send(caller, {:datumo_view_changed, name})
        relay(caller, monitor, name, quiet)
    end
  end

  defp settle(quiet) do
    receive do
      {:datumo_event, _record} -> settle(quiet)
    after
      quiet -> :ok
    end
  end

  defp find(model, name, type) do
    case Enum.find(Datumo.Model.all_slices(model), fn {_, s} -> s.name == name end) do
      {_chapter, %Slice{type: ^type, status: :retired}} -> {:error, :retired_slice}
      {_chapter, %Slice{type: ^type} = slice} -> {:ok, warn_deprecated(slice)}
      _ -> {:error, :unknown_slice}
    end
  end

  defp warn_deprecated(%Slice{status: :deprecated, name: name} = slice) do
    key = {__MODULE__, :deprecated, name}

    unless :persistent_term.get(key, false) do
      :persistent_term.put(key, true)
      Logger.warning("#{inspect(name)} is deprecated#{Datumo.Model.Lifecycle.dates(slice)}")
    end

    slice
  end

  defp warn_deprecated(slice), do: slice

  defp authorize(identity, slice, actor) do
    cond do
      allowed?(identity, slice, actor) ->
        :ok

      slice.access == nil ->
        Logger.warning(
          "#{inspect(slice.name)} declares no `access`: it can't be called from outside"
        )

        {:error, :forbidden}

      identity == nil ->
        Logger.warning(
          "#{inspect(slice.name)}: the model names no `identity:` to check its access"
        )

        {:error, :forbidden}

      true ->
        {:error, :forbidden}
    end
  end

  @doc false
  def metadata(identity, %Slice{name: name}, actor) do
    %{
      "actor" => audit(identity, actor),
      "slice" => name,
      "correlation_id" => Ecto.UUID.generate()
    }
  end

  defp audit(_identity, :system), do: "system"

  defp audit(identity, actor) do
    if identity && Datumo.Exported.exported?(identity, :audit, 1),
      do: identity.audit(actor),
      else: nil
  end

  @doc false
  # The store itself, from what a model names (`Datumo.Available.Server`).
  def resolve_store(nil), do: raise(ArgumentError, "the model names no `store:`")

  def resolve_store(store) do
    case store do
      {module, function, args} when is_atom(module) and is_atom(function) ->
        {:ok, apply(module, function, args)}

      fun when is_function(fun, 0) ->
        {:ok, fun.()}

      store ->
        {:ok, store}
    end
  rescue
    e in RuntimeError ->
      Logger.error("the store isn't reachable: #{Exception.message(e)}")
      {:error, :store_unavailable}
  end

  # A store process that is down (the ledger restarting, the disk gone) exits
  # the caller; the caller gets an error instead. A decider or a read model
  # that raises still raises: that's a bug, not the store.
  defp with_store(name, fun) do
    fun.()
  catch
    :exit, reason ->
      Logger.error("#{inspect(name)}: the store isn't reachable: #{inspect(reason)}")
      {:error, :store_unavailable}
  end
end
