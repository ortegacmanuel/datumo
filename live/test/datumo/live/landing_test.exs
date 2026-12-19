defmodule Datumo.LiveLandingTest do
  use ExUnit.Case, async: true

  alias Datumo.Live.Landing
  alias Datumo.LiveTest.{AreaRouter, Model, OrderPlaced, Pages, Router}

  @clerk %{roles: [:clerk]}
  @manager %{roles: [:manager]}
  @events [%OrderPlaced{order_id: "o1", product_id: "p1"}]

  defp ctx(actor, opts) do
    datumo = %{model: Model, title: "Place order", return_to: opts[:return_to]}
    pages = Datumo.Live.places(opts[:router] || Router, Model)
    Landing.context(datumo, actor, @events, %{"quantity" => "2"}, pages)
  end

  defp landing(actor, opts \\ []) do
    c = ctx(actor, opts)
    target = Landing.derive(c)
    {target, Landing.path(target, c)}
  end

  test "the outcomes: the views that read what the action produces, in model order" do
    assert Enum.map(Landing.outcomes(Model, "Place order"), & &1.name) ==
             ["Products", "Stock", "Catalogue"]
  end

  test "no return_to: the first page that shows the change and the actor may read" do
    assert {{:view, "Products", _}, "/products"} = landing(@clerk)
    assert {{:view, "Stock", _}, "/stock"} = landing(@manager)
  end

  test "a return_to that shows the change wins" do
    assert {:origin, "/catalogue?page=2"} = landing(@clerk, return_to: "/catalogue?page=2")
  end

  test "back to the home when one of its views shows the change" do
    # The clerk's home holds Products (the views it may read that need nothing).
    assert {:origin, "/"} = landing(@clerk, return_to: "/")
  end

  test "a return_to that doesn't show the change gives way to a page that does" do
    assert {{:view, "Products", _}, "/products"} = landing(@clerk, return_to: "/add-product")
  end

  test "an action that can give the caller a role: the page the model says they'll read" do
    # Only Products has a page here, and nobody without a role may read it
    # yet; the action is a clerk's, so a clerk's view is where it lands.
    assert {{:view, "Products", _}, "/admin/products"} =
             landing(%{roles: []}, router: AreaRouter)
  end

  test "no page shows the change: back where they came from, else the home" do
    defmodule NoOutcomeRouter do
      use Phoenix.Router
      import Phoenix.LiveView.Router

      scope "/", Datumo.LiveTest.Pages do
        live("/", Home)
        live("/place-order", PlaceOrder)
      end
    end

    assert {:origin, "/place-order?from=x"} =
             landing(@clerk, router: NoOutcomeRouter, return_to: "/place-order?from=x")

    assert {:home, "/"} = landing(@clerk, router: NoOutcomeRouter)
  end

  defmodule Desk do
    # A page of the app's own that composes Products and says so.
    use Phoenix.LiveView

    def __datumo_live_slices__, do: %{model: Datumo.LiveTest.Model, slices: ["Products"]}
    def render(assigns), do: ~H""
  end

  defmodule DeskController do
    use Phoenix.Controller, formats: [:html]
    def __datumo_live_slices__, do: %{model: Datumo.LiveTest.Model, slices: ["Stock"]}
  end

  defmodule DeskRouter do
    use Phoenix.Router
    import Phoenix.LiveView.Router

    scope "/" do
      live("/", Datumo.LiveTest.Pages.Home)
      live("/place-order", Datumo.LiveTest.Pages.PlaceOrder)
      live("/desk/:product_id", Datumo.LiveLandingTest.Desk)
      get("/stock-sheet", Datumo.LiveLandingTest.DeskController, :show)
    end
  end

  test "a page that composes a view and lists it is where that view lands" do
    assert {{:view, "Products", _}, "/desk/p1"} = landing(@clerk, router: DeskRouter)
  end

  test "a controller's slices aren't a place to land; a view's own page comes first" do
    places = Datumo.Live.places(DeskRouter, Model)
    refute Map.has_key?(places, "Stock")
    refute Map.has_key?(Datumo.Live.pages(DeskRouter, Model), "Products")

    defmodule BothRouter do
      use Phoenix.Router
      import Phoenix.LiveView.Router

      scope "/" do
        live("/desk/:product_id", Datumo.LiveLandingTest.Desk)
        live("/products", Datumo.LiveTest.Pages.Products)
      end
    end

    assert Datumo.Live.places(BothRouter, Model)["Products"] == "/products"
  end

  test "routes fill by name from the events and the command; a missing value, no route" do
    values = %{"product_id" => "p 1", "quantity" => "2"}

    assert Landing.fill("/admin/products/:product_id/order", values) ==
             "/admin/products/p%201/order"

    assert Landing.fill("/admin/products/:order_id/x", values) == nil
    assert Landing.fill(nil, values) == nil
  end

  test "a page's own target, as a place in the model" do
    c = ctx(@clerk, router: AreaRouter, return_to: "/back")
    assert Landing.path({:view, "Place order", %{}}, c) == "/admin/products/p1/order"
    assert Landing.path(:origin, c) == "/back"
    assert Landing.path(:home, c) == "/"
    assert Landing.path({:path, "/x"}, c) == "/x"

    assert_raise ArgumentError, ~r/no page for it/, fn ->
      Landing.path({:view, "Stock", %{}}, c)
    end
  end

  test "after success: the done flash, then the landing; never the form again" do
    socket = %Phoenix.LiveView.Socket{
      view: Pages.PlaceOrder,
      router: Router,
      assigns: %{__changed__: %{}, flash: %{}, actor: @clerk}
    }

    {:ok, socket} = Datumo.Live.Page.mount(Pages.PlaceOrder, %{}, %{}, socket)
    datumo = Map.merge(socket.assigns.datumo, %{return_to: nil, submitted: %{}})
    socket = Phoenix.Component.assign(socket, :datumo, datumo)

    assert {:noreply, done} = Datumo.Live.Page.after_success(@events, socket)
    assert done.redirected == {:live, :redirect, %{kind: :push, to: "/products"}}
  end
end
