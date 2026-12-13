defmodule Datumo.Store.CopyTest do
  # The layer is one per model (persistent_term): not async.
  use ExUnit.Case, async: false

  alias Datumo.Personal.Test, as: T
  alias Datumo.Store
  alias Datumo.Store.{Copy, Personal}

  @secret String.duplicate("k", 32)

  setup do
    {:ok, from} = Store.Memory.start_link()
    {:ok, to} = Store.Memory.start_link()

    start_supervised!(
      {Personal,
       model: T.Model,
       inner: to,
       vault: {Datumo.Vault.Memory, []},
       ledger: {Datumo.Ledger.Memory, []},
       secret: @secret}
    )

    {:ok, from: from, to: to, layer: {Personal, T.Model}}
  end

  # Records an app wrote before it declared the fields personal: the values
  # in the clear, and a tag on the email.
  defp legacy(store, id, email) do
    {:ok, _} =
      Store.append(
        store,
        [
          %{
            type: "UserRegistered",
            data: %{"user_id" => id, "name" => "Name #{id}", "email" => email, "born_on" => nil},
            tags: ["user:#{id}", "email:#{email}"]
          }
        ],
        {:none, 0}
      )
  end

  defp other(store),
    do:
      {:ok, _} = Store.append(store, [%{type: "Other", data: %{"n" => 1}, tags: []}], {:none, 0})

  test "adopting: the values go to the vault, the email tag goes, the rest stays",
       %{from: from, to: to, layer: layer} do
    legacy(from, "u1", "a@x")
    other(from)
    legacy(from, "u2", "b@x")

    assert {:ok, report} = Copy.run(from, to, model: T.Model, personal: layer, adopt: true)

    assert report["copied"] == 3
    assert report["adopted"] == ["UserRegistered"]

    assert report["dropped_tags"] == [
             %{"type" => "UserRegistered", "tag" => "email", "events" => 2}
           ]

    refute inspect(report) =~ "a@x"

    [r1, r2, r3] = Store.read(to, :all)
    assert r1["event_tags"] == ["user:u1"]
    assert %{"$personal" => _} = r1["event_data"]["email"]
    assert r2["event_type"] == "Other"
    assert r1["event_metadata"]["copied_from"]["store_position"] == 1
    assert is_binary(r1["event_metadata"]["recorded_at"])
    refute inspect(r3) =~ "b@x"

    # Through the layer, the same values; unique ones claimed.
    assert [%{"event_data" => %{"email" => "a@x", "name" => "Name u1"}}, _, _] =
             Store.read(layer, :all)

    assert Personal.lookup(T.Model, :email, "B@x ") == {:ok, "u2"}
  end

  test "without adopting, a value in the clear stops the copy", %{
    from: from,
    to: to,
    layer: layer
  } do
    legacy(from, "u1", "a@x")

    assert Copy.run(from, to, model: T.Model, personal: layer) ==
             {:error, {:personal_in_the_clear, ["UserRegistered"]}}

    assert Store.read(to, :all) == []
  end

  test "a subject erased before the copy stays erased after it", %{
    from: from,
    to: to,
    layer: layer
  } do
    legacy(from, "u1", "a@x")
    legacy(from, "u2", "b@x")
    :ok = Personal.erase(T.Model, "u2", :account)

    assert {:ok, _} = Copy.run(from, to, model: T.Model, personal: layer, adopt: true)

    assert [%{"event_data" => %{"email" => "a@x"}}, %{"event_data" => %{"email" => ""}}] =
             Store.read(layer, :all)

    assert Personal.lookup(T.Model, :email, "b@x") == :error
  end

  test "the target must be empty; two holders of a unique value stop it",
       %{from: from, to: to, layer: layer} do
    other(to)
    assert Copy.run(from, to, model: T.Model, personal: layer) == {:error, :target_not_empty}

    {:ok, to2} = Store.Memory.start_link()
    legacy(from, "u1", "a@x")
    legacy(from, "u2", "a@x")
    # The layer writes to `to`; aim a second one at to2 through a fresh model start.
    stop_supervised!({Personal, T.Model})

    start_supervised!(
      {Personal, model: T.Model, inner: to2, vault: {Datumo.Vault.Memory, []}, secret: @secret}
    )

    assert {:error, {:append_failed, 1, :email_taken}} =
             Copy.run(from, to2, model: T.Model, personal: layer, adopt: true)
  end

  test "a store with no personal types is copied as it is", %{from: from, to: to, layer: layer} do
    other(from)
    other(from)

    assert {:ok, %{"copied" => 2, "adopted" => []}} =
             Copy.run(from, to, model: T.Model, personal: layer)
  end
