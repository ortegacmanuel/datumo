defmodule Datumo.StoreTest do
  # The FACT adapter's index reads and the in-memory match
  # (`Datumo.Query.selects?/2`) must give exactly what FACT's own scan gives,
  # query by query.
  use ExUnit.Case, async: true

  import Datumo.Query

  test "the FACT adapter and selects?/2 agree with FACT's scan" do
    db = Datumo.Test.db()
    run = "run#{System.unique_integer([:positive])}"
    # The reference scan below calls FACT directly, so it needs the same
    # workaround the adapter applies (see `Datumo.Store.Fact`).
    Code.ensure_loaded!(Fact.EventDataIndexer)

    events = [
      %{type: "#{run}A", data: %{"color" => "red"}, tags: ["#{run}:1", "#{run}x:1"]},
      %{type: "#{run}A", data: %{"color" => "blue"}, tags: ["#{run}:2"]},
      %{type: "#{run}B", data: %{"color" => "green"}, tags: ["#{run}:1"]},
      %{type: "#{run}C", data: %{"color" => "red"}, tags: ["#{run}:2", "#{run}x:1"]}
    ]

    {:ok, last} = Fact.append(db, events)
    :ok = Fact.Database.await_indexed(db, last, 5_000)
    mine = Datumo.Store.read(db, join([tags(["#{run}:1"]), tags(["#{run}:2"])]))
    assert length(mine) == 4

    queries = [
      types(["#{run}A"]),
      types(["#{run}A", "#{run}B"]),
      tags(["#{run}:1"]),
      tags(["#{run}:1", "#{run}x:1"]),
      types(["#{run}A", "#{run}C"]) |> tags(["#{run}x:1"]),
      join([types(["#{run}B"]), tags(["#{run}:2"])]),
      tags(["#{run}:1"]) |> data(color: "red"),
      # Several values for one key: OR. Before Datumo 0.2 the in-memory match
      # turned the list into one string and never matched.
      tags(["#{run}:1"]) |> data(color: ["red", "green"]),
      :none
    ]

    ids = MapSet.new(mine, & &1["event_id"])

    for query <- queries do
      scan =
        db
        |> Fact.read({:query, Datumo.Store.Fact.to_fact(query)})
        |> Enum.filter(&(&1["event_id"] in ids))

      expected = Enum.map(scan, & &1["event_id"])
      adapter = db |> Datumo.Store.read(query) |> Enum.filter(&(&1["event_id"] in ids))
      in_memory = Enum.filter(mine, &Datumo.Query.selects?(query, &1))

      assert Enum.map(adapter, & &1["event_id"]) == expected, inspect(query)
      assert Enum.map(in_memory, & &1["event_id"]) == expected, inspect(query)
    end
  end

  test "the FACT adapter reads each event once when an index has duplicate lines" do
    # An indexer whose checkpoint is empty (a kill can leave one) re-indexes
    # from the start and appends every line again.
    name = "datumo_dup_#{System.unique_integer([:positive])}"
    path = Path.join(System.tmp_dir!(), name)
    Mix.Task.rerun("fact.create", ["--path", path, "--name", name, "--quiet"])
    on_exit(fn -> File.rm_rf!(path) end)

    {:ok, db} = Fact.open(path)
    for i <- 1..3, do: {:ok, _} = Fact.append(db, %{type: "Tick", data: %{i: i}, tags: ["all"]})
    :ok = Fact.Database.await_indexed(db, 4, 5_000)
    :ok = Fact.close(db)

    for indexer <- ["event_tags", "event_type"],
        do: File.write!(Path.join([path, "indices", indexer, ".checkpoint"]), "")

    {:ok, db} = Fact.open(path)
    :ok = Fact.Database.await_indexed(db, 4, 5_000)

    raw = Fact.read(db, {:index, {Fact.EventTagsIndexer, nil}, "all"})
    assert length(raw) == 6, "the index should hold each event twice"

    positions = &Enum.map(Datumo.Store.read(db, &1), fn e -> e["store_position"] end)
    assert positions.(tags("all")) == [2, 3, 4]
    assert positions.(types("Tick")) == [2, 3, 4]
    assert positions.(types(["Tick", "Other"])) == [2, 3, 4]

    :ok = Fact.close(db)
  end

  test "the memory store reads in order and checks the condition" do
    {:ok, store} = Datumo.Store.Memory.start_link()
    a = %{type: "A", data: %{n: 1}, tags: ["k:1"]}
    b = %{type: "B", data: %{n: 2}, tags: ["k:1"]}

    assert {:ok, 1} = Datumo.Store.append(store, [a], {:none, 0})
    assert {:ok, 2} = Datumo.Store.append(store, [b], {types("A"), 1})
    assert {:error, :conflict} = Datumo.Store.append(store, [a], {tags("k:1"), 1})
    assert {:ok, 3} = Datumo.Store.append(store, [a], {tags("k:1"), 2})

    assert [%{"store_position" => 1, "event_data" => %{"n" => 1}}, %{"store_position" => 3}] =
             Datumo.Store.read(store, types("A"))
  end
end
