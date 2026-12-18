defmodule Datumo.LiveTest do
  use ExUnit.Case, async: true

  alias Datumo.Live
  alias Datumo.LiveTest.Model

  test "a page's path from a slice's title, a pack's too" do
    assert Live.path("Enroll student") == "/enroll-student"
    assert Live.path("datumo.auth/Invite account") == "/datumoauth/invite-account"
    assert Live.path("Añadir  parcela") == "/anadir-parcela"
  end

  test "a form's fields: no generated ones, the model's words, the input for each type" do
    fields = Live.fields(Model, "Place order")
    assert Enum.map(fields, & &1.name) == [:product_id, :size, :quantity, :gift, :note]

    by = Map.new(fields, &{&1.name, &1})
    assert by.product_id.label == "Product"
    assert by.size.input == "select"
    assert by.size.options == [{"S", "small"}, {"L", "large"}]
    assert by.quantity.input == "number"
    assert by.gift.input == "checkbox"
    assert by.note.required == false
    assert by.product_id.required
  end

  test "a view's fields: its shape, or its first row's keys" do
    assert Enum.map(Live.view_fields(Model, "Products"), &{&1.name, &1.label}) == [
             product_id: "Product",
             name: "Name",
             in_stock: "In stock"
           ]

    assert Enum.map(Live.view_fields(Model, "Stock", [%{"b" => 1, "a" => 2}]), & &1.name) == [
             "a",
             "b"
           ]

    assert Live.view_fields(Model, "Stock", []) == []
  end

  test "a view's columns: its fields but the ids, which name things for the system" do
    assert Enum.map(Live.columns(Model, "Products"), & &1.name) == [:name, :in_stock]

    row = %{"stock_id" => "s1", "id" => "x", "b" => 1, "a" => 2, "valid" => true}
    assert Enum.map(Live.columns(Model, "Stock", [row]), & &1.name) == ["a", "b", "valid"]
  end

  test "a cell in the model's words, nothing for nil" do
    assert Live.cell(Model, "Products", :in_stock, true) == "Sí"
    assert Live.cell(Model, "Products", :in_stock, false) == "No"
    assert Live.cell(Model, "Place order", :size, :large) == "L"
    assert Live.cell(Model, "Products", :name, nil) == nil
    assert Live.cell(Model, "Products", :on, ~D[2026-12-15]) == "2026-12-15"
    assert Live.value(%{"name" => "Tea"}, :name) == "Tea"
    assert Live.cell(Model, "Products", :size, "large") == "L"
    assert Live.cell(Model, "Products", :name, "large") == "large"
  end

  test "a view's actions: the chapter's state changes the actor may call, filled from the row" do
    fields = Live.view_fields(Model, "Products")
    assert [action] = Live.actions(Model, "Products", fields, %{role: :clerk})
    assert action.title == "Place order"
    assert action.fields == [:product_id]
    assert Live.link(action, %{product_id: "p 1"}) == "/place-order?product_id=p+1"
    assert Live.actions(Model, "Products", fields, %{role: :manager}) == []

    # The columns leave the id out, so they lead nowhere.
    assert Live.actions(Model, "Products", Live.columns(Model, "Products"), %{role: :clerk}) == []
  end

  test "the slices a page can show" do
    assert for({_, s} <- Live.served(Model), do: s.name) == [
             "Place order",
             "Products",
             "Add product",
             "Stock",
             "Catalogue"
           ]
  end

  test "the entry point's messages, and the readable name of one the model doesn't say" do
    assert Live.message(Model, "Place order", :forbidden) == "You aren't allowed to do this."
    assert Live.message(Model, "Place order", :done) == "Done"
  end

  describe "what a page knows for the app's shell" do
    @clerk %{role: :clerk}

    defp socket,
      do: %Phoenix.LiveView.Socket{
        router: Datumo.LiveTest.Router,
        assigns: %{__changed__: %{}, flash: %{}, actor: @clerk}
      }

    test "a page: who is calling and where it is" do
      page = Datumo.LiveTest.Pages.Stock
      {:ok, socket} = page.mount(%{}, %{}, socket())
      {:noreply, socket} = page.handle_params(%{}, "http://shop.test/stock?sku=T1", socket)

      assert %{caller: @clerk, here: "/stock?sku=T1"} = socket.assigns.datumo
    end

    test "a view's page: its columns leave the ids out, its rows' actions still use them" do
      datumo =
        Datumo.Live.Page.view_spec(Model, "Products")
        |> Map.merge(%{model: Model, title: "Products", here: "/products"})

      assert Enum.map(datumo.columns, & &1.name) == [:name, :in_stock]
      assert :product_id in Enum.map(datumo.view_fields, & &1.name)

      assert [%{title: "Place order", fields: [:product_id], return_to: "/products"}] =
               Datumo.Live.Page.actions(datumo, socket())
    end

    test "a state change's page: its fields are the form's" do
      {:ok, socket} = Datumo.LiveTest.Pages.PlaceOrder.mount(%{}, %{}, socket())
      assert :product_id in Enum.map(socket.assigns.datumo.fields, & &1.name)
    end

    test "a home: who is calling, and who it's for" do
      {:ok, socket} = Datumo.LiveTest.Pages.Home.mount(%{}, %{}, socket())
      assert %{caller: @clerk, actor: :clerk, here: "/"} = socket.assigns.datumo
    end
  end

  describe "a home" do
    @router Datumo.LiveTest.Router

    test "by default: the views needing nothing from the URL, the actions not about a row" do
      assert %{actor: :clerk, label: "Clerk", views: ["Products", "Catalogue"]} =
               home = Live.home(@router, Model, %{role: :clerk})

      assert home.actions == ["Add product"]

      assert %{actor: :manager, views: ["Stock", "Catalogue"], actions: []} =
               Live.home(@router, Model, %{role: :manager})
    end

    test "nobody signed in finds the landing: the public slices" do
      assert %{actor: :public, views: ["Catalogue"], actions: []} =
               Live.home(@router, Model, nil)
    end

    test "several actors: the first's home, or the one asked for" do
      both = %{roles: [:manager, :clerk]}
      assert %{actor: :clerk, homes: [:clerk, :manager]} = Live.home(@router, Model, both)
      assert %{actor: :manager} = Live.home(@router, Model, both, as: "manager")
      assert %{actor: :clerk} = Live.home(@router, Model, both, as: "nobody")

      assert [%{chapter: nil, pages: homes} | _] = Live.nav(@router, Model, both)

      assert [
               {{:home, :clerk}, "Clerk", "/?as=clerk"},
               {{:home, :manager}, "Manager", "/?as=manager"}
             ] =
               Enum.map(homes, &{&1.title, &1.label, &1.path})
    end

    test "the pages the router has, the home's too" do
      assert %{:home => "/", "Products" => "/products", "Catalogue" => "/catalogue"} =
               Live.pages(@router, Model)
    end

    test "the navigation starts at the home, then the chapters the actor may use" do
      assert [%{chapter: nil, pages: [%{title: :home, path: "/", label: "Home"}]}, orders] =
               Live.nav(@router, Model, %{role: :manager})

      assert Enum.map(orders.pages, & &1.title) == ["Stock", "Catalogue"]
    end

    test "an action leads to its page wherever the router put it, the row filling its route" do
      fields = [%{name: :product_id, label: "Product"}]
      pages = Live.pages(Datumo.LiveTest.AreaRouter, Model)

      assert [action] = Live.actions(Model, "Products", fields, %{role: :clerk}, pages)
      assert action.path == "/admin/products/:product_id/order"
      assert Live.link(action, %{product_id: "p 1"}) == "/admin/products/p%201/order"

      assert Live.link(Map.put(action, :return_to, "/admin/products"), %{"product_id" => "p1"}) ==
               "/admin/products/p1/order?return_to=%2Fadmin%2Fproducts"
    end

    test "without a page in the router, an action keeps the slice's default path" do
      fields = [%{name: :product_id, label: "Product"}]
      assert [action] = Live.actions(Model, "Products", fields, %{role: :clerk}, %{})
      assert action.path == "/place-order"
    end

    test "an action comes back to where it was chosen" do
      action = %{path: "/place-order", fields: [:product_id], return_to: "/?x=1"}

      assert Live.link(action, %{product_id: "p1"}) ==
               "/place-order?product_id=p1&return_to=%2F%3Fx%3D1"
    end

    test "only a path of this app is a place to come back to" do
      assert Datumo.Live.Page.return_to(%{"return_to" => "/"}) == "/"
      assert Datumo.Live.Page.return_to(%{"return_to" => "/courses?a=1"}) == "/courses?a=1"
      assert Datumo.Live.Page.return_to(%{"return_to" => "//evil.example"}) == nil
      assert Datumo.Live.Page.return_to(%{"return_to" => "https://evil.example"}) == nil
      assert Datumo.Live.Page.return_to(%{"return_to" => "/\\evil.example"}) == nil
      assert Datumo.Live.Page.return_to(%{}) == nil
    end
  end
end
