defmodule Datumo.PackLockTest do
  use ExUnit.Case, async: true

  alias Datumo.Pack.Lock

  @moduletag :tmp_dir

  test "locks every version and event type; a fresh lock holds", %{tmp_dir: root} do
    assert Lock.check(Datumo.TestPack, root) == [
             "model version 1 isn't locked: `mix datumo.pack.lock` before releasing it",
             "model version 2 isn't locked: `mix datumo.pack.lock` before releasing it",
             "no priv/datumo/pack_events.lock.json: `mix datumo.pack.lock` before releasing"
           ]

    assert Lock.lock(Datumo.TestPack, root, ~D[2026-12-12]) ==
             {[1, 2], ["datumo.testpack.ThingDone", "datumo.testpack.ThingRequested"]}

    assert Lock.check(Datumo.TestPack, root) == []
    # Locking again adds nothing, changes nothing.
    before = File.read!(Path.join(root, Lock.versions_file()))
    assert Lock.lock(Datumo.TestPack, root, ~D[2027-01-01]) == {[], []}
    assert File.read!(Path.join(root, Lock.versions_file())) == before

    [v1 | _] = Map.values(Lock.read(root))
    refute inspect(v1) =~ "Datumo.TestPack.RequestDecider"
  end

  test "a released version that changed, or is gone, fails", %{tmp_dir: root} do
    Lock.lock(Datumo.TestPack, root, ~D[2026-12-12])

    assert [message] = Lock.check(Datumo.TestPack.ChangedV1, root)
    assert message =~ "model version 1 changed since it was released"
    assert message =~ ~s("Finish thing")

    assert Lock.check(Datumo.TestPack.DroppedV1, root) == [
             "model version 1 was released and is gone: an app may be on it"
           ]
  end

  test "a new version may not change a released event", %{tmp_dir: root} do
    Lock.lock(Datumo.TestPack, root, ~D[2026-12-12])

    assert [unlocked, event] = Lock.check(Datumo.TestPack.WiderEvent, root)
    assert unlocked =~ "model version 3 isn't locked"
    assert event =~ "datumo.testpack.ThingRequested"
    assert event =~ "priority"
  end

  test "a new version may ask for another hook; the released ones don't change",
       %{tmp_dir: root} do
    Lock.lock(Datumo.TestPack, root, ~D[2026-12-12])
    assert Datumo.Pack.hooks(Datumo.TestPack.NewHook, 2) == [allowed?: 1]
    assert Datumo.Pack.hooks(Datumo.TestPack.NewHook, 3) == [allowed?: 1, notify: 1]

    assert Lock.lock(Datumo.TestPack.NewHook, root, ~D[2026-12-13]) == {[3], []}
    assert Lock.check(Datumo.TestPack.NewHook, root) == []
    assert Lock.read(root)[3]["hooks"] == [["allowed?", 1], ["notify", 1]]
  end
end
