defmodule Datumo.Store.Personal do
  @moduledoc """
  The store under a model's personal data (since 0.7.40): a `Datumo.Store`
  that wraps another and keeps the fields the model declares `personal:` out
  of it. Started by `Datumo.App`:

      {Datumo.App,
       model: Library.Model,
       store: &Library.Application.fact_db/0,
       personal: [
         vault: {Datumo.Vault.Files, path: "/opt/library/data/vault"},
         secret: {:env, "LIBRARY_VAULT_SECRET"}
       ]}

  From then on the model's `execute/3`, `read/3` and `lookup/2`, and the
  app's processors, go through it; nothing else in the app changes.
  `Datumo.Decide` refuses to write an event with personal fields to a store
  that isn't this one, so a value never reaches the events by mistake.

  * **Append**: each personal value goes to the vault as pending, the event
    gets `%{"$personal" => ref}` instead, and a `unique: true` value is
    claimed for its subject first: another subject's claim refuses the
    append with `{:error, :<field>_taken}` (`:correo_taken`), nothing
    written. After the inner append the values are committed; a failed
    append releases its new claims and leaves the values pending, for the
    sweeper.
  * **Read and subscribe** put the values back. A value that was erased
    reads as the field's `forgotten:` value.
  * `lookup/3`: who holds a unique value (sign-in by email).
  * `erase/3`: forgets a subject's values for a purpose. The erasure
    pack's automation calls it (`datumo_erasure`). With `ledger:`
    (`Datumo.Ledger`, since 0.7.42) each erasure is recorded outside the
    backups and done again when the layer starts, before the app serves.

  `secret:` keys every hash the vault files by (subjects, unique values):
  a binary of 32 bytes or more, or `{:env, "NAME"}`. Keep it out of the
  vault's backups; changing it orphans every claim.
  """

  @behaviour Datumo.Store
  use GenServer

  require Logger

  alias Datumo.Vault

  @sweep_every 60_000
  @pending_for 300_000

  ## Starting

  def child_spec(opts),
    do: %{
      id: {__MODULE__, Keyword.fetch!(opts, :model)},
      start: {__MODULE__, :start_link, [opts]}
    }

  @doc """
  Starts the layer for `:model` over `:inner` (a store, or a function that
  returns one), with `:vault` (`{adapter, opts}`) and `:secret`.
  """
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @doc "The store a model's slices use: the layer when it runs, `store` otherwise."
  def over(model, store) do
    if :persistent_term.get({__MODULE__, model}, nil), do: {__MODULE__, model}, else: store
  end

  @doc "Whether a store keeps personal values out of the events."
  def protects?({__MODULE__, _}), do: true
  def protects?(_store), do: false

  @impl GenServer
  def init(opts) do
    Process.flag(:sensitive, true)
    model = Keyword.fetch!(opts, :model)
    {adapter, vault_opts} = Keyword.fetch!(opts, :vault)
    {:ok, pid} = adapter.start_link(vault_opts)
    vault = {adapter, pid}
    personal = Datumo.Model.personal(model.__datumo_model__())

    ledger =
      case Keyword.get(opts, :ledger) do
        nil ->
          nil

        {ledger_adapter, ledger_opts} ->
          {:ok, ledger_pid} = ledger_adapter.start_link(ledger_opts)
          {ledger_adapter, ledger_pid}
      end

    # Before anything reads: what was erased stays erased after a restore,
    # and what was restricted stays restricted.
    if ledger, do: replay(vault, ledger)

    restricted = :ets.new(:datumo_restricted, [:set, :public, read_concurrency: true])
    :ets.insert(restricted, for(pair <- Vault.restrictions(vault), do: {pair}))

    :persistent_term.put({__MODULE__, model}, %{
      inner: Keyword.fetch!(opts, :inner),
      vault: vault,
      ledger: ledger,
      restricted: restricted,
      secret: secret!(Keyword.fetch!(opts, :secret)),
      personal: personal,
      unique: namespaces(personal)
    })

    Process.send_after(self(), :sweep, @sweep_every)
    {:ok, %{model: model, reconciled: false}}
  end

  @impl GenServer
  def handle_info(:sweep, %{model: model} = state) do
    c = config(model)
    # A crash between the inner append and the commit leaves an event whose
    # values are pending: the first sweep after a start commits them first.
    unless state.reconciled, do: reconcile(c)
    Vault.sweep(c.vault, @pending_for)
    Process.send_after(self(), :sweep, @sweep_every)
    {:noreply, %{state | reconciled: true}}
  end

  @impl GenServer
  def terminate(_reason, %{model: model}), do: :persistent_term.erase({__MODULE__, model})

  @doc false
  def reconcile(model) when is_atom(model), do: reconcile(config(model))

  def reconcile(c) do
    types = Map.keys(c.personal)

    if types != [] do
      refs =
        for %{"event_data" => data} <- Datumo.Store.read(inner(c), Datumo.Query.types(types)),
            %{"$personal" => ref} <- Map.values(data),
            do: ref

      refs |> Enum.chunk_every(500) |> Enum.each(&Vault.commit(c.vault, &1))
    end

    :ok
  end

  @doc """
  Applies the ledger's erasures and restrictions again, as on start: after
  `Datumo.Store.Copy` moved old values into the vault, those of a subject
  erased since are erased again. `:ok` without a ledger.
  """
  def reapply(model) do
    c = config(model)
    if c.ledger, do: replay(c.vault, c.ledger)
    :ets.delete_all_objects(c.restricted)
    :ets.insert(c.restricted, for(pair <- Vault.restrictions(c.vault), do: {pair}))
    :ok
  end

  @doc false
  # The layer's vault, for `Datumo.Store.Copy`'s check.
  def vault(model), do: config(model).vault

  defp replay(vault, ledger) do
    entries = Datumo.Ledger.entries(ledger)

    for %{"subject" => key, "purpose" => purpose} = entry <- entries do
      case entry["kind"] do
        "restrict" -> Vault.restrict(vault, key, purpose)
        _erase -> Vault.erase(vault, key, if(purpose == "all", do: :all, else: purpose))
      end
    end

    if entries != [],
      do:
        Logger.info(
          "Datumo.Store.Personal: #{length(entries)} erasure(s) and restriction(s) " <>
            "from the ledger applied again"
        )
  end

  defp secret!({:env, name}), do: secret!(System.fetch_env!(name))

  defp secret!(secret) when is_binary(secret) and byte_size(secret) >= 32, do: secret

  defp secret!(_secret),
    do: raise(ArgumentError, "the vault's `secret:` is a binary of 32 bytes or more")

  # %{field => [ns]}: a unique value's namespace is its subject and field.
  defp namespaces(personal) do
    for {_type, fields} <- personal, {field, %{unique: true} = o} <- fields, reduce: %{} do
      acc ->
        Map.update(acc, field, [ns(o.subject, field)], &Enum.uniq([ns(o.subject, field) | &1]))
    end
  end

  defp ns(subject, field), do: "#{subject}.#{field}"

  @doc """
  The store a read model reads with: the layer, allowed the restricted
  values of `purposes` (its `reads_purposes:`), when the layer runs and
  `purposes` isn't empty; `store` as it is otherwise.
  """
  def for_purposes({__MODULE__, model}, [_ | _] = purposes) when is_atom(model),
    do: {__MODULE__, {model, Enum.map(purposes, &to_string/1)}}

  def for_purposes(store, _purposes), do: store

  # A store ref: the model, or the model and the purposes it may read restricted.
  defp target({model, purposes}) when is_atom(model) and is_list(purposes), do: {model, purposes}
  defp target(model) when is_atom(model), do: {model, []}

  defp config(model) do
    :persistent_term.get({__MODULE__, model}, nil) ||
      raise ArgumentError,
            "#{inspect(model)}'s personal data layer isn't running: start `Datumo.App` with `personal:`"
  end

  defp inner(%{inner: fun}) when is_function(fun, 0), do: fun.()
  defp inner(%{inner: store}), do: store

  ## Lookup and erasure

  @doc """
  The subject holding a unique value: `lookup(Library.Model, :email,
  "a@example.com")` gives `{:ok, "u1"}` or `:error`. When several subjects
  declare the field unique, name which: `{:user_id, :email}`.
  """
  def lookup(model, field, value) do
    c = config(model)

    ns =
      case field do
        {subject, f} ->
          ns(subject, f)

        f ->
          case Map.get(c.unique, f, []) do
            [one] ->
              one

            [] ->
              raise ArgumentError, "no event declares #{inspect(f)} unique"

            many ->
              raise ArgumentError,
                    "#{inspect(f)} is unique for #{Enum.join(many, ", ")}: name the subject, {subject, field}"
          end
      end

    Vault.lookup(c.vault, ns, digest(c, normalize(value)))
  end

  @doc """
  Forgets `subject`'s values for `purpose` (an atom, or `:all`): they read
  as their fields' `forgotten:` value from now on, and their unique claims
  are released. Idempotent. With a ledger (`Datumo.Ledger`), the erasure
  is written there first, and done again whenever the layer starts.
  """
  def erase(model, subject, purpose) do
    c = config(model)
    key = digest(c, to_string(subject))
    purpose = if purpose == :all, do: :all, else: to_string(purpose)
    record(c, "erase", key, purpose)
    :ok = Vault.erase(c.vault, key, purpose)

    if purpose == :all,
      do: :ets.match_delete(c.restricted, {{key, :_}}),
      else: :ets.delete(c.restricted, {key, purpose})

    :ok
  end

  @doc """
  Restricts `subject`'s values for `purpose` (GDPR Art. 18), until they're
  erased: they read as their fields' `forgotten:` value except to the read
  models that declare the purpose (`read_model Mod, reads_purposes:
  [:contracts]`). Deciders, processors, subscriptions and every other view
  don't see them. Idempotent; with a ledger, kept through restores too.
  """
  def restrict(model, subject, purpose) when purpose != :all do
    c = config(model)
    key = digest(c, to_string(subject))
    purpose = to_string(purpose)
    record(c, "restrict", key, purpose)
    :ok = Vault.restrict(c.vault, key, purpose)
    :ets.insert(c.restricted, {{key, purpose}})
    :ok
  end

  defp record(%{ledger: nil}, _kind, _key, _purpose), do: :ok

  defp record(c, kind, key, purpose),
    do:
      :ok =
        Datumo.Ledger.append(c.ledger, %{
          "kind" => kind,
          "subject" => key,
          "purpose" => to_string(purpose),
          "at" => DateTime.utc_now() |> DateTime.to_iso8601()
        })

  defp digest(c, text),
    do: :crypto.mac(:hmac, :sha256, c.secret, text) |> Base.url_encode64(padding: false)

  defp normalize(value), do: value |> to_string() |> String.trim() |> String.downcase()

  ## The store

  @impl Datumo.Store
  def append(ref, events, condition) do
    {model, _purposes} = target(ref)
    c = config(model)

    with {:ok, events, entries, claims} <- extract(c, events),
         :ok <- Vault.put(c.vault, entries),
         {:ok, new} <- claim(c, claims, []) do
      case Datumo.Store.append(inner(c), events, condition) do
        {:ok, _} = ok ->
          Vault.commit(c.vault, Enum.map(entries, & &1.ref))
          ok

        error ->
          release(c, new)
          error
      end
    end
  end

  defp extract(c, events) do
    Enum.reduce_while(events, {:ok, [], [], []}, fn event, {:ok, evs, entries, claims} ->
      case Map.get(c.personal, event.type) do
        nil ->
          {:cont, {:ok, [event | evs], entries, claims}}

        fields ->
          case swap(c, event, fields, claims) do
            {:ok, event, e, cl} -> {:cont, {:ok, [event | evs], entries ++ e, claims ++ cl}}
            error -> {:halt, error}
          end
      end
    end)
    |> case do
      {:ok, evs, entries, claims} -> {:ok, Enum.reverse(evs), entries, claims}
      error -> error
    end
  end

  # `earlier`: the claims this append makes before this event, so a subject
  # found by its value finds one registered in the same append.
  defp swap(c, event, fields, earlier) do
    data = Map.new(event.data, fn {k, v} -> {to_string(k), v} end)

    Enum.reduce_while(fields, {:ok, %{event | data: data}, [], []}, fn {field, o},
                                                                       {:ok, ev, entries, claims} ->
      value = ev.data[to_string(field)]
      subject = subject(c, o.subject, ev.data, value, earlier ++ claims)

      cond do
        value in [nil, ""] ->
          {:cont, {:ok, ev, entries, claims}}

        # In the vault already (a copy of a store, `Datumo.Store.Copy`).
        match?(%{"$personal" => _}, value) ->
          {:cont, {:ok, ev, entries, claims}}

        # Found by the value, held by nobody: forgotten, never stored.
        match?({_, _}, o.subject) and subject == nil ->
          {:cont, {:ok, put_in(ev.data[to_string(field)], o.forgotten), entries, claims}}

        subject in [nil, ""] ->
          {:halt, {:error, {:no_subject, event.type, field}}}

        true ->
          ref = "#{digest(c, to_string(subject))}.#{o.purpose}.#{random()}"
          ev = put_in(ev.data[to_string(field)], %{"$personal" => ref})

          claims =
            if o[:unique],
              do:
                claims ++
                  [
                    {field, ns(o.subject, field), digest(c, normalize(value)), to_string(subject),
                     ref}
                  ],
              else: claims

          {:cont, {:ok, ev, entries ++ [%{ref: ref, value: value}], claims}}
      end
    end)
  end

  defp random, do: :crypto.strong_rand_bytes(12) |> Base.url_encode64(padding: false)

  # Whose a value is: the subject field's value, or, for `{subject, field}`,
  # whoever holds the value as their unique field (since 0.7.46).
  defp subject(c, {subject_field, field}, _data, value, claims) when is_binary(value) do
    ns = ns(subject_field, field)
    digest = digest(c, normalize(value))

    Enum.find_value(claims, fn
      {_, ^ns, ^digest, subject, _ref} -> subject
      _ -> nil
    end) ||
      case Vault.lookup(c.vault, ns, digest) do
        {:ok, subject} -> subject
        :error -> nil
      end
  end

  defp subject(_c, {_, _}, _data, _value, _claims), do: nil
  defp subject(_c, field, data, _value, _claims), do: data[to_string(field)]

  # Claims in order; the first taken one releases those this append made.
  defp claim(_c, [], new), do: {:ok, new}

  defp claim(c, [{field, ns, digest, subject, ref} | rest], new) do
    case Vault.claim(c.vault, ns, digest, subject, ref) do
      {:ok, :new} ->
        claim(c, rest, [{ns, digest} | new])

      {:ok, :held} ->
        claim(c, rest, new)

      {:error, :taken} ->
        release(c, new)
        {:error, :"#{field}_taken"}
    end
  end

  defp release(c, new),
    do: Enum.each(new, fn {ns, digest} -> Vault.release(c.vault, ns, digest) end)

  @impl Datumo.Store
  def read(ref, query) do
    {model, purposes} = target(ref)
    c = config(model)
    c |> inner() |> Datumo.Store.read(query) |> resolve(c, purposes)
  end

  @impl Datumo.Store
  def subscribe(ref, query) do
    {model, purposes} = target(ref)
    c = config(model)
    caller = self()
    ack = make_ref()

    {:ok, _pid} =
      Task.start(fn ->
        Process.flag(:sensitive, true)
        result = Datumo.Store.subscribe(inner(c), query)
        send(caller, {ack, result})
        if result == :ok, do: relay(caller, Process.monitor(caller), model, purposes)
      end)

    receive do
      {^ack, result} -> result
    after
      5_000 -> {:error, :timeout}
    end
  end

  defp relay(caller, monitor, model, purposes) do
    receive do
      {:datumo_event, record} ->
        [record] = resolve([record], config(model), purposes)
        send(caller, {:datumo_event, record})
        relay(caller, monitor, model, purposes)

      {:DOWN, ^monitor, :process, _, _} ->
        :ok
    end
  end

  # The values back in the records; an erased one is its field's forgotten
  # value, and so is a restricted one, unless the reader may read its purpose.
  defp resolve(records, c, purposes) do
    refs =
      for %{"event_type" => type, "event_data" => data} <- records,
          {field, _} <- Map.get(c.personal, type, []),
          %{"$personal" => ref} <- [data[to_string(field)]],
          readable?(c, ref, purposes),
          do: ref

    values = Vault.fetch(c.vault, refs)

    Enum.map(records, fn %{"event_type" => type} = record ->
      case Map.get(c.personal, type) do
        nil ->
          record

        fields ->
          Enum.reduce(fields, record, fn {field, o}, acc ->
            case acc["event_data"][to_string(field)] do
              %{"$personal" => ref} ->
                put_in(acc, ["event_data", to_string(field)], Map.get(values, ref, o.forgotten))

              _ ->
                acc
            end
          end)
      end
    end)
  end

  defp readable?(c, ref, purposes) do
    {key, purpose} = Vault.split_ref(ref)
    purpose in purposes or not :ets.member(c.restricted, {key, purpose})
  end
end
