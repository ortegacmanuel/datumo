defmodule Datumo.Erasure.EndToEndTest do
  use ExUnit.Case, async: false

  alias Datumo.Entry

  @secret String.duplicate("s", 32)
  @member %{id: "m1", role: :member}
  @other %{id: "m2", role: :member}
  @admin %{id: "a1", role: :admin}

  setup do
    :persistent_term.put({Host.Packs.Erasure, :test}, self())
    on_exit(fn -> :persistent_term.erase({Host.Packs.Erasure, :test}) end)
    {:ok, inner} = Datumo.Store.Memory.start_link()

    start_supervised!(
      {Datumo.App,
       model: Host.Model,
       store: inner,
       personal: [
         vault: {Datumo.Vault.Memory, []},
         ledger: {Datumo.Ledger.Memory, []},
         secret: @secret
       ]}
    )

    {:ok, store: {Datumo.Store.Personal, Host.Model}}
  end

  defp execute(store, name, params, actor),
    do: Entry.execute(Host.Model.__datumo_model__(), store, Host.Identity, name, params, actor)

  defp read(store, name, args, actor),
    do: Entry.read(Host.Model.__datumo_model__(), store, Host.Identity, name, args, actor)

  defp eventually(fun, tries \\ 50) do
    case fun.() do
      {:ok, value} ->
        value

      _ when tries > 0 ->
        Process.sleep(50)
        eventually(fun, tries - 1)

      other ->
        flunk("never: #{inspect(other)}")
    end
  end

  test "a member asks to be forgotten: the account is erased now, the contracts deferred", %{
    store: store
  } do
    {:ok, _} =
      execute(store, "Register", %{member_id: "m1", name: "Ana", email: "ana@x.org"}, @member)

    signed_on = Date.add(Date.utc_today(), -365)

    {:ok, _} =
      execute(
        store,
        "Sign contract",
        %{member_id: "m1", signer: "Ana", signed_on: signed_on},
        @member
      )

    # Before asking, the person sees what asking would do: the account
    # erased, the contracts kept five years from signing, and why.
    held = read(store, "datumo.erasure/Personal data held", %{subject_id: "m1"}, @member)
    kept_until = Datumo.Erasure.Rules.plus(signed_on, [5, "years"])

    assert %{
             subject_id: "m1",
             purposes: [
               %{purpose: "account", holds: true, on_request: :erase, status: nil},
               %{
                 purpose: "contracts",
                 holds: true,
                 on_request: :keep,
                 until: ^kept_until,
                 ground: "Commercial code: 5 years"
               }
             ]
           } = held

    # Nobody else sees it.
    assert read(store, "datumo.erasure/Personal data held", %{subject_id: "m1"}, @other) == nil

    # Another member may not ask for m1.
    assert {:error, %Ecto.Changeset{errors: [subject_id: _]}} =
             execute(store, "datumo.erasure/Request erasure", %{subject_id: "m1"}, @other)

    {:ok, events} = execute(store, "datumo.erasure/Request erasure", %{subject_id: "m1"}, @member)

    assert [
             %Datumo.Erasure.Events.ErasureRequested{purpose: "account"},
             %Datumo.Erasure.Events.ErasureDeferred{purpose: "contracts", until: until}
           ] = events

    assert until == Datumo.Erasure.Rules.plus(signed_on, [5, "years"])

    # The automation erases the account, tells the recipients, records it.
    # The person is told first, while the app can still reach them.
    assert_receive {:told, %{subject_id: "m1", purpose: "account"}}, 5_000
    assert_receive {:notified, %{subject_id: "m1", purpose: "account"}}, 5_000

    record =
      eventually(fn ->
        rows = read(store, "datumo.erasure/Erasure record", "m1", @admin)
        done = Enum.map(rows, & &1.outcome)
        if :completed in done and :restricted in done, do: {:ok, rows}, else: :not_yet
      end)

    assert Enum.sort(Enum.map(record, &{&1.outcome, &1.purpose})) == [
             {:completed, "account"},
             {:deferred, "contracts"},
             {:requested, "account"},
             {:restricted, "contracts"}
           ]

    assert %{"member_id" => "m1", "name" => "", "email" => ""} =
             read(store, "Member", "m1", @member)

    # The contracts' signer is kept until its period ends, restricted: only
    # the view that declares the purpose reads it.
    [signed] =
      Datumo.Store.read(
        store,
        Datumo.Query.types(["ContractSigned"]) |> Datumo.Query.tags(["member:m1"])
      )

    assert signed["event_data"]["signer"] == ""
    assert read(store, "Contract signers", "m1", @admin) == ["Ana"]

    # The erasure is in the ledger, for restores.
    c = :persistent_term.get({Datumo.Store.Personal, Host.Model})

    assert Enum.sort(Enum.map(Datumo.Ledger.entries(c.ledger), &{&1["kind"], &1["purpose"]})) ==
             [{"erase", "account"}, {"restrict", "contracts"}]

    assert %{purposes: [%{purpose: "account", status: :erased}, %{status: :deferred}]} =
             read(store, "datumo.erasure/Personal data held", %{subject_id: "m1"}, @member)

    # The record is an admin's to read here (`access:`).
    assert {:error, :forbidden} = read(store, "datumo.erasure/Erasure record", "m1", @member)

    # Served wider, each reads only whom they may ask for (`may_request?`):
    # the person their own, an admin anyone's; another member nothing.
    alias Datumo.Erasure.ErasureRecord
    assert Enum.all?(record, &(&1.subject_id == "m1"))
    assert ErasureRecord.visible?(record, @member)
    assert ErasureRecord.visible?(record, @admin)
    refute ErasureRecord.visible?(record, @other)
    assert ErasureRecord.visible?([], @other)
  end

  test "an admin records a request that came by email, from the day it was received", %{
    store: store
  } do
    {:ok, _} =
      execute(store, "Register", %{member_id: "m2", name: "Bea", email: "bea@x.org"}, @other)

    received = Date.add(Date.utc_today(), -10)
    tomorrow = Date.add(Date.utc_today(), 1)

    # Not a member's to record, and never in the future.
    assert {:error, :forbidden} =
             execute(
               store,
               "datumo.erasure/Record erasure request",
               %{subject_id: "m2", received_on: received},
               @other
             )

    assert {:error, %Ecto.Changeset{errors: [received_on: _]}} =
             execute(
               store,
               "datumo.erasure/Record erasure request",
               %{subject_id: "m2", received_on: tomorrow},
               @admin
             )

    {:ok, [%Datumo.Erasure.Events.ErasureRequested{purpose: "account", due_on: due}]} =
      execute(
        store,
        "datumo.erasure/Record erasure request",
        %{subject_id: "m2", purposes: ["account"], received_on: received},
        @admin
      )

    assert due == Datumo.Erasure.Rules.plus(received, [1, "months"])
  end
end
