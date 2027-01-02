defmodule Datumo.Erasure.PurityTest do
  # The pack's deciders and views call nothing impure, but for what's listed
  # here with its reason. An app's own check leaves a pack's slices to this.
  use ExUnit.Case, async: true

  alias Datumo.Rules

  @pure [
    {{Datumo.Erasure.Rules, :until},
     "a `retain:` rule without `from:` counts from when the event was written, " <>
       "its `recorded_at`: retention is about the record, not the fact"},
    {{Datumo.Pack, :hook}, "`may_request?/2`, the app's answer to who may see this"},
    {{Datumo.Pack, :audit}, "the actor as the app's identity names them, for that hook"}
  ]

  test "every decider and view is pure" do
    config =
      Rules.config(
        app: :datumo_erasure,
        namespace: "Datumo.Erasure",
        model: Host.Model,
        pure: @pure
      )

    assert Rules.PureSlices.check(config) == []
  end
end
