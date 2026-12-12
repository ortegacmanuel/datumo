defmodule Datumo.Auth.HostModelTest do
  # The pack's scenarios, run in an app that brings it in.
  use Datumo.Model.Test, model: Host.Model
end

defmodule Datumo.Auth.PackTest do
  use ExUnit.Case, async: true

  alias Datumo.Model

  test "the app's model brings the pack's slices in, with its labels and access" do
    model = Host.Model.__datumo_model__()
    slices = Map.new(Model.all_slices(model), fn {_, s} -> {s.name, s} end)

    for n <- [
          "Register account",
          "Import account",
          "Account",
          "Start session",
          "Renew session",
          "End session",
          "Session",
          "Issue API key",
          "Revoke API key",
          "API keys",
          "Key caller",
          "Grant role",
          "Revoke role"
        ],
        do: assert(Map.has_key?(slices, "datumo.auth/#{n}"), n)

    assert slices["datumo.auth/Start session"].label == "Iniciar sesión"
    assert slices["datumo.auth/Start session"].access == :public
    assert slices["datumo.auth/Session"].access == nil
  end

  test "the pack asks the app for the :account purpose and atom roles" do
    model = Host.Model.__datumo_model__()
    [use] = model.packs
    assert Datumo.Auth.problems(model, use) == []

    assert [_] = Datumo.Auth.problems(%{model | purposes: []}, use)

    assert [_] =
             Datumo.Auth.problems(model, %{use | settings: %{use.settings | roles: ["admin"]}})
  end

  test "no event holds a password or a token, and the email is never a tag" do
    model = Host.Model.__datumo_model__()

    for {_, s} <- Model.all_slices(model), e <- s.produces do
      names = Keyword.keys(e.fields)
      refute :password in names
      refute :token in names
      refute :previous_token in names

      for {_tag, path} <- e.tags || [], do: refute(:email in List.wrap(path))
    end
  end
end
