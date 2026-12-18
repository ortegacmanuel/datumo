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

  test "an actor's area: the live_session named after the slice's access" do
    assert Page.area(@router, :admin) == "admin"
    assert Page.area(@router, :clerk) == nil
    assert Page.area(@router, nil) == nil
    # Its name whole: :admin isn't :administrator's area.
    assert Page.area(@router, :adm) == nil
  end

  test "under a scope without an alias, the module goes whole" do
    router = Page.insert_in(@router, "open", "/y", "ShopWeb.Pages.Y")
    assert router =~ ~s(live "/y", ShopWeb.Pages.Y\n    end)
  end

  test "a live_session whose opening mix format wrapped, empty or not" do
    router = """
    defmodule ShopWeb.Router do
      scope "/", ShopWeb do
        live_session :panel,
          on_mount: [{ShopWeb.Auth, :signed_in}, ShopWeb.Actor] do
          live "/", PanelLive
        end

        live_session :public,
          on_mount: [{ShopWeb.Auth, :mount_account}, ShopWeb.Actor] do
        end
      end
    end
    """

    router = Page.insert_in(router, "panel", "/orders", "ShopWeb.Pages.Orders")
    router = Page.insert_in(router, "public", "/invitation", "ShopWeb.Pages.Invitation")

    assert router =~ """
                 live "/", PanelLive
                 live "/orders", Pages.Orders
               end
           """

    assert router =~ """
                 on_mount: [{ShopWeb.Auth, :mount_account}, ShopWeb.Actor] do
                 live "/invitation", Pages.Invitation
               end
           """
  end

  test "a live_session the router doesn't have" do
    assert_raise Mix.Error, ~r/no `live_session :panel`/, fn ->
      Page.insert_in(@router, "panel", "/y", "ShopWeb.Pages.Y")
    end
  end
end
