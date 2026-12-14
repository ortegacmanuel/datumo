defmodule Datumo.Store.FenceTest do
  use ExUnit.Case, async: false

  alias Datumo.Store.Fence

  setup do
    Fence.init()
    :ok
  end

  test "a hold waits for writes in flight; new writes wait for the hold" do
    test = self()

    writer =
      Task.async(fn ->
        Fence.within(fn ->
          send(test, :writing)
          Process.sleep(100)
          send(test, :written)
          :done
        end)
      end)

    assert_receive :writing

    holder =
      Task.async(fn ->
        Fence.hold(fn ->
          send(test, :holding)
          Process.sleep(100)
          send(test, :released)
          :cut
        end)
      end)

    # The hold runs only after the write in flight.
    assert_receive :written, 500
    assert_receive :holding, 500

    late = Task.async(fn -> Fence.within(fn -> send(test, :late_write) end) end)
    assert_receive :released, 500
    assert_receive :late_write, 500

    assert Task.await(writer) == :done
    assert Task.await(holder) == {:ok, :cut}
    Task.await(late)
    refute Fence.held?()
  end

  test "a write inside a write passes a closing fence; a write that waits too long gives up" do
    test = self()

    outer =
      Task.async(fn ->
        Fence.within(fn ->
          send(test, :outer)
          receive do: (:go -> :ok)
          Fence.within(fn -> :inner end)
        end)
      end)

    assert_receive :outer
    holder = Task.async(fn -> Fence.hold(fn -> :cut end) end)
    Process.sleep(20)
    assert Fence.held?()
    assert Fence.within(fn -> :never end, 20) == {:error, :retry}
    send(outer.pid, :go)
    assert Task.await(outer) == :inner
    assert Task.await(holder) == {:ok, :cut}
  end

  test "one hold at a time" do
    test = self()
    first = Task.async(fn -> Fence.hold(fn -> send(test, :in) && Process.sleep(100) end) end)
    assert_receive :in
    assert Fence.hold(fn -> :second end) == {:error, :busy}
    Task.await(first)
  end
end

