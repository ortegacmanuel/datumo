defmodule Datumo.ServedArgsTest do
  # A served view gets the request's params; its scenarios must read it that way, or args/1.
  use ExUnit.Case, async: true

  alias Datumo.Gen.Status
  alias Datumo.Model.Slice

  defmodule Bare do
    def query(_), do: []
  end

  defmodule WithArgs do
    def query(_), do: []
    def args(%{"member_id" => id}), do: id
    def args(_params), do: nil
  end

  defmodule Scoped do
    def query(_), do: []
    def scope(actor), do: actor[:member_id]
  end

  defmodule ById do
    def __datumo_scenarios__,
      do: %{slice: "Loans", scenarios: [%{name: "by id", action: :read}]}

    def __datumo_scenario__("by id"), do: %{input: "m1"}
  end

  defmodule ByParams do
    def __datumo_scenarios__,
      do: %{
        slice: "Loans",
        scenarios: [%{name: "all", action: :read}, %{name: "one", action: :read}]
      }

    def __datumo_scenario__("all"), do: %{input: nil}
    def __datumo_scenario__("one"), do: %{input: %{"member_id" => "m1"}}
  end

  defp view(read_model, scenarios, access \\ :member),
    do: %Slice{
      name: "Loans",
      type: :state_view,
      access: access,
      read_model: %{module: read_model},
      scenarios_module: scenarios
    }

  test "a served view read with a bare value needs args/1" do
    assert [message] = Status.served_args(view(Bare, ById))
    assert message =~ ~s(scenario "by id" reads it with "m1")
    assert message =~ "def args(_params), do: nil"
    assert Status.served_args(view(WithArgs, ById)) == []
  end

  test "params as HTTP hands them over, or a view that isn't served, need nothing" do
    assert Status.served_args(view(Bare, ByParams)) == []
    assert Status.served_args(view(Bare, ById, nil)) == []
    assert Status.served_args(%{view(Bare, ById) | type: :state_change}) == []
  end

  test "a view whose scope gives its arguments, from the caller, needs nothing" do
    assert Status.served_args(view(Scoped, ById)) == []
  end
end
