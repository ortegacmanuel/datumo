defmodule Datumo.Freeze do
  @moduledoc """
  Deployed events don't change. The lock file records each deployed event's
  contract, and `Datumo.Rules.FrozenEvents` refuses any change to it.

  An event's **contract** is what reaches the store, and nothing else:

    * its **type** (`type: "PlotRegistered"`), its identity;
    * its **field names**: every field of every struct with that type, a
      union (two structs may share a type, each with a subset);
    * its **tags**, each with its **path** (`region: [:address, "regionId"]`),
      every path any of its structs uses.

  and, where the model declares them (`event CourseOpened, fields:
  [capacity: :integer]`), its **field types** (since 0.7.91): a deployed
  field never changes type, not even to a wider one. A lock written before
  0.7.91 has none; the next `mix datumo.freeze` records them, and a type the
  model declares for the first time is recorded, not refused.

  The module's name, folder, docs and functions aren't part of it: renaming
  or moving an event module changes nothing in the store.

  A retired event whose struct is kept (`retired Module, because: …`, or one
  a retired slice `produces`) is checked like any other: its struct can't
  change either. A type the model knows only by a string (in
  `produced_elsewhere`, or `retired "X"` once the struct is gone) has no shape
  to check here: it only has to stay known, unless its `retired` line says
  its `fields:` and `tags:` (since 0.7.46, to adopt its personal values),
  which are then checked like a struct's.

  ## The lock

  `priv/datumo/events.lock.json`, committed:

      {
        "datumo_events_lock": 1,
        "events": {
          "PlotRegistered": {
            "fields": ["address", "owner_id", "plot_id", "registered_at"],
            "frozen": "2026-12-09",
            "tags": {"owner": ["owner_id"], "plot": ["plot_id"], "region": ["address[\\"regionId\\"]"]},
            "types": {"address": "map", "owner_id": "string", "plot_id": "string", "registered_at": "utc_datetime"}
          }
        }
      }

  A path reads as Elixir access: `owner_id` is the field, `address.city` an
  atom key inside it, `address["regionId"]` a string key. An entry whose
  `fields` and `tags` are `null` is a type frozen without a struct: only its
  name is checked.

  Entries are never changed or removed: the lock is the history of what was
  deployed. `mix datumo.freeze` adds the types that aren't in it yet.
  """

  alias Datumo.Model
  alias Datumo.Model.Slice

  @default_lock "priv/datumo/events.lock.json"

  @type contract :: %{
          optional(:types) => %{String.t() => String.t()} | nil,
          fields: [String.t()] | nil,
          tags: %{String.t() => [String.t()]} | nil
        }
  @type entry :: %{
          fields: [String.t()] | nil,
          tags: %{String.t() => [String.t()]} | nil,
          frozen: String.t()
        }
  @type lock :: %{String.t() => entry()}

  @doc "Where the lock lives, relative to the app's root, unless configured."
  def default_lock, do: @default_lock

  @doc """
  The contract of every event the model knows, by type: the shape of those a
  struct carries (produced by a slice, live or retired, or `retired` by
  module), `%{fields: nil, tags: nil}` for those only named by a string
  (`produced_elsewhere`, `retired "X"`).
  """
  @spec contracts(Model.t()) :: %{String.t() => contract()}
  def contracts(%Model{} = model) do
    modules =
      (for(
         {_, %Slice{} = s} <- Model.all_slices(model),
         %{module: m} <- s.produces,
         is_atom(m) and m != nil,
         do: m
       ) ++
         for(%{module: m} <- model.retired, is_atom(m) and m != nil, do: m))
      |> Enum.uniq()

    # A retired type string that says its shape (since 0.7.46): compared
    # with the lock like a struct's.
    declared =
      for %{module: nil, fields: [_ | _] = fields} = r <- model.retired,
          do:
            {r.type,
             with_types(
               %{
                 fields: fields |> Enum.map(&to_string(elem(&1, 0))) |> Enum.sort(),
                 tags: Enum.group_by(r.paths, &to_string(elem(&1, 0)), &path(elem(&1, 1)))
               },
               types(fields)
             )}

    declared_types = declared_types(model)

    shaped =
      modules
      |> Enum.map(&contract_of(&1, Map.get(declared_types, &1)))
      |> Kernel.++(declared)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {type, contracts} -> {type, union(contracts)} end)

    named =
      for type <- model.produced_elsewhere ++ Enum.map(model.retired, & &1.type),
          into: %{},
          do: {type, %{fields: nil, tags: nil}}

    personal = Model.personal(model)
    adopted = MapSet.new(model.personal_adopted, & &1.type)

    shaped =
      Map.new(shaped, fn {type, contract} ->
        fields = personal |> Map.get(type, []) |> Enum.map(&to_string(elem(&1, 0))) |> Enum.sort()

        adopted? = MapSet.member?(adopted, type)

        {type,
         if(fields == [] and not adopted?,
           do: contract,
           else: contract |> Map.put(:personal, fields) |> Map.put(:adopted, adopted?)
         )}
      end)

    Map.merge(named, shaped)
  end

  # `%{module => [{field, type}]}`: the `fields:` the model declares for the
  # events its slices produce.
  defp declared_types(model) do
    for {_, %Slice{} = s} <- Model.all_slices(model),
        %{module: m, fields: [_ | _] = fields} <- s.produces,
        is_atom(m) and m != nil,
        into: %{},
        do: {m, fields}
  end

  defp with_types(contract, nil), do: contract
  defp with_types(contract, types), do: Map.put(contract, :types, types)

  defp types(nil), do: nil

  defp types(fields),
    do: Map.new(fields, fn {f, t} -> {to_string(f), Model.field_type_name(t)} end)

  defp contract_of(module, declared) do
    impl = Module.concat(Datumo.Event, module)
    spec = impl.spec()

    fields =
      module.__struct__()
      |> Map.from_struct()
      |> Map.keys()
      |> Enum.map(&to_string/1)

    tags =
      spec
      |> Map.get(:paths, [])
      |> Enum.group_by(&to_string(elem(&1, 0)), &path(elem(&1, 1)))

    {spec.type, with_types(%{fields: fields, tags: tags}, types(declared))}
  end

  defp union(contracts) do
    types =
      contracts
      |> Enum.map(&Map.get(&1, :types))
      |> Enum.reject(&is_nil/1)
      |> Enum.reverse()
      |> Enum.reduce(nil, fn t, acc -> Map.merge(t, acc || %{}) end)

    with_types(
      %{
        fields: contracts |> Enum.flat_map(& &1.fields) |> Enum.uniq() |> Enum.sort(),
        tags:
          contracts
          |> Enum.map(& &1.tags)
          |> Enum.reduce(%{}, &Map.merge(&2, &1, fn _name, a, b -> a ++ b end))
          |> Map.new(fn {name, paths} -> {name, paths |> Enum.uniq() |> Enum.sort()} end)
      },
      types
    )
  end

  @doc """
  A tag's path as the lock writes it: `owner_id`, `address.city`,
  `address["regionId"]`, `lots.lot_id` (through a list, the same).
  """
  def path([field | rest]) do
    Enum.reduce(rest, to_string(field), fn
      key, acc when is_atom(key) -> acc <> "." <> Atom.to_string(key)
      key, acc -> acc <> "[" <> inspect(key) <> "]"
    end)
  end

  ## Comparing

  @doc """
  What changed in deployed events: for each type in `lock` whose contract
  differs, `{type, message}`. A type in the model and not in the lock is new,
  not a change.
  """
  @spec breaches(%{String.t() => contract()}, lock()) :: [{String.t(), String.t()}]
  def breaches(contracts, lock) do
    for {type, frozen} <- Enum.sort(lock),
        changes = changes(Map.get(contracts, type), frozen),
        changes != [] do
      {type, message(type, frozen, changes)}
    end
  end

  @doc """
  The deployed types (in `lock`) that gained personal fields the model hasn't
  adopted yet (no `personal_adopted`): what `mix datumo.store.copy
  --adopt-personal` records, whether or not the store holds any of their
  events (since 0.7.47; with none, there's nothing in the clear to move).
  """
  @spec unadopted(%{String.t() => contract()}, lock()) :: [String.t()]
  def unadopted(contracts, lock) do
    for {type, frozen} <- Enum.sort(lock),
        current = Map.get(contracts, type),
        is_map(current) and current.fields != nil and frozen.fields != nil,
        not Map.get(current, :adopted, false),
        Map.get(current, :personal, []) -- (Map.get(frozen, :personal) || []) != [],
        do: type
  end

  defp changes(nil, _frozen), do: [:gone]
  defp changes(%{fields: nil}, _frozen), do: []
  defp changes(_current, %{fields: nil}), do: []

  defp changes(current, frozen) do
    fields =
      Enum.map(frozen.fields -- current.fields, &{:field, &1, :removed}) ++
        Enum.map(current.fields -- frozen.fields, &{:field, &1, :added})

    frozen_tags = frozen.tags || %{}
    current_tags = current.tags || %{}

    tags =
      for name <- Enum.sort(Enum.uniq(Map.keys(frozen_tags) ++ Map.keys(current_tags))),
          change <- tag_change(name, Map.get(frozen_tags, name), Map.get(current_tags, name)),
          do: change

    # Personal fields (since 0.7.45; an entry without them had none). A
    # deployed type gains one only once its old records were adopted
    # (`personal_adopted`), and may then drop the tags on it.
    was = Map.get(frozen, :personal) || []
    now = Map.get(current, :personal, [])
    gained = now -- was
    adopted = Map.get(current, :adopted, false)

    # Adopted, the copy dropped them; not yet, they go with the adoption.
    tags =
      if adopted,
        do: Enum.reject(tags, &tag_on?(&1, gained)),
        else:
          Enum.map(tags, fn change ->
            if tag_on?(change, gained), do: {:personal_tag, change}, else: change
          end)

    personal =
      if(adopted, do: [], else: Enum.map(gained, &{:personal, &1, :added})) ++
        Enum.map(was -- now, &{:personal, &1, :removed})

    fields ++ tags ++ personal ++ type_changes(Map.get(frozen, :types), Map.get(current, :types))
  end

  # A field's type, where both the lock and the model say it.
  defp type_changes(nil, _now), do: []
  defp type_changes(_was, nil), do: []

  defp type_changes(was, now) do
    for {field, type} <- Enum.sort(was),
        new = Map.get(now, field),
        new != nil and new != type,
        do: {:type, field, type, new}
  end

  defp tag_on?({:tag, _name, {:removed, paths}}, fields),
    do: Enum.all?(paths, fn path -> head(path) in fields end)

  defp tag_on?(_change, _fields), do: false

  defp head(path), do: path |> String.split(~r/[.\[]/, parts: 2) |> hd()

  defp tag_change(_name, same, same), do: []
  defp tag_change(name, nil, paths), do: [{:tag, name, {:added, paths}}]
  defp tag_change(name, paths, nil), do: [{:tag, name, {:removed, paths}}]
  defp tag_change(name, was, now), do: [{:tag, name, {:moved, was, now}}]

  defp message(type, frozen, [:gone]) do
    "#{type} is deployed and frozen (since #{frozen.frozen}), but the model no longer " <>
      "knows it. Its facts stay in the store: keep the type in the model, in " <>
      "`produced_elsewhere` if another system produces it, or retire it:\n" <>
      "  retired #{inspect(type)}, because: :fields | :tags | :meaning | :dropped"
  end

  defp message(type, frozen, changes) do
    adoption? =
      Enum.any?(changes, &match?({:personal, _, :added}, &1)) and
        Enum.all?(
          changes,
          &(match?({:personal, _, :added}, &1) or match?({:personal_tag, _}, &1))
        )

    if adoption? do
      fields = for {:personal, f, :added} <- changes, do: ":#{f}"
      tags = for {:personal_tag, {:tag, name, _}} <- changes, do: inspect(name)

      "#{type} is deployed and frozen (since #{frozen.frozen}), and #{Enum.join(fields, ", ")} is now personal" <>
        if(tags != [], do: " (its tag #{Enum.join(tags, ", ")} goes)", else: "") <>
        ". Its old records hold the values in the clear: move them into the vault with " <>
        "`mix datumo.store.copy --adopt-personal`, which records `personal_adopted " <>
        "#{inspect(type)}` in the model."
    else
      changes =
        Enum.map(changes, fn
          {:personal_tag, change} -> change
          change -> change
        end)

      plain_message(type, frozen, changes)
    end
  end

  defp plain_message(type, frozen, changes) do
    because = if Enum.all?(changes, &(elem(&1, 0) == :tag)), do: :tags, else: :fields

    "#{type} is deployed and frozen (since #{frozen.frozen}):\n" <>
      Enum.map_join(changes, "\n", &("  " <> describe(&1))) <>
      "\nEither undo the change, or record the new fact as a new event (and usually " <>
      "a new slice, with a new type) and retire this one in the model:\n" <>
      "  retired #{inspect(type)}, because: #{inspect(because)}"
  end

  defp describe({:field, name, :removed}), do: "field :#{name} removed"
  defp describe({:field, name, :added}), do: "field :#{name} added"

  defp describe({:type, name, was, now}),
    do: "field :#{name} was #{was}, now #{now} (a deployed field keeps its type)"

  defp describe({:personal, name, :added}),
    do: "field :#{name} now personal (its old records hold it in the clear)"

  defp describe({:personal, name, :removed}),
    do: "field :#{name} no longer personal (its old records hold it in the vault)"

  defp describe({:tag, name, {:added, paths}}),
    do: "tag #{inspect(name)} added (#{Enum.join(paths, ", ")})"

  defp describe({:tag, name, {:removed, paths}}),
    do: "tag #{inspect(name)} removed (was #{Enum.join(paths, ", ")})"

  defp describe({:tag, name, {:moved, was, now}}),
    do: "tag #{inspect(name)} now from #{Enum.join(now, ", ")} (was #{Enum.join(was, ", ")})"

  ## Freezing

  @doc """
  The lock with every type of `contracts` that isn't in it yet, frozen on
  `date`, and the types it added. Existing entries are kept as they are, but
  for one: a type frozen by name only (`produced_elsewhere` then) that a
  slice now produces gets its shape, frozen on `date`, and counts as added.
  """
  @spec freeze(lock(), %{String.t() => contract()}, Date.t()) :: {lock(), [String.t()]}
  def freeze(lock, contracts, %Date{} = date) do
    new =
      contracts
      |> Enum.filter(fn {type, contract} ->
        case lock do
          %{^type => %{fields: nil}} -> contract.fields != nil
          %{^type => _} -> false
          _ -> true
        end
      end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()

    added =
      Map.new(new, fn type ->
        contract = contracts[type]

        {type,
         contract
         |> Map.take([:fields, :tags, :personal, :types])
         |> Map.reject(fn {k, v} ->
           (k == :personal and v == []) or (k == :types and v == nil)
         end)
         |> Map.put(:frozen, Date.to_iso8601(date))}
      end)

    {lock |> Map.merge(added) |> record_types(contracts), new}
  end

  # An entry frozen before 0.7.91 (or before the model declared its fields)
  # takes the types the model declares now: recorded, not refused. Types it
  # has are never changed.
  defp record_types(lock, contracts) do
    Map.new(lock, fn {type, entry} ->
      case {Map.get(entry, :types), contracts[type]} do
        {nil, %{types: %{} = types}} when entry.fields != nil ->
          {type, Map.put(entry, :types, types)}

        _ ->
          {type, entry}
      end
    end)
  end

  @doc """
  The types `freeze/3` would give field types they don't have in `lock` yet:
  entries frozen before the model declared them.
  """
  @spec untyped(lock(), %{String.t() => contract()}) :: [String.t()]
  def untyped(lock, contracts) do
    for {type, entry} <- Enum.sort(lock),
        entry.fields != nil,
        Map.get(entry, :types) == nil,
        match?(%{types: %{}}, contracts[type]),
        do: type
  end

  ## The retired events

  @doc """
  The model's retired events counted by reason: `%{fields: n, tags: n,
  meaning: n, dropped: n}`, and the list, oldest declaration first.
  """
  def report(%Model{retired: retired}) do
    counts =
      Map.merge(
        %{fields: 0, tags: 0, meaning: 0, dropped: 0},
        Enum.frequencies_by(retired, & &1.because)
      )

    {counts, retired}
  end

  ## The file

  @doc "Reads the lock; `nil` when there's no file."
  @spec read(Path.t()) :: lock() | nil
  def read(file) do
    if File.exists?(file), do: file |> File.read!() |> Jason.decode!() |> from_json(file)
  end

  defp from_json(%{"datumo_events_lock" => 1, "events" => events}, _file) do
    Map.new(events, fn {type, entry} ->
      {type,
       %{
         fields: entry["fields"],
         tags: entry["tags"],
         frozen: entry["frozen"] || raise(ArgumentError, "#{type}: no `frozen` date")
       }
       |> then(&if(entry["personal"], do: Map.put(&1, :personal, entry["personal"]), else: &1))
       |> then(&if(entry["types"], do: Map.put(&1, :types, entry["types"]), else: &1))}
    end)
  end

  defp from_json(_json, file),
    do: raise(ArgumentError, "#{file} isn't a Datumo events lock (version 1)")

  @doc "Writes the lock, sorted, so its diff reads as a diff of contracts."
  @spec write(Path.t(), lock()) :: :ok
  def write(file, lock) do
    events =
      for {type, entry} <- Enum.sort(lock) do
        tags =
          entry.tags &&
            Jason.OrderedObject.new(for {name, paths} <- Enum.sort(entry.tags), do: {name, paths})

        personal =
          case Map.get(entry, :personal) do
            [_ | _] = fields -> [{"personal", fields}]
            _ -> []
          end

        types =
          case Map.get(entry, :types) do
            %{} = types -> [{"types", Jason.OrderedObject.new(Enum.sort(types))}]
            _ -> []
          end

        {type,
         Jason.OrderedObject.new(
           [
             {"fields", entry.fields},
             {"frozen", entry.frozen}
           ] ++ personal ++ [{"tags", tags}] ++ types
         )}
      end

    json =
      Jason.OrderedObject.new([
        {"datumo_events_lock", 1},
        {"events", Jason.OrderedObject.new(events)}
      ])

    File.mkdir_p!(Path.dirname(file))
    File.write!(file, Jason.encode!(json, pretty: true) <> "\n")
  end
end