defmodule Datumo.BackupTest do
  # A real FACT store in a temporary folder: not async.
  use ExUnit.Case, async: false
  import Datumo.Query

  alias Datumo.{Backup, Restore}
  alias Datumo.Personal.Test, as: T
  alias Datumo.Store.Personal

  @secret String.duplicate("k", 32)

  setup do
    root = Path.join(System.tmp_dir!(), "db" <> Base.encode32(:crypto.strong_rand_bytes(5)))
    store = Path.join([root, "data", "fact_db"])
    {:ok, :created} = Datumo.Release.setup(:datumo, fact_path: store)
    {:ok, _} = Application.ensure_all_started(:fact)
    Datumo.Store.Fence.init()
    on_exit(fn -> File.rm_rf!(root) end)

    uploads = Path.join([root, "data", "uploads"])
    File.mkdir_p!(uploads)
    File.write!(Path.join(uploads, "plot.geojson"), ~s({"type":"FeatureCollection"}))

    opts = [
      fact_path: store,
      model: T.Model,
      folders: [uploads],
      personal: [
        vault: {Datumo.Vault.Files, path: Path.join([root, "data", "vault"])},
        ledger: {Datumo.Ledger.Files, path: Path.join([root, "ledger", "erasures.jsonl"])},
        secret: @secret
      ]
    ]

    {:ok, root: root, store: store, uploads: uploads, opts: opts}
  end

  defp open(%{store: store, opts: opts}) do
    {:ok, db} = Fact.open(store)
    on_exit(fn -> Fact.close(db) end)

    start_supervised!(
      {Personal, [model: T.Model, inner: db] ++ opts[:personal]},
      id: :layer
    )

    db
  end

  defp close(db) do
    stop_supervised!(:layer)
    Fact.close(db)
  end

  defp register(id) do
    {:ok, _} =
      Datumo.Store.append(
        {Personal, T.Model},
        [Datumo.Event.to_event(%T.UserRegistered{user_id: id, name: "N", email: "#{id}@x.org"})],
        {tags(["user:#{id}"]), 0}
      )
  end

  defp emails do
    for e <- Datumo.Store.read({Personal, T.Model}, types(["UserRegistered"])),
        do: {e["event_data"]["user_id"], e["event_data"]["email"]}
  end

  test "a cut, then more writes and an erasure, then a restore: the cut's events, the erasure kept",
       %{root: root} = ctx do
    db = open(ctx)
    for id <- ~w(u1 u2 u3), do: register(id)

    cut = Path.join([root, "backup", "cut"])
    assert {:ok, manifest} = Backup.run(:datumo, [to: cut] ++ ctx.opts)
    # three people and the store's genesis event
    assert manifest["events"] == %{"count" => 4, "missing" => 0}
    assert manifest["erasures"] == 0
    assert manifest["vault"]["files"] > 0
    assert manifest["folders"]["uploads"]["files"] == 1
    refute File.exists?(Path.join([cut, "fact_db", "indices"]))
    assert {:ok, _} = Backup.verify(cut)

    # After the cut: one more person, and u1 asks to be erased.
    register("u4")
    :ok = Personal.erase(T.Model, "u1", :all)
    File.write!(Path.join(ctx.uploads, "late.txt"), "after the cut")

    # Open, the store can't be restored over.
    assert {:error, [locked]} = Restore.run(:datumo, [from: cut] ++ ctx.opts)
    assert locked =~ "stop the app first"

    close(db)
    assert {:ok, %{moved_aside: aside}} = Restore.run(:datumo, [from: cut] ++ ctx.opts)
    assert length(aside) == 3

    open(ctx)
    restored = Map.new(emails())
    assert Map.keys(restored) == ~w(u1 u2 u3)
    assert restored["u1"] == ""
    assert restored["u2"] == "u2@x.org"
    refute File.exists?(Path.join(ctx.uploads, "late.txt"))
  end

  test "a cut taken while people keep registering: every write lands, the cut verifies",
       %{root: root} = ctx do
    db = open(ctx)

    writers =
      for w <- 1..4 do
        Task.async(fn -> for n <- 1..15, do: register("w#{w}-#{n}") end)
      end

    Process.sleep(30)
    cut = Path.join(root, "cut")
    assert {:ok, manifest} = Backup.run(:datumo, [to: cut] ++ ctx.opts)
    Enum.each(writers, &Task.await(&1, 30_000))

    assert {:ok, _} = Backup.verify(cut)
    assert manifest["events"]["count"] in 2..61
    assert length(emails()) == 60

    # Every person in the cut has their email in the cut's vault.
    close(db)
    {:ok, _} = Restore.run(:datumo, [from: cut] ++ ctx.opts)
    db = open(ctx)
    :ok = Datumo.Store.Fact.await_indexes(db)
    restored = emails()
    assert length(restored) == manifest["events"]["count"] - 1
    assert Enum.all?(restored, fn {id, email} -> email == "#{id}@x.org" end)
  end

  test "the drill: a cut brought back where the app keeps its store, every event there",
       %{root: root} = ctx do
    db = open(ctx)
    for id <- ~w(u1 u2), do: register(id)
    cut = Path.join([root, "backup", "cut"])
    assert {:ok, _} = Backup.run(:datumo, [to: cut] ++ ctx.opts)
    close(db)

    # Where the drill runs, the app's data isn't there yet.
    assert {:error, [there]} = Datumo.Drill.run(:datumo, [from: cut] ++ ctx.opts)
    assert there =~ "already exists"

    File.rename!(ctx.store, ctx.store <> ".server")
    assert {:ok, %{events: 3}} = Datumo.Drill.run(:datumo, [from: cut] ++ ctx.opts)

    # A cut that doesn't match its manifest fails the drill.
    File.rm_rf!(ctx.store)
    [record | _] = Path.wildcard(Path.join([cut, "fact_db", "events", "*", "*"]))
    File.rm!(record)
    assert {:error, problems} = Datumo.Drill.run(:datumo, [from: cut] ++ ctx.opts)
    assert Enum.any?(problems, &(&1 =~ "missing"))
  end

  test "the drill brings back a store the app reaches through a symlink, and the symlink",
       %{root: root} = ctx do
    real = Path.join([root, "data", "moved", "fact_db"])
    link = Path.join([root, "data", "link", "fact_db"])
    {:ok, :created} = Datumo.Release.setup(:datumo, fact_path: real)
    File.mkdir_p!(Path.dirname(link))
    File.ln_s!(real, link)
    opts = Keyword.put(ctx.opts, :fact_path, link)

    db = open(%{ctx | store: real})
    cut = Path.join([root, "backup", "cut"])
    assert {:ok, _} = Backup.run(:datumo, [to: cut] ++ opts)
    close(db)

    File.rm!(link)
    File.rename!(real, real <> ".server")
    assert {:ok, %{events: 1}} = Datumo.Drill.run(:datumo, [from: cut] ++ opts)
    assert {:ok, ^real} = File.read_link(link)
  end

  test "verify finds a changed or missing file", %{root: root} = ctx do
    db = open(ctx)
    register("u1")
    cut = Path.join(root, "cut")
    {:ok, _} = Backup.run(:datumo, [to: cut] ++ ctx.opts)
    close(db)

    File.write!(Path.join([cut, "folders", "uploads", "plot.geojson"]), "changed")
    assert {:error, [problem]} = Backup.verify(cut)
    assert problem =~ "the folder uploads differs"

    [bucket | _] = File.ls!(Path.join([cut, "fact_db", "events"]))
    File.rm_rf!(Path.join([cut, "fact_db", "events", bucket]))
    assert {:error, problems} = Backup.verify(cut)
    assert Enum.any?(problems, &(&1 =~ "event record(s) the store's ledger lists are missing"))
  end

  test "restore refuses a store created elsewhere and an erasure ledger older than the cut",
       %{root: root} = ctx do
    db = open(ctx)
    register("u1")
    :ok = Personal.erase(T.Model, "u1", :all)
    cut = Path.join(root, "cut")
    {:ok, %{"erasures" => 1}} = Backup.run(:datumo, [to: cut] ++ ctx.opts)
    close(db)

    elsewhere = Keyword.put(ctx.opts, :fact_path, Path.join([root, "other", "fact_db"]))
    assert {:error, [moved]} = Restore.run(:datumo, [from: cut] ++ elsewhere)
    assert moved =~ "was created at #{ctx.store}"

    File.write!(ctx.opts[:personal][:ledger] |> elem(1) |> Keyword.fetch!(:path), "")
    assert {:error, [older]} = Restore.run(:datumo, [from: cut] ++ ctx.opts)
    assert older =~ "has 0 entries and had 1 at the cut"

    File.rm!(ctx.opts[:personal][:ledger] |> elem(1) |> Keyword.fetch!(:path))
    assert {:error, [missing]} = Restore.run(:datumo, [from: cut] ++ ctx.opts)
    assert missing =~ "is missing and had 1 entries"
  end

  test "a cut refuses a folder that exists and a store opened away from where it was created",
       %{root: root} = ctx do
    File.mkdir_p!(Path.join(root, "taken"))

    assert {:error, {:exists, _}} =
             Backup.run(:datumo, [to: Path.join(root, "taken")] ++ ctx.opts)

    copy = Path.join([root, "copy", "fact_db"])
    File.mkdir_p!(Path.dirname(copy))
    File.cp_r!(ctx.store, copy)

    assert {:error, {:moved, _}} =
             Backup.run(:datumo, [to: Path.join(root, "cut"), fact_path: copy] ++ ctx.opts)
  end
end
