defmodule Datumo.StoreSubscribeTest do
  # `Datumo.Store.subscribe/2`, the same on both adapters: what the query
  # selects, appended after the call, one message each, in order.
  use ExUnit.Case, async: true

  import Datumo.Query

  for {name, store} <- [fact: quote(do: Datumo.Test.db()), memory: quote(do: memory())] do
    test "#{name}: hears what the query selects, from now on" do
      store = unquote(store)
      run = "sub#{System.unique_integer([:positive])}"
      before = %{type: "#{run}A", data: %{"n" => 0}, tags: ["#{run}:1"]}
      {:ok, _} = Datumo.Store.append(store, [before], {:none, 0})

      assert :ok = Datumo.Store.subscribe(store, types(["#{run}A"]))

      {:ok, _} =
        Datumo.Store.append(
          store,
          [
            %{type: "#{run}A", data: %{"n" => 1}, tags: ["#{run}:1"]},
            %{type: "#{run}B", data: %{"n" => 2}, tags: ["#{run}:1"]},
            %{type: "#{run}A", data: %{"n" => 3}, tags: ["#{run}:2"]}
          ],
          {:none, 0}
        )

      assert_receive {:datumo_event, %{"event_data" => %{"n" => 1}} = first}, 2_000
      assert_receive {:datumo_event, %{"event_data" => %{"n" => 3}} = second}, 2_000
      assert first["event_type"] == "#{run}A"
      assert first["store_position"] < second["store_position"]
      refute_receive {:datumo_event, _}, 100
    end

    test "#{name}: a composite query hears each of its items" do
      store = unquote(store)
      run = "sub#{System.unique_integer([:positive])}"
      :ok = Datumo.Store.subscribe(store, join([types(["#{run}A"]), tags(["#{run}:9"])]))

      {:ok, _} =
        Datumo.Store.append(
          store,
          [
            %{type: "#{run}A", data: %{"n" => 1}, tags: []},
            %{type: "#{run}B", data: %{"n" => 2}, tags: ["#{run}:9"]},
            %{type: "#{run}C", data: %{"n" => 3}, tags: ["#{run}:1"]}
          ],
          {:none, 0}
        )

      assert_receive {:datumo_event, %{"event_data" => %{"n" => 1}}}, 2_000
      assert_receive {:datumo_event, %{"event_data" => %{"n" => 2}}}, 2_000
      refute_receive {:datumo_event, _}, 100
    end
  end

  defp memory do
    {:ok, store} = Datumo.Store.Memory.start_link()
    store
  end
end
