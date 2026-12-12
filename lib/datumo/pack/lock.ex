defmodule Datumo.Pack.Lock do
  @moduledoc """
  What a pack has released, held still (since 0.7.44). A pack's model
  versions are in every app that brought them in, and its events in their
  stores: a new release may add a version, never change one, and never
  change an event type it published.

  Two files in the pack's repo, committed:

    * `priv/datumo/pack.lock.json`: each released model version, as the
      app sees it (`snapshot/2`): its slices with their kind, status,
      command, events, reads, to-do list, read model and processor names,
      and the hooks it asks for. Modules and scenarios aren't in it: the
      code may change between releases; the model may not.
    * `priv/datumo/pack_events.lock.json`: every event type any version
      produces, as `Datumo.Freeze` writes an app's lock.

  `mix datumo.pack.lock` adds the versions and types that aren't locked
  yet, before a release; `mix datumo.pack.check` (in the pack's CI) fails
  when a locked version or type changed, or a version is unlocked.
  """

  alias Datumo.{Freeze, Model, Pack}

  @versions_file "priv/datumo/pack.lock.json"
  @events_file "priv/datumo/pack_events.lock.json"

  def versions_file, do: @versions_file
  def events_file, do: @events_file

  @doc "Version `version` of `pack` as apps see it: plain JSON data."
  def snapshot(pack, version) do
    map = Pack.version_model(pack, version).__datumo_model__() |> Model.to_map()

    %{
      "chapters" =>
        for c <- map["chapters"] do
          %{
            "name" => c["name"],
            "events" => Enum.map(c["events"] || [], &element/1),
            "slices" => Enum.map(c["slices"], &slice/1)
          }
        end,
      "hooks" =>
        pack
        |> Pack.hooks(version)
        |> Enum.map(fn {n, a} -> [to_string(n), a] end)
        |> Enum.sort()
    }
  end

  @slice_keys ~w(name type status since sunset reads reads_purposes todo)

  defp slice(s) do
    s
    |> Map.take(@slice_keys)
    |> put("command", element(s["command"]))
    |> put("produces", s["produces"] && Enum.map(s["produces"], &element/1))
    |> put("read_model", s["read_model"] && s["read_model"]["name"])
    |> put("processor", s["processor"] && s["processor"]["name"])
  end

  defp element(nil), do: nil
  defp element(e), do: Map.take(e, ~w(name fields tags generated optional personal))

  defp put(map, _key, nil), do: map
  defp put(map, key, value), do: Map.put(map, key, value)

  @doc "Every event type of every version of `pack`, as `Datumo.Freeze.contracts/1`."
  def contracts(pack) do
    for v <- Pack.versions(pack), reduce: %{} do
      acc ->
        Map.merge(acc, Freeze.contracts(Pack.version_model(pack, v).__datumo_model__()))
    end
  end

  @doc "The locked versions: `%{version => snapshot}` (`%{}` without a file)."
  def read(root \\ ".") do
    file = Path.join(root, @versions_file)

    if File.exists?(file) do
      %{"datumo_pack_lock" => 1, "versions" => versions} = file |> File.read!() |> Jason.decode!()
      Map.new(versions, fn {v, snap} -> {String.to_integer(v), snap} end)
    else
      %{}
    end
  end

  @doc """
  Locks what isn't locked yet: the versions and event types `pack` provides
  that the files don't hold. Returns `{added_versions, added_types}`.
  Locked entries are never changed.
  """
  def lock(pack, root \\ ".", date \\ Date.utc_today()) do
    locked = read(root)
    new = Enum.reject(Pack.versions(pack), &Map.has_key?(locked, &1))
    versions = Map.merge(locked, Map.new(new, &{&1, snapshot(pack, &1)}))

    file = Path.join(root, @versions_file)
    File.mkdir_p!(Path.dirname(file))

    json = %{
      "datumo_pack_lock" => 1,
      "namespace" => pack.__datumo_pack__().namespace,
      "versions" => Map.new(versions, fn {v, s} -> {to_string(v), s} end)
    }

    File.write!(file, Jason.encode!(json, pretty: true) <> "\n")

    events = Path.join(root, @events_file)
    {lock, types} = Freeze.freeze(Freeze.read(events) || %{}, contracts(pack), date)
    Freeze.write(events, lock)
    {new, types}
  end

  @doc "What breaks the lock, as messages (`[]` when nothing does)."
  def check(pack, root \\ ".") do
    locked = read(root)
    provided = Pack.versions(pack)

    gone =
      for v <- Map.keys(locked) -- provided,
          do: "model version #{v} was released and is gone: an app may be on it"

    changed =
      for {v, snap} <- Enum.sort(locked),
          v in provided,
          now = snapshot(pack, v),
          now != snap,
          do:
            "model version #{v} changed since it was released: " <>
              "a change to the model is a new version (#{differences(snap, now)})"

    unlocked =
      for v <- provided -- Map.keys(locked),
          do: "model version #{v} isn't locked: `mix datumo.pack.lock` before releasing it"

    events =
      case Freeze.read(Path.join(root, @events_file)) do
        nil ->
          ["no #{@events_file}: `mix datumo.pack.lock` before releasing"]

        lock ->
          contracts = contracts(pack)

          for({_type, message} <- Freeze.breaches(contracts, lock), do: message) ++
            for(
              type <- Enum.sort(Map.keys(contracts) -- Map.keys(lock)),
              do: "#{type} isn't locked: `mix datumo.pack.lock` before releasing"
            )
      end

    gone ++ changed ++ unlocked ++ events
  end

  # The slices that differ, by name, for the message.
  defp differences(old, new) do
    slices = fn snap ->
      for c <- snap["chapters"], s <- c["slices"], into: %{}, do: {s["name"], s}
    end

    {o, n} = {slices.(old), slices.(new)}

    names =
      for name <- Enum.uniq(Map.keys(o) ++ Map.keys(n)), o[name] != n[name], do: inspect(name)

    hooks = if old["hooks"] != new["hooks"], do: ["its hooks"], else: []
    rest = if names == [] and hooks == [], do: ["its chapters or contract events"], else: []
    Enum.join(names ++ hooks ++ rest, ", ")
  end
end
