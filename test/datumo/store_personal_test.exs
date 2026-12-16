defmodule Datumo.VaultTest do
  # The vault's contract, on both adapters.
  use ExUnit.Case, async: true

  alias Datumo.Vault

  setup do
    path = Path.join(System.tmp_dir!(), "datumo_vault_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(path) end)
    {:ok, memory} = Vault.Memory.start_link()
    {:ok, files} = Vault.Files.start_link(path: path)
    {:ok, vaults: [{Vault.Memory, memory}, {Vault.Files, files}], path: path}
  end

  test "a value comes back as JSON gives it back, pending or committed", %{vaults: vaults} do
    for v <- vaults do
      :ok =
        Vault.put(v, [
          %{ref: "s1.account.a", value: "Ana"},
          %{ref: "s1.account.b", value: ~D[2026-01-02]}
        ])

      :ok = Vault.commit(v, ["s1.account.a"])

      assert Vault.fetch(v, ["s1.account.a", "s1.account.b", "s9.account.x"]) ==
               %{"s1.account.a" => "Ana", "s1.account.b" => "2026-01-02"}
    end
  end

  test "claims: one holder per value; erasure releases them with the values", %{vaults: vaults} do
    for v <- vaults do
      :ok = Vault.put(v, [%{ref: "s1.account.a", value: "a@x"}, %{ref: "s1.eudr.b", value: "B"}])
      :ok = Vault.commit(v, ["s1.account.a", "s1.eudr.b"])
      assert {:ok, :new} = Vault.claim(v, "user_id.email", "d1", "u1", "s1.account.a")
      assert {:ok, :held} = Vault.claim(v, "user_id.email", "d1", "u1", "s1.account.a")
      assert {:error, :taken} = Vault.claim(v, "user_id.email", "d1", "u2", "s2.account.a")
      assert Vault.lookup(v, "user_id.email", "d1") == {:ok, "u1"}

      :ok = Vault.erase(v, "s1", "account")
      :ok = Vault.erase(v, "s1", "account")
      assert Vault.fetch(v, ["s1.account.a", "s1.eudr.b"]) == %{"s1.eudr.b" => "B"}
      assert Vault.lookup(v, "user_id.email", "d1") == :error
      assert {:ok, :new} = Vault.claim(v, "user_id.email", "d1", "u2", "s2.account.a")

      :ok = Vault.erase(v, "s1", :all)
      assert Vault.fetch(v, ["s1.eudr.b"]) == %{}
    end
  end

  test "the sweeper drops what a crash left pending, and its claims", %{vaults: vaults} do
    for v <- vaults do
      :ok = Vault.put(v, [%{ref: "s3.account.a", value: "c@x"}])
      {:ok, :new} = Vault.claim(v, "user_id.email", "d3", "u3", "s3.account.a")
      :ok = Vault.sweep(v, 60_000)
      assert Vault.lookup(v, "user_id.email", "d3") == {:ok, "u3"}
      :ok = Vault.sweep(v, -1)
      assert Vault.lookup(v, "user_id.email", "d3") == :error
      :ok = Vault.commit(v, ["s3.account.a"])
      assert Vault.fetch(v, ["s3.account.a"]) == %{}
    end
  end

  test "restrictions: kept until the purpose's values are erased", %{vaults: vaults} do
    for v <- vaults do
      :ok = Vault.restrict(v, "s1", "account")
      :ok = Vault.restrict(v, "s1", "contracts")
      :ok = Vault.restrict(v, "s2", "account")
      :ok = Vault.restrict(v, "s1", "account")

      assert Enum.sort(Vault.restrictions(v)) == [
               {"s1", "account"},
               {"s1", "contracts"},
               {"s2", "account"}
             ]

      :ok = Vault.erase(v, "s1", "account")
      assert Enum.sort(Vault.restrictions(v)) == [{"s1", "contracts"}, {"s2", "account"}]
      :ok = Vault.erase(v, "s2", :all)
      assert Vault.restrictions(v) == [{"s1", "contracts"}]
    end
  end

  test "files outlive the process, named by hashes only", %{path: path} do
    {:ok, pid} = Vault.Files.start_link(path: path <> "x")
    on_exit(fn -> File.rm_rf!(path <> "x") end)
    :ok = Vault.Files.put(pid, [%{ref: "abc.account.r", value: "secret@x"}])
    :ok = Vault.Files.commit(pid, ["abc.account.r"])
    GenServer.stop(pid)

    {:ok, pid} = Vault.Files.start_link(path: path <> "x")
    assert Vault.Files.fetch(pid, ["abc.account.r"]) == %{"abc.account.r" => "secret@x"}
    assert Path.wildcard(Path.join(path <> "x", "**/*secret*")) == []

    assert_raise ArgumentError, fn -> Vault.fetch({Vault.Files, pid}, ["../x.account.r"]) end
    assert_raise ArgumentError, fn -> Vault.fetch({Vault.Files, pid}, ["a.b"]) end
  end
end

defmodule Datumo.StorePersonalTest do
  # One model's layer at a time (it's found by the model): not async.
  use ExUnit.Case, async: false

  import Datumo.Query

  alias Datumo.Personal.Test, as: T
  alias Datumo.Store.Personal

  @secret String.duplicate("k", 32)

  setup do
    {:ok, inner} = Datumo.Store.Memory.start_link()

    start_supervised!(
      {Personal, model: T.Model, inner: inner, vault: {Datumo.Vault.Memory, []}, secret: @secret}
    )

    {:ok, inner: inner, store: {Personal, T.Model}}
  end

  defp register(store, id, email, name \\ "Ana") do
    Datumo.Store.append(
      store,
      [Datumo.Event.to_event(%T.UserRegistered{user_id: id, name: name, email: email})],
      {:none, 0}
    )
  end

  defp values(store, id),
    do: store |> Datumo.Store.read(tags(["user:#{id}"])) |> List.last() |> Map.get("event_data")

  test "the values stay out of the inner store; reads put them back", %{
    inner: inner,
    store: store
  } do
    {:ok, _} = register(store, "u1", "ana@example.com")

    [record] = Datumo.Store.read(inner, tags(["user:u1"]))
    assert %{"$personal" => ref} = record["event_data"]["email"]
    assert %{"$personal" => _} = record["event_data"]["name"]
    refute inspect(record) =~ "ana@example.com"
    refute ref |> String.split(".") |> hd() == "u1"
    assert record["event_tags"] == ["user:u1"]

    assert %{"user_id" => "u1", "name" => "Ana", "email" => "ana@example.com", "born_on" => nil} =
             values(store, "u1")
  end

  test "a unique value is one subject's: lookup finds it, another is refused", %{
    inner: inner,
    store: store
  } do
    {:ok, _} = register(store, "u1", "ana@example.com")
    assert {:error, :email_taken} = register(store, "u2", "  ANA@example.com ")
    assert Datumo.Store.read(inner, tags(["user:u2"])) == []
    assert {:ok, _} = register(store, "u1", "ana@example.com", "Ana María")

    assert Personal.lookup(T.Model, :email, "Ana@Example.com") == {:ok, "u1"}
    assert T.Model.lookup(:email, "ana@example.com") == {:ok, "u1"}
    assert T.Model.lookup({:user_id, :email}, "nobody@example.com") == :error
  end

  test "erased, the values read as forgotten and the claim is free", %{store: store} do
    {:ok, _} = register(store, "u1", "ana@example.com")
    :ok = Personal.erase(T.Model, "u1", :account)

    assert %{"user_id" => "u1", "name" => "", "email" => ""} = values(store, "u1")
    assert T.Model.lookup(:email, "ana@example.com") == :error
    assert {:ok, _} = register(store, "u2", "ana@example.com")
  end

  test "restricted, the values read as forgotten except to who declares the purpose", %{
    store: store
  } do
    {:ok, _} = register(store, "u1", "ana@example.com")
    {:ok, _} = register(store, "u2", "eva@example.com")
    :ok = Datumo.Store.subscribe(store, types(["UserRegistered"]))
    :ok = Personal.restrict(T.Model, "u1", :account)

    assert %{"name" => "", "email" => ""} = values(store, "u1")
    assert %{"email" => "eva@example.com"} = values(store, "u2")

    allowed = Personal.for_purposes(store, [:account])
    assert %{"name" => "Ana", "email" => "ana@example.com"} = values(allowed, "u1")
    assert Personal.for_purposes(store, []) == store
    assert Personal.for_purposes(:other, [:account]) == :other

    # Through the model: a view reads them only when it declares the purpose.
    assert T.Model.read("Email", "u1", :system) == ""
    assert T.Model.read("Email, while restricted", "u1", :system) == "ana@example.com"

    # A subscriber that didn't declare it sees them forgotten too.
    {:ok, _} = register(store, "u1", "ana@example.com", "Ana María")
    assert_receive {:datumo_event, %{"event_data" => %{"user_id" => "u1", "name" => ""}}}

    # The claim holds while restricted; erased, it's free.
    assert T.Model.lookup(:email, "ana@example.com") == {:ok, "u1"}
    :ok = Personal.erase(T.Model, "u1", :account)
    assert %{"name" => ""} = values(allowed, "u1")
    assert T.Model.lookup(:email, "ana@example.com") == :error
  end

  test "a refused append releases the claims it made", %{store: store} do
    {:ok, at} = register(store, "u1", "ana@example.com")
    {:ok, _} = register(store, "u1", "ana@example.com")

    assert {:error, :conflict} =
             Datumo.Store.append(
               store,
               [
                 Datumo.Event.to_event(%T.UserRegistered{user_id: "u3", email: "eva@example.com"})
               ],
               {tags(["user:u1"]), at}
             )

    assert T.Model.lookup(:email, "eva@example.com") == :error
    assert {:ok, _} = register(store, "u4", "eva@example.com")
  end

  test "after a crash before the commit, a start commits what an event holds", %{inner: inner} do
    c = :persistent_term.get({Personal, T.Model})
    :ok = Datumo.Vault.put(c.vault, [%{ref: "abc.account.r1", value: "x@example.com"}])

    {:ok, _} =
      Datumo.Store.append(
        inner,
        [
          %{
            type: "UserRegistered",
            data: %{"user_id" => "u9", "email" => %{"$personal" => "abc.account.r1"}},
            tags: ["user:u9"]
          }
        ],
        {:none, 0}
      )

    :ok = Personal.reconcile(T.Model)
    :ok = Datumo.Vault.sweep(c.vault, -1)

    assert Datumo.Vault.fetch(c.vault, ["abc.account.r1"]) == %{
             "abc.account.r1" => "x@example.com"
           }
  end

  test "a subscriber gets the values", %{store: store} do
    :ok = Datumo.Store.subscribe(store, types(["UserRegistered"]))
    {:ok, _} = register(store, "u1", "ana@example.com")
    assert_receive {:datumo_event, %{"event_data" => %{"email" => "ana@example.com"}}}, 2_000
  end

  test "a decision with personal fields is written only through the layer", %{
    inner: inner,
    store: store
  } do
    cmd = %T.Register{user_id: "u1", name: "Ana", email: "ana@example.com"}

    assert {:error, :personal_data_unprotected} =
             ExUnit.CaptureLog.with_log(fn -> Datumo.Decide.execute(inner, T.Decider, cmd) end)
             |> elem(0)

    assert Datumo.Store.read(inner, types(["UserRegistered"])) == []
    assert {:ok, [_]} = Datumo.Decide.execute(store, T.Decider, cmd)
    assert Personal.over(T.Model, inner) == store
  end

  test "an event whose implementation isn't loaded yet is still seen as personal", %{
    inner: inner
  } do
    # In dev and test a module loads when first used: the guard must load it,
    # or the first such event of a run is written in the clear.
    impl = Datumo.Event.impl_for(%T.LateRegistered{})
    :code.delete(impl)
    :code.purge(impl)
    refute :erlang.module_loaded(impl)

    cmd = %T.Register{user_id: "u1", email: "ana@example.com"}

    assert {:error, :personal_data_unprotected} =
             ExUnit.CaptureLog.with_log(fn ->
               Datumo.Decide.execute(inner, T.LateDecider, cmd)
             end)
             |> elem(0)

    assert Datumo.Store.read(inner, types(["LateRegistered"])) == []
  end

  test "a scenario refuses another subject's unique value, as the store does" do
    personal = Datumo.Model.personal(T.Model.__datumo_model__())
    given = Datumo.Scenario.given([%T.UserRegistered{user_id: "u1", email: "ana@example.com"}])

    taken = %T.Register{user_id: "u2", email: " Ana@example.com"}
    again = %T.Register{user_id: "u1", email: "ana@example.com"}

    assert Datumo.Scenario.decide(given, T.Decider, taken, personal: personal).value ==
             {:error, :email_taken}

    assert {:ok, [_]} = Datumo.Scenario.decide(given, T.Decider, again, personal: personal).value
    assert {:ok, [_]} = Datumo.Scenario.decide(given, T.Decider, taken).value
  end
end

defmodule Datumo.StorePersonalConformanceTest do
  # The store contract holds through the layer.
  use ExUnit.Case, async: false

  use Datumo.Store.Conformance,
    name: "personal",
    store:
      (
        {:ok, inner} = Datumo.Store.Memory.start_link()

        start_supervised!(
          {Datumo.Store.Personal,
           model: Datumo.Personal.Test.Model,
           inner: inner,
           vault: {Datumo.Vault.Memory, []},
           secret: String.duplicate("k", 32)}
        )

        {Datumo.Store.Personal, Datumo.Personal.Test.Model}
      )
end

defmodule Datumo.AppPersonalTest do
  use ExUnit.Case, async: true

  test "a model with personal fields needs `personal:`; with it, the layer starts first" do
    assert_raise ArgumentError, ~r/declares personal fields/, fn ->
      Datumo.App.init(model: Datumo.Personal.Test.Model, store: "db")
    end

    personal = [vault: {Datumo.Vault.Memory, []}, secret: String.duplicate("k", 32)]

    {:ok, {_flags, [indexes, layer | _]}} =
      Datumo.App.init(model: Datumo.Personal.Test.Model, store: "db", personal: personal)

    assert indexes.id == :indexes
    assert layer.id == {Datumo.Store.Personal, Datumo.Personal.Test.Model}
  end
end

defmodule Datumo.LedgerTest do
  use ExUnit.Case, async: false
  import Datumo.Query

  alias Datumo.Personal.Test, as: T
  alias Datumo.Store.Personal

  @secret String.duplicate("k", 32)

  setup do
    root = Path.join(System.tmp_dir!(), "datumo_ledger_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(root) end)
    {:ok, inner} = Datumo.Store.Memory.start_link()
    {:ok, root: root, inner: inner}
  end

  defp start(root, inner) do
    start_supervised!(
      {Personal,
       model: T.Model,
       inner: inner,
       vault: {Datumo.Vault.Files, path: Path.join(root, "vault")},
       ledger: {Datumo.Ledger.Files, path: Path.join(root, "ledger/erasures.jsonl")},
       secret: @secret},
      id: :layer
    )
  end

  defp email_for(id, purposes),
    do:
      {Personal, T.Model}
      |> Personal.for_purposes(purposes)
      |> Datumo.Store.read(tags(["user:#{id}"]))
      |> List.last()
      |> get_in(["event_data", "email"])

  defp email(id),
    do:
      {Personal, T.Model}
      |> Datumo.Store.read(tags(["user:#{id}"]))
      |> List.last()
      |> get_in(["event_data", "email"])

  test "an erasure outlives a restore of the vault from an older backup", %{
    root: root,
    inner: inner
  } do
    start(root, inner)

    for id <- ["u1", "u2"] do
      {:ok, _} =
        Datumo.Store.append(
          {Personal, T.Model},
          [
            Datumo.Event.to_event(%T.UserRegistered{user_id: id, name: "N", email: "#{id}@x.org"})
          ],
          {:none, 0}
        )
    end

    # The night's backup, then the erasure.
    File.cp_r!(Path.join(root, "vault"), Path.join(root, "backup"))
    :ok = Personal.erase(T.Model, "u1", :account)
    assert email("u1") == ""

    ledger = File.read!(Path.join(root, "ledger/erasures.jsonl"))
    refute ledger =~ "u1"
    assert ledger =~ ~s("purpose":"account")

    # The vault is lost and restored from the backup: u1's values are back on disk.
    stop_supervised!(:layer)
    File.rm_rf!(Path.join(root, "vault"))
    File.cp_r!(Path.join(root, "backup"), Path.join(root, "vault"))

    # Starting again erases them before anything reads.
    start(root, inner)
    assert email("u1") == ""
    assert email("u2") == "u2@x.org"
  end

  test "a restriction outlives a restore too", %{root: root, inner: inner} do
    start(root, inner)

    {:ok, _} =
      Datumo.Store.append(
        {Personal, T.Model},
        [Datumo.Event.to_event(%T.UserRegistered{user_id: "u1", name: "N", email: "u1@x.org"})],
        {:none, 0}
      )

    File.cp_r!(Path.join(root, "vault"), Path.join(root, "backup"))
    :ok = Personal.restrict(T.Model, "u1", :account)
    assert email("u1") == ""

    stop_supervised!(:layer)
    File.rm_rf!(Path.join(root, "vault"))
    File.cp_r!(Path.join(root, "backup"), Path.join(root, "vault"))
    start(root, inner)

    assert email("u1") == ""
    assert email_for("u1", [:account]) == "u1@x.org"
  end

  test "a line cut short by a crash is skipped", %{root: root} do
    path = Path.join(root, "l.jsonl")
    File.mkdir_p!(root)
    File.write!(path, ~s({"subject":"a","purpose":"all","at":"x"}\n{"subj))
    {:ok, pid} = Datumo.Ledger.Files.start_link(path: path)
    assert [%{"subject" => "a"}] = Datumo.Ledger.entries({Datumo.Ledger.Files, pid})
    :ok = Datumo.Ledger.append({Datumo.Ledger.Files, pid}, %{"subject" => "b", "purpose" => "p"})

    assert Enum.map(Datumo.Ledger.entries({Datumo.Ledger.Files, pid}), & &1["subject"]) == [
             "a",
             "b"
           ]
  end
end
