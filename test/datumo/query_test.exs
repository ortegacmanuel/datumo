defmodule Datumo.QueryTest do
  use ExUnit.Case, async: true

  import Datumo.Query

  test "items normalise: sorted, without duplicates, values per data key" do
    assert types(["B", "A", "B"]) == %Datumo.Query{types: ["A", "B"]}
    assert tags("x") |> tags(["y", "x"]) == %Datumo.Query{tags: ["x", "y"]}

    assert data(color: "red") |> data(color: ["blue", "red"]) ==
             %Datumo.Query{data: [color: ["blue", "red"]]}
  end

  test ":all and :none behave as in FACT" do
    assert types(:all, "A") == types("A")
    assert tags(:none, "x") == :none
    assert join([]) == :all
    assert join([:none, :none]) == :none
    assert join([types("A"), :all]) == :all
    assert join([types("A"), :none]) == types("A")
    assert join([types("A"), types("A")]) == types("A")
    assert join([tags("y"), types("A")]) == Enum.sort([tags("y"), types("A")])
  end

  test "invalid input raises" do
    assert_raise ArgumentError, fn -> types(:a) end
    assert_raise ArgumentError, fn -> tags([1]) end
    assert_raise ArgumentError, fn -> data([{"k", 1}]) end
    assert_raise ArgumentError, fn -> join([:something]) end
  end

  test "selects? matches types with OR, tags with AND, data with OR per key" do
    event = %{"event_type" => "A", "event_tags" => ["x", "y"], "event_data" => %{"n" => 2}}

    assert selects?(types(["A", "B"]), event)
    refute selects?(types("B"), event)
    assert selects?(tags(["x", "y"]), event)
    refute selects?(tags(["x", "z"]), event)
    assert selects?(data(n: [1, 2]), event)
    refute selects?(data(n: 3), event)
    assert selects?([types("B"), tags("y")], event)
    assert selects?(:all, event)
    refute selects?(:none, event)
  end
end
