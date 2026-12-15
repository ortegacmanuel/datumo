defmodule Datumo.Live.AuthTemplatesTest do
  use ExUnit.Case, async: true

  alias Datumo.Live.AuthTemplates, as: T

  test "every file --auth writes is Elixir that parses, named for the app" do
    for source <- [
          T.fake_actor("ShopWeb", "shop"),
          T.fake_dev_session_controller("ShopWeb", "shop", Shop.Model),
          T.fake_account_bar("ShopWeb", "shop"),
          T.actor("ShopWeb", "auth_token"),
          T.session_controller("ShopWeb"),
          T.session_html("ShopWeb"),
          T.dev_session_controller("ShopWeb", "shop", Shop.Model),
          T.account_bar("ShopWeb", "shop"),
          T.dev_config("ShopWeb", "shop", [{"clerk", [:clerk]}])
        ] do
      assert {:ok, _} = Code.string_to_quoted(source)
      assert source =~ "ShopWeb"
    end

    assert T.actor("ShopWeb", "auth_token") =~ ~s(session["auth_token"])

    assert {:ok, _} =
             Code.string_to_quoted(
               "defmodule R do" <> T.router_block("ShopWeb", "shop") <> "\nend"
             )
  end

  test "before sign-in: a fake account per access the model names, as datumo_auth's" do
    actors = Datumo.Live.Dev.actors(Datumo.LiveTest.Model)
    assert actors["clerk"] == %{account_id: "clerk", roles: ["clerk"]}
    assert actors["manager"] == %{account_id: "manager", roles: ["manager"]}
    refute Map.has_key?(actors, "public")
    assert List.last(Datumo.Live.Dev.names(actors)) == "nobody"

    mine = %{"dee" => %{account_id: "dee", roles: ["clerk", "manager"]}}
    assert Datumo.Live.Dev.actors(Datumo.LiveTest.Model, mine) == mine
  end

  test "each development account gets its own password" do
    config = T.dev_config("ShopWeb", "shop", [{"a", [:a]}, {"b", [:b]}])
    [[p1], [p2]] = Regex.scan(~r/password: "([^"]+)"/, config, capture: :all_but_first)
    assert p1 != p2
  end
end
