defmodule Datumo.Live.GenPageTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.Datumo.Live.Gen.Page

  @router """
  defmodule ShopWeb.Router do
    scope "/", ShopWeb do
      get "/", PageController, :home
    end

    scope "/admin", ShopWeb do
      pipe_through :browser

      live_session :admin, on_mount: [{ShopWeb.Auth, :admin}] do
        live "/", AdminLive
      end
    end

    scope "/" do
      live_session :open do
        live "/x", ShopWeb.XLive
      end
    end
  end
  """

  test "a page goes at the end of its live_session, relative to the scope" do
    router = Page.insert_in(@router, "admin", "/companies/:company_id", "ShopWeb.Pages.Withdraw")

    assert router =~ """
                 live "/", AdminLive
                 live "/companies/:company_id", Pages.Withdraw
               end
           """

    assert Page.insert_in(router, "admin", "/companies/:company_id", "ShopWeb.Pages.Withdraw") ==
             router
  end

  test "under a scope without an alias, the module goes whole" do
    router = Page.insert_in(@router, "open", "/y", "ShopWeb.Pages.Y")
    assert router =~ ~s(live "/y", ShopWeb.Pages.Y\n    end)
  end

  test "a live_session the router doesn't have" do
    assert_raise Mix.Error, ~r/no `live_session :panel`/, fn ->
      Page.insert_in(@router, "panel", "/y", "ShopWeb.Pages.Y")
    end
  end
end
