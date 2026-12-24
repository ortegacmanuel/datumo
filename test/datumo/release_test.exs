defmodule Datumo.ReleaseTest do
  # Creates FACT stores in temporary folders: not async.
  use ExUnit.Case, async: false

  alias Datumo.Release

  @people Datumo.Personal.Test.Model
  @jobs Datumo.Jobs.Model
  @secret String.duplicate("s", 32)

  setup do
    root = Path.join(System.tmp_dir!(), "dr" <> Base.encode32(:crypto.strong_rand_bytes(5)))
    File.mkdir_p!(root)
    on_exit(fn -> File.rm_rf!(root) end)
    {:ok, root: root}
  end

  defp opts(root, more \\ []),
    do: Keyword.merge([fact_path: Path.join([root, "data", "fact_db"]), model: @jobs], more)

  describe "setup" do
    test "creates the store once, where FACT records it", %{root: root} do
      path = Path.join([root, "data", "fact_db"])
      assert {:ok, :created} = Release.setup(:datumo, opts(root))
      assert {:ok, :exists} = Release.setup(:datumo, opts(root))
      assert Datumo.Store.Fact.recorded_path(path) == {:ok, path}
    end

    test "refuses a relative path, one not ending in /fact_db, and one too long", %{root: root} do
      assert_raise RuntimeError, ~r/isn't absolute/, fn ->
        Release.setup(:datumo, fact_path: "data/fact_db")
      end

      assert_raise RuntimeError, ~r/doesn't end in \/fact_db/, fn ->
        Release.setup(:datumo, fact_path: Path.join(root, "store"))
      end

      long = Path.join([root, String.duplicate("x", 90), "fact_db"])

      assert_raise RuntimeError, ~r/too long for FACT's lock socket/, fn ->
        Release.setup(:datumo, fact_path: long)
      end
    end
  end

  describe "preflight" do
    test "no store yet: says to run setup", %{root: root} do
      assert_raise RuntimeError, ~r/no store .* run Datumo.Release.setup first/, fn ->
        Release.preflight(:datumo, opts(root))
      end
    end

    test "a store where it was created passes; a copy elsewhere doesn't; a symlink to it does",
         %{root: root} do
      {:ok, :created} = Release.setup(:datumo, opts(root))
      assert :ok = Release.preflight(:datumo, opts(root))

      copy = Path.join([root, "copy", "fact_db"])
      File.mkdir_p!(Path.dirname(copy))
      File.cp_r!(Path.join([root, "data", "fact_db"]), copy)

      assert_raise RuntimeError, ~r/was created at .*data\/fact_db.* put it back/s, fn ->
        Release.preflight(:datumo, fact_path: copy, model: @jobs)
      end

      linked = Path.join([root, "linked", "fact_db"])
      File.mkdir_p!(Path.dirname(linked))
      File.ln_s!(Path.join([root, "data", "fact_db"]), linked)
      assert :ok = Release.preflight(:datumo, fact_path: linked, model: @jobs)
    end

    test "personal data: the layer, its secret and its ledger", %{root: root} do
      {:ok, :created} = Release.setup(:datumo, opts(root))
      vault = Path.join([root, "data", "vault"])
      good_ledger = {Datumo.Ledger.Files, path: Path.join([root, "ledger", "erasures.jsonl"])}
      base = opts(root, model: @people)

      assert_raise RuntimeError, ~r/configure `config :datumo, :personal`/, fn ->
        Release.preflight(:datumo, base)
      end

      personal = [vault: {Datumo.Vault.Files, path: vault}, ledger: good_ledger, secret: @secret]
      assert :ok = Release.preflight(:datumo, base ++ [personal: personal])

      System.delete_env("DATUMO_RELEASE_TEST_SECRET")

      assert_raise RuntimeError, ~r/DATUMO_RELEASE_TEST_SECRET isn't set/, fn ->
        Release.preflight(
          :datumo,
          base ++ [personal: Keyword.put(personal, :secret, {:env, "DATUMO_RELEASE_TEST_SECRET"})]
        )
      end

      assert_raise RuntimeError, ~r/shorter than 32 bytes/, fn ->
        Release.preflight(:datumo, base ++ [personal: Keyword.put(personal, :secret, "short")])
      end

      inside = {Datumo.Ledger.Files, path: Path.join([root, "data", "erasures.jsonl"])}

      assert_raise RuntimeError, ~r/is inside .* with the store/, fn ->
        Release.preflight(:datumo, base ++ [personal: Keyword.put(personal, :ledger, inside)])
      end

      File.mkdir_p!(vault)
      File.write!(Path.join(vault, "something"), "x")

      assert_raise RuntimeError, ~r/holds values but there is no `ledger:`/, fn ->
        Release.preflight(:datumo, base ++ [personal: Keyword.delete(personal, :ledger)])
      end
    end
  end

  describe "freeze" do
    test "a lock frozen before field types gets them on the server, nothing else changing",
         %{root: root} do
      model = Datumo.FreezeTest.TypedModel
      lock = Path.join([root, "state", "events.lock.json"])
      File.mkdir_p!(Path.dirname(lock))

      assert {:ok, [_ | _]} = Release.freeze(:datumo, model: model, to: lock)
      typed = Datumo.Freeze.read(lock)
      untyped = Map.new(typed, fn {type, c} -> {type, Map.delete(c, :types)} end)
      assert untyped != typed
      Datumo.Freeze.write(lock, untyped)

      assert {:ok, []} = Release.freeze(:datumo, model: model, to: lock)
      assert Datumo.Freeze.read(lock) == typed
    end

    test "freezes into the deployed lock; a changed frozen event fails the check",
         %{root: root} do
      lock = Path.join([root, "state", "events.lock.json"])
      File.mkdir_p!(Path.dirname(lock))

      assert :ok = Release.freeze_check(:datumo, model: @jobs, against: lock)
      assert {:ok, [_ | _]} = Release.freeze(:datumo, model: @jobs, to: lock)
      assert {:ok, []} = Release.freeze(:datumo, model: @jobs, to: lock)
      assert :ok = Release.freeze_check(:datumo, model: @jobs, against: lock)

      frozen = Datumo.Freeze.read(lock)
      {type, contract} = Enum.at(frozen, 0)

      Datumo.Freeze.write(
        lock,
        Map.put(frozen, type, Map.put(contract, :fields, ["something_else"]))
      )

      assert_raise RuntimeError, ~r/freeze check failed/, fn ->
        Release.freeze_check(:datumo, model: @jobs, against: lock)
      end
    end
  end
end

defmodule Datumo.HealthTest do
  use ExUnit.Case, async: false

  import Plug.Test

  @opts Datumo.Health.init(model: Datumo.Jobs.Model, database: "no_such_store")

  test "503 with what's missing, nothing else; other paths pass through" do
    conn = Datumo.Health.call(conn(:get, "/up"), @opts)
    assert conn.status == 503
    assert conn.resp_body == "store"
    assert conn.halted

    other = Datumo.Health.call(conn(:get, "/books"), @opts)
    refute other.halted
    assert other.status == nil
  end

  test "the runtime counts once Datumo.App is up with its processors" do
    refute Datumo.Health.status(model: Datumo.Jobs.Model, database: "x").runtime
    {:ok, store} = Datumo.Store.Memory.start_link()

    start_supervised!({Datumo.App, model: Datumo.Jobs.Model, store: store, start?: false})

    assert %{runtime: true, personal: true, store: false} =
             Datumo.Health.status(model: Datumo.Jobs.Model, database: "x")
  end
end
