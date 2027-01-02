defmodule Datumo.Auth.PurityTest do
  # The pack's deciders and views call nothing impure, but for what's listed
  # here with its reason. An app's own check leaves a pack's slices to this.
  use ExUnit.Case, async: true

  alias Datumo.Rules

  @pure [
    {{Datumo.Auth.Password, :hash}, "salts at random; the hash is kept in the event"},
    {{Datumo.Auth.Password, :verify}, "the same answer for the same password and hash"}
  ]

  for model <- [Host.Model, HostV2.Model, HostV3.Model] do
    test "every decider and view is pure: #{inspect(model)}" do
      config =
        Rules.config(
          app: :datumo_auth,
          namespace: "Datumo.Auth",
          model: unquote(model),
          pure: @pure
        )

      assert Rules.PureSlices.check(config) == []
    end
  end
end
