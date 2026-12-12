defmodule Datumo.PackOpsTest do
  use ExUnit.Case, async: true

  alias Datumo.Gen.PackOps
  alias Datumo.Model

  @moduletag :tmp_dir

  test "a removed pack: tombstones, no hooks asked, nothing registered" do
    model = Datumo.PackTest.RemovedModel.__datumo_model__()

    assert [{_, req}, {_, things}] = Model.tombstones(model)

    assert {req.name, req.status, req.since} ==
             {"datumo.testpack/Request thing", :retired, ~D[2026-12-12]}

    assert things.status == :retired
    assert [{"Host", %{name: "Host things"}}] = Model.slices(model)

    # Its events stay known: a host view still reads them.
    assert "datumo.testpack.ThingRequested" in Map.keys(Datumo.Freeze.contracts(model))
    assert [%{retired: ~D[2026-12-12]}] = model.packs
  end

  test "retired: is a date" do
    {_, _, problems} =
      Datumo.Pack.expand(Datumo.TestPack, version: 1, subject: :x, retired: "yesterday")

    assert problems == [
             ~s{pack datumo.testpack: `retired:` is the date it was removed (~D[…]), not "yesterday"}
           ]
  end

  test "remove: the pack line gets retired:, its hooks go", %{tmp_dir: dir} do
    file = Path.join(dir, "model.ex")

    File.write!(file, """
    defmodule Host.Model do
      use Datumo.Model, name: "Host"

      pack Datumo.TestPack, version: 1, hooks: Host.Hooks, subject: :member_id

      chapter "Host" do
      end
    end
    """)

    ctx = %{model_file: file, lwp: []}
    assert {:ok, [{:write, ^file, source}]} = PackOps.remove(ctx, Datumo.TestPack, ~D[2026-12-12])

    assert source =~
             "pack Datumo.TestPack, version: 1, subject: :member_id, retired: ~D[2026-12-12]"

    File.write!(file, source)

    assert PackOps.remove(ctx, Datumo.TestPack, ~D[2026-12-13]) ==
             {:error, ["Datumo.TestPack is removed already (`retired:`)"]}

    assert PackOps.remove(ctx, Datumo.BadPack, ~D[2026-12-13]) ==
             {:error, ["the model doesn't bring in Datumo.BadPack"]}
  end

  test "diff: what the next version changes" do
    model = Datumo.PackTest.Model.__datumo_model__()

    assert PackOps.diff(model, Datumo.TestPack) ==
             {:ok, 1, 2, [~s{+ slice "Finish thing" (state_change)}]}

    assert PackOps.diff(model, Datumo.TestPack, 1) == {:ok, 1, 1, []}

    assert {:error, "Datumo.TestPack has no model version 9: [1, 2]"} =
             PackOps.diff(model, Datumo.TestPack, 9)

    assert {:error, _} = PackOps.diff(model, Datumo.BadPack)
  end
end

defmodule Datumo.PackOpsEjectTest do
  use ExUnit.Case, async: false

  alias Datumo.Gen.PackOps

  @moduletag :tmp_dir

  @host """
  defmodule Datumo.EjectHost.Model do
    use Datumo.Model, name: "Host"

    pack Datumo.TestPack,
      version: 1,
      hooks: Datumo.PackTest.Hooks,
      subject: :member_id,
      access: ["Request thing": :member, Things: :admin]

    chapter "Host" do
      state_view "Host things" do
        read_model Datumo.PackTest.HostThings
        reads Datumo.TestPack.Events.ThingRequested
      end
    end
  end
  """

  test "eject: the slice and its leaves become the app's; the events stay the pack's",
       %{tmp_dir: dir} do
    file = Path.join(dir, "model.ex")
    File.write!(file, @host)

    Code.compile_string(String.replace(@host, "EjectHost", "EjectHostBefore"))

    ctx = %{
      model_file: file,
      model: Datumo.EjectHostBefore.Model.__datumo_model__(),
      namespace: "Datumo.EjectHost",
      lwp: []
    }

    assert {:ok, ops, []} = PackOps.eject(ctx, Datumo.TestPack, "Request thing")
    files = Map.new(ops, fn {:write, path, text} -> {path, text} end)

    assert Map.keys(files) |> Enum.sort() == [
             file,
             "lib/datumo/eject_host/test_pack/request_decider.ex",
             "lib/datumo/eject_host/test_pack/request_scenarios.ex",
             "lib/datumo/eject_host/test_pack/request_thing.ex"
           ]

    model = files[file]
    assert model =~ ~s(except: ["Request thing"])
    assert model =~ ~s(access: [Things: :admin])
    assert model =~ ~s(state_change "datumo.testpack/Request thing")
    assert model =~ "command Datumo.EjectHost.TestPack.RequestThing"
    assert model =~ "event Datumo.TestPack.Events.ThingRequested"
    assert model =~ "access :member"

    decider = files["lib/datumo/eject_host/test_pack/request_decider.ex"]
    assert decider =~ "defmodule Datumo.EjectHost.TestPack.RequestDecider do"
    assert decider =~ "alias Datumo.EjectHost.TestPack.RequestThing"
    assert decider =~ "alias Datumo.TestPack.Events.ThingRequested"
    refute decider =~ "FinishDecider"

    assert files["lib/datumo/eject_host/test_pack/request_scenarios.ex"] =~
             ~s(slice: "datumo.testpack/Request thing")

    # What it wrote compiles into a model that holds.
    paths =
      for {path, text} <- files do
        out = Path.join(dir, Path.basename(path) <> ".src.ex")
        File.write!(out, text)
        out
      end

    assert {:ok, _, _} = Kernel.ParallelCompiler.compile(paths)

    host = Datumo.EjectHost.Model.__datumo_model__()
    [use] = host.packs
    assert use.except == ["Request thing"]

    assert %{access: :member, decider: Datumo.EjectHost.TestPack.RequestDecider, pack: nil} =
             Enum.find_value(Datumo.Model.slices(host), fn {_, s} ->
               if s.name == "datumo.testpack/Request thing", do: s
             end)

    # Once is enough.
    ctx = %{ctx | model: host}
    File.write!(file, model)

    assert PackOps.eject(ctx, Datumo.TestPack, "Request thing") ==
             {:error, ["Request thing is taken over already"]}

    assert {:error, ["Datumo.TestPack.Model.V1 has no slice \"Nope\""]} =
             PackOps.eject(ctx, Datumo.TestPack, "Nope")
  end
end