end

defmodule Datumo.Store.CopyFactTest do
  use ExUnit.Case, async: false

  alias Datumo.Personal.Test, as: T
  alias Datumo.Store
  alias Datumo.Store.{Copy, Personal}

  setup do
    dir = Path.join(System.tmp_dir!(), "datumo_copy_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, tmp_dir: dir}
  end

  defp fact(dir, name) do
    path = Path.join(dir, name)
    Mix.Task.rerun("fact.create", ["--path", path, "--name", name, "--quiet"])
    {:ok, db} = Fact.open(path)
    db
  end

  test "FACT to FACT: positions and times kept in the metadata; values adopted", %{tmp_dir: dir} do
    from = fact(dir, "copy_from")
    to = fact(dir, "copy_to")

    {:ok, _} =
      Store.append(
        from,
        [
          %{type: "Other", data: %{"n" => 1}, tags: ["x"]},
          %{
            type: "UserRegistered",
            data: %{"user_id" => "u1", "name" => "Ana", "email" => "a@x", "born_on" => nil},
            tags: ["user:u1", "email:a@x"]
          }
        ],
        {:none, 0}
      )

    start_supervised!(
      {Personal,
       model: T.Model,
       inner: to,
       vault: {Datumo.Vault.Files, path: Path.join(dir, "vault")},
       secret: String.duplicate("k", 32)}
    )

    [_genesis, old_other, _] = Store.read(from, :all)

    assert {:ok, %{"copied" => 2, "adopted" => ["UserRegistered"]}} =
             Copy.run(from, to, model: T.Model, personal: {Personal, T.Model}, adopt: true)

    [_genesis, other, user] = Store.read(to, :all)
    assert other["event_tags"] == ["x"]

    assert other["event_metadata"]["recorded_at"] ==
             DateTime.to_iso8601(DateTime.from_unix!(old_other["store_timestamp"], :microsecond))

    assert user["event_tags"] == ["user:u1"]
    refute inspect(Store.read(to, :all)) =~ "a@x"

    assert [_, _, %{"event_data" => %{"email" => "a@x"}}] = Store.read({Personal, T.Model}, :all)
  end

  test "with_fact: the copy has the source's name, and neither keeps its lock",
       %{tmp_dir: dir} do
    from = Path.join(dir, "app_db")
    Mix.Task.rerun("fact.create", ["--path", from, "--quiet"])

    # Another name would be another database to the app: refused, nothing made.
    assert_raise ArgumentError, ~r/must be a folder named app_db/, fn ->
      Copy.with_fact(from, Path.join(dir, "app_db_copy"), fn _, _ -> :ok end)
    end

    refute File.exists?(Path.join(dir, "app_db_copy"))
    assert_reopens(from)

    to = Path.join([dir, "copy", "app_db"])

    assert Copy.with_fact(from, to, fn _from_db, to_db ->
             {:ok, context} = Fact.Registry.get_context(to_db)
             context.database_name
           end) == "app_db"

    assert_reopens(from)

    # Opened alone, the copy is the app's database by name.
    await_closed("app_db")
    {:ok, db} = Fact.open(to)
    assert Fact.Registry.get_database_id("app_db") == {:ok, db}
    Fact.close(db)

    # Closed even when the copy raises.
    assert_raise RuntimeError, fn ->
      Copy.with_fact(from, Path.join([dir, "again", "app_db"]), fn _, _ -> raise "boom" end)
    end

    assert_reopens(from)
  end

  # Closed: nothing in this VM holds it, so it opens again, by its name. The
  # registry drops a closed database's names a moment later, not at once.
  defp assert_reopens(path) do
    await_closed(Path.basename(path))
    {:ok, db} = Fact.open(path)
    Fact.close(db)
  end

  defp await_closed(name, tries \\ 100) do
    case Fact.Registry.get_database_id(name) do
      {:error, :not_found} ->
        :ok

      {:ok, _} when tries > 0 ->
        Process.sleep(10)
        await_closed(name, tries - 1)

      held ->
        flunk("#{name} is still open: #{inspect(held)}")
    end
  end
end
