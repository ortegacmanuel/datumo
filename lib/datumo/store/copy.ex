defmodule Datumo.Store.Copy do
  @moduledoc """
  Copies every event of one store into another, empty one, in order (since
  0.7.45): to move an app to another store, and, once, to move the personal
  values old records hold in the clear into the vault (`adopt: true`). It is
  the one exception to "no store rewrites", run by `mix datumo.store.copy`
  with the app stopped, and checked event by event before anyone switches.

  What changes in the copy, and nothing else:

    * each event gets a new id and position (the store gives them), and its
      metadata keeps the old ones: `"copied_from" => %{"event_id",
      "store_position"}`, and `"recorded_at"` from the old store's time when
      it had none (Datumo writes it since 0.7.42);
    * with `adopt: true`, the personal values of the model's personal events
      go to the vault through `Datumo.Store.Personal` (unique ones claimed),
      and those events lose the tags the model no longer gives their type
      (the tags on a personal value). The values already in the vault stay
      as they are.

  The store's own events (FACT's genesis event) aren't copied: the new
  store has its own.

  Without `adopt: true`, a personal value in the clear stops the copy: it
  would stay in the clear.

  The report holds no personal data: counts by type, the types adopted, the
  tags dropped, the positions. Keep it as the copy's evidence.
  """

  alias Datumo.{Model, Store, Vault}
  alias Datumo.Store.Personal

  @chunk 500

  @doc """
  Copies `from` into `to`. Options: `:model` (the app's model module),
  `:personal` (the layer over `to`, `{Datumo.Store.Personal, model}`, when
  the model declares personal fields), `:adopt` (boolean).

  `{:ok, report}`, or `{:error, reason}` with nothing switched: the target
  may hold part of the copy, so start again from an empty one.
  """
  def run(from, to, opts) do
    model_module = Keyword.fetch!(opts, :model)
    model = model_module.__datumo_model__()
    personal = Model.personal(model)
    layer = Keyword.get(opts, :personal)
    adopt? = Keyword.get(opts, :adopt, false)
    tags = current_tags(model)

    with :ok <- empty(to),
         records = events(from),
         {:ok, plain} <- plain_types(records, personal, adopt?),
         :ok <- tags_known(plain, tags),
         :ok <- if(personal != %{} and layer == nil, do: {:error, :no_personal_layer}, else: :ok),
         plan = Enum.map(records, &event(&1, personal, plain, tags)),
         :ok <- write(plan, to, layer),
         :ok <- if(layer, do: Personal.reapply(model_module), else: :ok),
         copied = events(to),
         :ok <- check(records, copied, plan, personal, layer && Personal.vault(model_module)) do
      {:ok, report(records, copied, plan, plain, model)}
    end
  end

  @doc """
  Opens the FACT database at `from`, creates one at `to` (a path that
  mustn't exist) and runs `fun.(from_db, to_db)`. Both are closed when it
  returns or raises, so neither keeps its lock (since 0.7.47).

  FACT names a database after its folder, and the app opens it by that
  name: `to` must end in `from`'s name (`data/fact_db` →
  `data/copy/fact_db`), or this raises `ArgumentError` before creating
  anything. FACT also records `to`'s absolute path in it, so the copy can't
  be moved or renamed afterwards: point the app at it (its `:fact_path`, or
  a symlink at the old path).
  """
  def with_fact(from, to, fun) do
    # FACT works where it recorded the store, not where it's opened: a copy
    # read from elsewhere would read the original.
    with {:ok, recorded} <- Datumo.Store.Fact.recorded_path(from),
         false <- Datumo.Release.resolve(recorded) == Datumo.Release.resolve(from) do
      raise ArgumentError,
            "the store at #{from} was created at #{recorded}, and FACT works there: " <>
              "copy from #{recorded}"
    end

    {:ok, _} = Application.ensure_all_started(:fact)
    {:ok, from_db} = Fact.open(from)

    try do
      name = database_name(from_db, from)

      if Path.basename(Path.expand(to)) != name do
        raise ArgumentError,
              "the copy must be a folder named #{name}: FACT names a database after its " <>
                "folder, and the app opens it by that name " <>
                "(e.g. #{Path.join([Path.dirname(Path.expand(to)), "copy", name])})"
      end

      :ok = Datumo.Store.Fact.create(to)
      {:ok, to_db} = Fact.open(to)

      try do
        fun.(from_db, to_db)
      after
        Fact.close(to_db)
      end
    after
      Fact.close(from_db)
    end
  end

  defp database_name(db, path) do
    case Fact.Registry.get_context(db) do
      {:ok, %{database_name: name}} when is_binary(name) -> name
      _ -> Path.basename(path)
    end
  end

  defp empty(to) do
    if events(to) == [], do: :ok, else: {:error, :target_not_empty}
  end

  # The app's events: not the store's own (FACT starts each database with a
  # `Fact.Genesis` event; the new one has its own).
  defp events(store),
    do:
      Enum.reject(Store.read(store, :all), &String.starts_with?(&1["event_type"], "Elixir.Fact."))

  # The personal types with a value in the clear: adopted with `adopt: true`.
  defp plain_types(records, personal, adopt?) do
    plain =
      for %{"event_type" => type, "event_data" => data} <- records,
          fields = Map.get(personal, type, []),
          Enum.any?(fields, fn {f, _} -> plain?(data[to_string(f)]) end),
          uniq: true,
          do: type

    cond do
      plain == [] or adopt? -> {:ok, Enum.sort(plain)}
      true -> {:error, {:personal_in_the_clear, Enum.sort(plain)}}
    end
  end

  defp plain?(value), do: value not in [nil, ""] and not match?(%{"$personal" => _}, value)

  # An adopted type keeps the tags the model gives it now: a type whose tags
  # the model doesn't know (a type string with no `tags:`) would lose them all.
  defp tags_known(plain, tags) do
    case Enum.reject(plain, &Map.has_key?(tags, &1)) do
      [] -> :ok
      unknown -> {:error, {:tags_unknown, unknown}}
    end
  end

  # Each type's tag names, as the model gives them now.
  defp current_tags(model) do
    # A chapter's contract event as a type string says its tags (or none).
    contract =
      for {_, %{module: nil, tags: tags} = e} <- Model.contract_events(model),
          tags != nil,
          into: %{},
          do: {e.name, tags}

    shaped =
      for {type, %{tags: tags}} <- Datumo.Freeze.contracts(model),
          tags != nil,
          into: %{},
          do: {type, Map.keys(tags)}

    Map.merge(contract, shaped)
  end

  defp event(record, personal, plain, tags) do
    type = record["event_type"]
    adopted? = type in plain

    kept =
      if adopted?,
        do: Enum.filter(record["event_tags"], &(tag_name(&1) in Map.get(tags, type, []))),
        else: record["event_tags"]

    metadata =
      (record["event_metadata"] || %{})
      |> Map.put_new_lazy("recorded_at", fn -> recorded_at(record) end)
      |> Map.put("copied_from", %{
        "event_id" => record["event_id"],
        "store_position" => record["store_position"]
      })

    %{
      event: %{type: type, data: record["event_data"], tags: kept, metadata: metadata},
      personal?: Map.has_key?(personal, type),
      dropped: record["event_tags"] -- kept
    }
  end

  defp tag_name(tag), do: tag |> String.split(":", parts: 2) |> hd()

  defp recorded_at(%{"store_timestamp" => us}) when is_integer(us),
    do: us |> DateTime.from_unix!(:microsecond) |> DateTime.to_iso8601()

  defp recorded_at(_record), do: nil

  # In order, in chunks: personal events through the layer, the rest straight.
  defp write(plan, to, layer) do
    plan
    |> Enum.chunk_by(& &1.personal?)
    |> Enum.flat_map(&Enum.chunk_every(&1, @chunk))
    |> Enum.reduce_while(:ok, fn [first | _] = chunk, :ok ->
      store = if first.personal?, do: layer, else: to

      case Store.append(store, Enum.map(chunk, & &1.event), {:none, 0}) do
        {:ok, _} ->
          {:cont, :ok}

        {:error, reason} ->
          at = hd(chunk).event.metadata["copied_from"]["store_position"]
          {:halt, {:error, {:append_failed, at, reason}}}
      end
    end)
  end

  # Event by event: the same type, data, tags (but the dropped ones) and
  # order; each personal value the vault holds is the old one, or erased.
  defp check(records, copied, plan, personal, vault) do
    if length(records) != length(copied) do
      {:error, {:count, length(records), length(copied)}}
    else
      [records, copied, plan]
      |> Enum.zip()
      |> Enum.find_value(:ok, fn {old, new, step} ->
        case same?(old, new, step, personal, vault) do
          true -> nil
          false -> {:error, {:differs, old["store_position"], new["store_position"]}}
        end
      end)
    end
  end

  defp same?(old, new, step, personal, vault) do
    fields = Map.get(personal, old["event_type"], [])
    names = Enum.map(fields, &to_string(elem(&1, 0)))

    old["event_type"] == new["event_type"] and
      new["event_tags"] == step.event.tags and
      Map.drop(old["event_data"], names) == Map.drop(new["event_data"], names) and
      new["event_metadata"]["copied_from"]["event_id"] == old["event_id"] and
      Enum.all?(fields, fn {f, o} ->
        f = to_string(f)
        old_value = old["event_data"][f]
        new_value = new["event_data"][f]
        same_value?(old_value, new_value, vault) or forgotten_unheld?(old_value, new_value, o)
      end)
  end

  # A value whose subject is found by the value itself, that nobody held:
  # forgotten on the way in (`Datumo.Store.Personal`).
  defp forgotten_unheld?(old, new, %{subject: {_, _}, forgotten: forgotten}),
    do: plain?(old) and new == forgotten

  defp forgotten_unheld?(_old, _new, _opts), do: false

  defp same_value?(same, same, _vault), do: true

  defp same_value?(old, %{"$personal" => ref}, vault) when vault != nil do
    case Vault.fetch(vault, [ref]) do
      %{^ref => ^old} -> true
      # Erased since (the ledger said so).
      found -> not Map.has_key?(found, ref)
    end
  end

  defp same_value?(_old, _new, _vault), do: false

  # By type and field: values found by their own value, held by nobody.
  defp forgotten_unheld(records, copied, model) do
    personal = Model.personal(model)

    Enum.zip(records, copied)
    |> Enum.flat_map(fn {old, new} ->
      for {f, %{subject: {_, _}} = o} <- Map.get(personal, old["event_type"], []),
          f = to_string(f),
          forgotten_unheld?(old["event_data"][f], new["event_data"][f], o),
          do: {old["event_type"], f}
    end)
    |> Enum.frequencies()
    |> Enum.map(fn {{type, field}, n} -> %{"type" => type, "field" => field, "events" => n} end)
    |> Enum.sort_by(&{&1["type"], &1["field"]})
  end

  defp report(records, copied, plan, plain, model) do
    %{
      "datumo_store_copy" => 1,
      "copied" => length(copied),
      "by_type" => Enum.frequencies_by(records, & &1["event_type"]),
      "adopted" => plain,
      "forgotten_unheld" => forgotten_unheld(records, copied, model),
      "dropped_tags" =>
        plan
        |> Enum.flat_map(fn step -> Enum.map(step.dropped, &{step.event.type, tag_name(&1)}) end)
        |> Enum.frequencies()
        |> Enum.map(fn {{type, tag}, n} -> %{"type" => type, "tag" => tag, "events" => n} end)
        |> Enum.sort_by(&{&1["type"], &1["tag"]}),
      "from_last_position" => records |> List.last() |> then(&(&1 && &1["store_position"])),
      "to_last_position" => copied |> List.last() |> then(&(&1 && &1["store_position"])),
      "model" => model.name
    }
  end
end
