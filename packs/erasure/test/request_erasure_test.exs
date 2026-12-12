defmodule Datumo.Erasure.RequestErasureTest do
  # The deferral's date, read from the app's events: these givens are an
  # app's, so they live here rather than in the pack's model scenarios.
  use ExUnit.Case, async: true

  alias Datumo.Erasure.Events.{ErasureDeferred, ErasureRequested}
  alias Datumo.Erasure.RequestErasure
  alias Datumo.Erasure.RequestErasure.Decider

  @contracts %{
    "purpose" => "contracts",
    "retain" => [5, "years"],
    "from" => "signed_on",
    "ground" => "Commercial code: 5 years",
    "holders" => [%{"type" => "ContractSigned", "tag" => "member"}]
  }
  @invoices %{
    "purpose" => "invoices",
    "retain" => [6, "years"],
    "holders" => [%{"type" => "InvoiceSent", "tag" => "member"}]
  }

  defp decide(given, rule) do
    cmd = %RequestErasure{
      subject_id: "m1",
      purposes: [],
      received_on: ~D[2026-12-12],
      rules: [rule]
    }

    Datumo.Scenario.given(given) |> Datumo.Scenario.decide(Decider, cmd) |> Map.fetch!(:value)
  end

  defp signed(on, id \\ "m1"),
    do: %{
      type: "ContractSigned",
      data: %{"member_id" => id, "signed_on" => on},
      tags: ["member:#{id}"]
    }

  test "deferred to the end of the period from the latest date field" do
    assert {:ok, [%ErasureDeferred{until: ~D[2030-06-30], ground: "Commercial code: 5 years"}]} =
             decide(
               [signed("2024-03-01"), signed("2025-06-30"), signed("2029-01-01", "m2")],
               @contracts
             )
  end

  test "with no date field, from when the latest event was written" do
    sent = %{
      type: "InvoiceSent",
      data: %{"member_id" => "m1"},
      tags: ["member:m1"],
      metadata: %{"recorded_at" => "2026-01-15T10:00:00Z"}
    }

    assert {:ok, [%ErasureDeferred{until: ~D[2032-01-15], ground: "kept 6 years"}]} =
             decide([sent], @invoices)
  end

  test "an event that doesn't say when: from the request" do
    sent = %{type: "InvoiceSent", data: %{"member_id" => "m1"}, tags: ["member:m1"]}
    assert {:ok, [%ErasureDeferred{until: ~D[2032-12-12]}]} = decide([sent], @invoices)
  end

  test "the subject not a tag: from the request" do
    rule = %{@contracts | "holders" => [%{"type" => "ContractSigned", "tag" => nil}]}
    assert {:ok, [%ErasureDeferred{until: ~D[2031-12-12]}]} = decide([], rule)
  end

  test "a period already over, or no data kept: erased now" do
    assert {:ok, [%ErasureRequested{due_on: ~D[2027-01-12]}]} =
             decide([signed("2020-01-01")], @contracts)

    assert {:ok, [%ErasureRequested{}]} = decide([], @contracts)
  end
end
