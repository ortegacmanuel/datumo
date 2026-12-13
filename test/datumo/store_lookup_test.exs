defmodule Datumo.Store.LookupTest do
  # The layer is one per model (persistent_term): not async.
  use ExUnit.Case, async: false

  alias Datumo.Personal.Test.LookupModel
  alias Datumo.Store
  alias Datumo.Store.{Copy, Personal}

  @secret String.duplicate("k", 32)

  setup do
    {:ok, from} = Store.Memory.start_link()
    {:ok, to} = Store.Memory.start_link()

    start_supervised!(
      {Personal,
       model: LookupModel,
       inner: to,
       vault: {Datumo.Vault.Memory, []},
       ledger: {Datumo.Ledger.Memory, []},
       secret: @secret}
    )

    {:ok, from: from, to: to, layer: {Personal, LookupModel}}
  end

  defp opened(id, email),
    do: %{
      type: "AccountOpened",
      data: %{"account_id" => id, "email" => email},
      tags: ["account:#{id}"]
    }

  defp approved(plan, by),
    do: %{
      type: "PlanApproved",
      data: %{"plan_id" => plan, "approved_by" => by},
      tags: ["plan:#{plan}"]
    }

  defp append(store, events), do: {:ok, _} = Store.append(store, events, {:none, 0})

  test "the subject is whoever holds the value; erasing them forgets it", %{layer: layer, to: to} do
    append(layer, [opened("a1", "ana@x")])
    append(layer, [approved("p1", " Ana@X ")])

    [account, raw] = Store.read(to, :all)
    assert %{"$personal" => ref} = raw["event_data"]["approved_by"]
    refute inspect(raw) =~ "ana"

    # Under the account's key, like its email.
    %{"$personal" => email_ref} = account["event_data"]["email"]
    assert hd(String.split(ref, ".")) == hd(String.split(email_ref, "."))

    assert [_, %{"event_data" => %{"approved_by" => " Ana@X "}}] = Store.read(layer, :all)

    :ok = Personal.erase(LookupModel, "a1", :account)
    assert [_, %{"event_data" => %{"approved_by" => ""}}] = Store.read(layer, :all)
  end

  test "held by nobody: forgotten on the way in, never stored", %{layer: layer, to: to} do
    append(layer, [approved("p1", "nobody@x")])
    assert [%{"event_data" => %{"approved_by" => ""}}] = Store.read(to, :all)
  end

  test "found in the same append, before the vault has it", %{layer: layer} do
    append(layer, [opened("a1", "ana@x"), approved("p1", "ana@x")])
    assert [_, %{"event_data" => %{"approved_by" => "ana@x"}}] = Store.read(layer, :all)
  end

  test "the copy adopts a retired type string, keeps its tags, forgets what nobody holds",
       %{from: from, to: to, layer: layer} do
    # Legacy records, in the clear: an account, then plans it and nobody approved.
    append(from, [opened("a1", "ana@x")])
    append(from, [approved("p1", "ANA@x")])
    append(from, [approved("p2", "gone@x")])

    assert {:ok, report} = Copy.run(from, to, model: LookupModel, personal: layer, adopt: true)
    assert report["adopted"] == ["AccountOpened", "PlanApproved"]
    assert report["dropped_tags"] == []

    assert report["forgotten_unheld"] == [
             %{"type" => "PlanApproved", "field" => "approved_by", "events" => 1}
           ]

    refute inspect(report) =~ "@x"

    [_, p1, p2] = Store.read(to, :all)
    assert p1["event_tags"] == ["plan:p1"]
    assert %{"$personal" => _} = p1["event_data"]["approved_by"]
    assert p2["event_data"]["approved_by"] == ""

    assert [_, %{"event_data" => %{"approved_by" => "ANA@x"}}, _] = Store.read(layer, :all)

    :ok = Personal.erase(LookupModel, "a1", :account)
    assert [_, %{"event_data" => %{"approved_by" => ""}}, _] = Store.read(layer, :all)
  end
end
