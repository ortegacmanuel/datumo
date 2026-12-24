defmodule Datumo.FreezeTest do
  use ExUnit.Case, async: true

  alias Datumo.{Freeze, Model, Rules}

  @model Datumo.FreezeTest.Model.__datumo_model__()

  defp contracts, do: Freeze.contracts(@model)

  defp lock(changes \\ & &1) do
    {lock, _} = Freeze.freeze(%{}, contracts(), ~D[2026-12-09])
    changes.(lock)
  end

  describe "contracts/1" do
    test "is the union of every struct of a type, tags with their paths" do
      assert %{
               "PlotRegistered" => %{
                 fields: ["address", "origin", "plot_id", "registered_at"],
                 tags: %{
                   "plot" => ["plot_id"],
                   "region" => ["address[\"regionId\"]", "origin.region_id"]
                 }
               }
             } = contracts()
    end

    test "knows the types without a struct by name only" do
      assert contracts()["PlotSold"] == %{fields: nil, tags: nil}
      assert contracts()["PlotSurveyed"] == %{fields: nil, tags: nil}
    end
  end

  describe "breaches/2" do
    test "an unchanged model breaks nothing" do
      assert Freeze.breaches(contracts(), lock()) == []
    end

    test "a type the lock doesn't have is new, not a change" do
      assert Freeze.breaches(contracts(), Map.delete(lock(), "PlotRegistered")) == []
    end

    test "a field added to a frozen event breaks it, and so does one removed" do
      lock =
        lock(fn l ->
          update_in(l["PlotRegistered"].fields, &(List.delete(&1, "origin") ++ ["owner_id"]))
        end)

      assert [{"PlotRegistered", message}] = Freeze.breaches(contracts(), lock)
      assert message =~ "PlotRegistered is deployed and frozen (since 2026-12-09)"
      assert message =~ "field :owner_id removed"
      assert message =~ "field :origin added"
      assert message =~ ~s|retired "PlotRegistered", because: :fields|
    end

    test "a tag added, removed or taken from another path breaks it, as a tag change" do
      lock =
        lock(fn l ->
          update_in(l["PlotRegistered"].tags, fn tags ->
            tags
            |> Map.delete("plot")
            |> Map.put("owner", ["owner_id"])
            |> Map.put("region", ["address[\"regionId\"]"])
          end)
        end)

      assert [{"PlotRegistered", message}] = Freeze.breaches(contracts(), lock)
      assert message =~ ~s|tag "owner" removed (was owner_id)|
      assert message =~ ~s|tag "plot" added (plot_id)|
      assert message =~ ~s|tag "region" now from address["regionId"], origin.region_id|
      assert message =~ "because: :tags"
    end

    test "a frozen type the model no longer knows breaks it" do
      lock =
        Map.put(lock(), "PlotMeasured", %{fields: ["plot_id"], tags: %{}, frozen: "2026-11-01"})

      assert [{"PlotMeasured", message}] = Freeze.breaches(contracts(), lock)
      assert message =~ "the model no longer knows it"
      assert message =~ "produced_elsewhere"
    end

    test "a type known only by name is only checked to stay known" do
      lock = Map.put(lock(), "PlotSold", %{fields: ["plot_id"], tags: %{}, frozen: "2026-11-01"})
      assert Freeze.breaches(contracts(), lock) == []
    end
  end

  describe "freeze/3" do
    test "adds what isn't frozen and keeps every entry as it is" do
      old = %{"PlotRegistered" => %{fields: ["plot_id"], tags: %{}, frozen: "2026-01-01"}}
      {lock, added} = Freeze.freeze(old, contracts(), ~D[2026-12-09])

      assert added == ["PlotSold", "PlotSurveyed"]
      assert lock["PlotRegistered"] == old["PlotRegistered"]
      assert lock["PlotSold"] == %{fields: nil, tags: nil, frozen: "2026-12-09"}
    end

    test "gives its shape to a type frozen by name only that a slice now produces" do
      old = %{
        "PlotRegistered" => %{fields: nil, tags: nil, frozen: "2026-01-01"},
        "PlotSold" => %{fields: nil, tags: nil, frozen: "2026-01-01"},
        "PlotSurveyed" => %{fields: ["plot_id"], tags: %{}, frozen: "2026-01-01"}
      }

      {lock, added} = Freeze.freeze(old, contracts(), ~D[2026-12-09])

      assert added == ["PlotRegistered"]

      assert lock["PlotRegistered"] ==
               Map.put(contracts()["PlotRegistered"], :frozen, "2026-12-09")

      assert lock["PlotSold"] == old["PlotSold"]
      assert lock["PlotSurveyed"] == old["PlotSurveyed"]
    end
  end

  test "write/2 and read/1 round-trip the lock, sorted" do
    file = Path.join(System.tmp_dir!(), "datumo_lock_#{System.unique_integer([:positive])}.json")
    on_exit(fn -> File.rm(file) end)

    assert Freeze.read(file) == nil
    Freeze.write(file, lock())
    assert Freeze.read(file) == lock()

    json = File.read!(file)
    assert json =~ ~s("datumo_events_lock": 1)
    assert :binary.match(json, "PlotRegistered") < :binary.match(json, "PlotSold")
  end

  test "report/1 counts the retired events by reason" do
    assert {%{fields: 1, tags: 0, meaning: 0, dropped: 0},
            [%Model.Retirement{type: "PlotSurveyed"}]} =
             Freeze.report(@model)
  end

  describe "field types (since 0.7.91)" do
    @typed Datumo.FreezeTest.TypedModel.__datumo_model__()

    test "a contract carries the types the model declares, and freezing records them" do
      contracts = Freeze.contracts(@typed)

      assert contracts["PlotRegistered"].types == %{
               "address" => "map",
               "plot_id" => "string",
               "registered_at" => "utc_datetime"
             }

      {lock, ["PlotRegistered"]} = Freeze.freeze(%{}, contracts, ~D[2026-12-24])
      assert lock["PlotRegistered"].types == contracts["PlotRegistered"].types
      refute Map.has_key?(lock(), "types")
      refute Map.has_key?(lock()["PlotRegistered"], :types)
    end

    test "a changed type breaks a frozen event, wider or not" do
      {lock, _} = Freeze.freeze(%{}, Freeze.contracts(@typed), ~D[2026-12-24])
      lock = put_in(lock["PlotRegistered"].types["registered_at"], "naive_datetime")

      assert [{"PlotRegistered", message}] = Freeze.breaches(Freeze.contracts(@typed), lock)
      assert message =~ "field :registered_at was naive_datetime, now utc_datetime"
      assert message =~ ~s|retired "PlotRegistered", because: :fields|
    end

    test "a lock without types stays valid; the next freeze records them, once" do
      typed = Freeze.contracts(@typed)
      {lock, _} = Freeze.freeze(%{}, typed, ~D[2026-12-09])
      untyped = Map.new(lock, fn {type, entry} -> {type, Map.delete(entry, :types)} end)

      assert Freeze.breaches(typed, untyped) == []
      assert Freeze.untyped(untyped, typed) == ["PlotRegistered"]

      {recorded, []} = Freeze.freeze(untyped, typed, ~D[2026-12-24])
      assert recorded["PlotRegistered"].frozen == "2026-12-09"
      assert recorded["PlotRegistered"].types["plot_id"] == "string"
      assert Freeze.untyped(recorded, typed) == []
    end

    test "the lock file writes and reads the types" do
      file = Path.join(System.tmp_dir!(), "lock-#{System.unique_integer([:positive])}.json")
      {lock, _} = Freeze.freeze(%{}, Freeze.contracts(@typed), ~D[2026-12-24])
      Freeze.write(file, lock)
      assert Freeze.read(file) == lock
      assert File.read!(file) =~ ~s|"types": {|
      File.rm!(file)
    end
  end

  describe "the :frozen_events rule" do
    setup do
      root = Path.join(System.tmp_dir!(), "datumo_freeze_#{System.unique_integer([:positive])}")
      on_exit(fn -> File.rm_rf!(root) end)

      config =
        Rules.config(app: :plots, root: root, model: Datumo.FreezeTest.Model)

      %{root: root, config: config}
    end

    test "passes without a lock", %{config: config} do
      assert Rules.run(Rules.FrozenEvents, config) == []
    end

    test "reports what changed in a frozen event", %{root: root, config: config} do
      Freeze.write(
        Path.join(root, Freeze.default_lock()),
        lock(fn l -> update_in(l["PlotRegistered"].fields, &List.delete(&1, "origin")) end)
      )

      assert [message] = Rules.run(Rules.FrozenEvents, config)
      assert message =~ "field :origin added"
    end

    test "can't be pending or off" do
      for opts <- [[off: [:frozen_events]], [pending: [frozen_events: ["PlotRegistered"]]]] do
        assert_raise ArgumentError, ~r/can't be pending or off/, fn ->
          Rules.config([app: :plots] ++ opts)
        end
      end
    end
  end
end
