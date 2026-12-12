defmodule Datumo.Store.Conformance do
  @moduledoc """
  The `Datumo.Store` contract as tests (since 0.7.38): what every store
  adapter must do, so slices, layers over the store (personal data) and any adapter written
  later (UmaDB, a Postgres store) agree. Run it in an ExUnit module:

      defmodule MyStoreTest do
        use ExUnit.Case, async: true
        use Datumo.Store.Conformance, store: MyStore.start!()
      end

  `store:` is an expression giving a store; it runs once per test. The tests
  name their types and tags uniquely, so a shared store works.
  """

  defmacro __using__(opts) do
    store = Keyword.fetch!(opts, :store)
    label = Keyword.get(opts, :name, "store")

    quote do
      import Datumo.Query

      defp conformance_run, do: "c#{System.unique_integer([:positive])}"

      test "#{unquote(label)}: records carry the contract's fields, the data as JSON gives it back" do
        store = unquote(store)
        run = conformance_run()

        events = [
          %{
            type: "#{run}A",
            data: %{n: 1, on: ~D[2026-01-02], nested: %{k: "v"}},
            tags: ["#{run}:1"],
            metadata: %{"by" => "test"}
          },
          %{type: "#{run}B", data: %{"n" => 2}, tags: ["#{run}:1", "#{run}x:2"]}
        ]

        assert {:ok, last} = Datumo.Store.append(store, events, {:none, 0})
        assert is_integer(last)

        [a, b] = Datumo.Store.read(store, tags(["#{run}:1"]))

        for record <- [a, b] do
          for key <-
                ~w(event_id event_type event_tags event_data event_metadata store_position),
              do: assert(Map.has_key?(record, key), "#{key} missing from #{inspect(record)}")
        end

        assert a["event_type"] == "#{run}A"
        assert a["event_data"] == %{"n" => 1, "on" => "2026-01-02", "nested" => %{"k" => "v"}}
        assert a["event_metadata"]["by"] == "test"
        assert Enum.sort(b["event_tags"]) == Enum.sort(["#{run}:1", "#{run}x:2"])
        assert a["store_position"] < b["store_position"]
        assert b["store_position"] == last
      end

      test "#{unquote(label)}: a namespaced type and tag (a pack's) are stored as they are" do
        store = unquote(store)
        run = conformance_run()
        type = "#{run}.pack.ThingRequested"
        tag = "#{run}.pack.subject:s1"

        {:ok, _} =
          Datumo.Store.append(store, [%{type: type, data: %{"i" => 1}, tags: [tag]}], {:none, 0})

        assert [%{"event_type" => ^type, "event_tags" => [^tag]}] =
                 Datumo.Store.read(store, types([type]) |> tags([tag]))
      end

      test "#{unquote(label)}: a query's types are any of, its tags all of; a join, any item" do
        store = unquote(store)
        run = conformance_run()

        {:ok, _} =
          Datumo.Store.append(
            store,
            [
              %{type: "#{run}A", data: %{"i" => 1}, tags: ["#{run}:1", "#{run}x:1"]},
              %{type: "#{run}B", data: %{"i" => 2}, tags: ["#{run}:1"]},
              %{type: "#{run}C", data: %{"i" => 3}, tags: ["#{run}:2"]}
            ],
            {:none, 0}
          )

        read = fn query ->
          store |> Datumo.Store.read(query) |> Enum.map(& &1["event_data"]["i"])
        end

        assert read.(types(["#{run}A", "#{run}C"])) == [1, 3]
        assert read.(tags(["#{run}:1", "#{run}x:1"])) == [1]
        assert read.(types(["#{run}B"]) |> tags(["#{run}:1"])) == [2]
        assert read.(join([types(["#{run}C"]), tags(["#{run}x:1"])])) == [1, 3]
      end

      test "#{unquote(label)}: an append is refused, whole, when its condition's query moved" do
        store = unquote(store)
        run = conformance_run()
        event = fn i -> %{type: "#{run}A", data: %{"i" => i}, tags: ["#{run}:1"]} end

        {:ok, first} = Datumo.Store.append(store, [event.(1)], {:none, 0})
        {:ok, _} = Datumo.Store.append(store, [event.(2)], {tags(["#{run}:1"]), first})

        assert {:error, :conflict} =
                 Datumo.Store.append(store, [event.(3), event.(4)], {tags(["#{run}:1"]), first})

        assert store |> Datumo.Store.read(types(["#{run}A"])) |> length() == 2

        # Another key moving doesn't matter.
        {:ok, _} = Datumo.Store.append(store, [%{event.(5) | tags: ["#{run}:2"]}], {:none, 0})
        assert {:ok, _} = Datumo.Store.append(store, [event.(6)], {tags(["#{run}:9"]), first})
      end

      test "#{unquote(label)}: a subscriber hears what its query selects, from now on, in order" do
        store = unquote(store)
        run = conformance_run()

        {:ok, _} =
          Datumo.Store.append(store, [%{type: "#{run}A", data: %{}, tags: []}], {:none, 0})

        assert :ok = Datumo.Store.subscribe(store, types(["#{run}A"]))

        {:ok, _} =
          Datumo.Store.append(
            store,
            [
              %{type: "#{run}A", data: %{"i" => 1}, tags: []},
              %{type: "#{run}B", data: %{"i" => 2}, tags: []},
              %{type: "#{run}A", data: %{"i" => 3}, tags: []}
            ],
            {:none, 0}
          )

        assert_receive {:datumo_event, %{"event_data" => %{"i" => 1}} = one}, 2_000
        assert_receive {:datumo_event, %{"event_data" => %{"i" => 3}} = three}, 2_000
        assert one["store_position"] < three["store_position"]
        refute_receive {:datumo_event, _}, 100
      end
    end
  end
end
