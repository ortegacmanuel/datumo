# A small model the tests share: a state change with a generated field, an
# enum and an optional field; a list view and one that doesn't say its shape.
defmodule Datumo.LiveTest.PlaceOrder do
  use Datumo.Command, generated: [:order_id], optional: [:note]

  embedded_schema do
    field(:order_id, :string)
    field(:product_id, :string)
    field(:size, Ecto.Enum, values: [:small, :large])
    field(:quantity, :integer)
    field(:gift, :boolean)
    field(:note, :string)
  end

  def generated(_actor), do: %{order_id: "o1"}
end

defmodule Datumo.LiveTest.AddProduct do
  use Datumo.Command

  embedded_schema do
    field(:name, :string)
  end
end

defmodule Datumo.LiveTest.Decider do
  use Datumo.StateChange

  @impl true
  def query(_cmd), do: Datumo.Query.types(["OrderPlaced"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(state, _event), do: state
  @impl true
  def execute(_cmd, _state), do: {:error, :sold_out}
end

defmodule Datumo.LiveTest.OrderPlaced do
  @derive {Datumo.Event, type: "OrderPlaced", tags: [:order_id]}
  defstruct [:order_id, :product_id]
end

defmodule Datumo.LiveTest.Products do
  @behaviour Datumo.StateView
  @impl true
  def query(_), do: Datumo.Query.types(["OrderPlaced"])
  @impl true
  def initial_state, do: []
  @impl true
  def apply_event(s, _), do: s
end

defmodule Datumo.LiveTest.Identity do
  @behaviour Datumo.Identity
  @impl true
  def allowed?(%{roles: roles}, access), do: access in roles
  def allowed?(%{role: role}, access), do: role == access
  def allowed?(_, _), do: false
  @impl true
  def audit(_), do: %{}
  @impl true
  def identify(_), do: nil
end

# The store a test that tries the model's decisions sets (the home's
# "Available now").
defmodule Datumo.LiveTest.Store do
  def get, do: :persistent_term.get({__MODULE__, :store}, nil)
end

defmodule Datumo.LiveTest.Model do
  use Datumo.Model,
    name: "Shop",
    identity: Datumo.LiveTest.Identity,
    store: {Datumo.LiveTest.Store, :get, []}

  alias Datumo.LiveTest

  vocabulary do
    label(:product_id, "Product")
    label(:size, "Size", values: [small: "S", large: "L"])
    message(:yes, "Sí")
  end

  actors do
    actor(:clerk, "Clerk")
    actor(:manager, "Manager")
    actor(:public, "Visitor")
  end

  chapter "Orders" do
    state_change "Place order" do
      command LiveTest.PlaceOrder
      decider LiveTest.Decider
      produces LiveTest.OrderPlaced
      access :clerk
    end

    state_view "Products" do
      read_model LiveTest.Products,
        returns: :list,
        fields: [product_id: :string, name: :string, in_stock: :boolean]

      reads [LiveTest.OrderPlaced]
      access :clerk
    end

    state_change "Add product" do
      command LiveTest.AddProduct
      decider LiveTest.Decider
      produces LiveTest.OrderPlaced
      access :clerk
    end

    state_view "Stock" do
      read_model LiveTest.Products
      reads [LiveTest.OrderPlaced]
      access :manager
    end

    state_view "Catalogue" do
      read_model LiveTest.Products
      reads [LiveTest.OrderPlaced]
      access :public
    end
  end
end

# The app's side: a page per slice, a home, and their routes.
for {module, title} <- [
      {Datumo.LiveTest.Pages.PlaceOrder, "Place order"},
      {Datumo.LiveTest.Pages.Products, "Products"},
      {Datumo.LiveTest.Pages.AddProduct, "Add product"},
      {Datumo.LiveTest.Pages.Stock, "Stock"},
      {Datumo.LiveTest.Pages.Catalogue, "Catalogue"}
    ] do
  defmodule module do
    use Phoenix.LiveView
    use Datumo.Live.Page, model: Datumo.LiveTest.Model, slice: title

    @impl true
    def render(assigns), do: ~H"<p>{@datumo.label}</p>"
  end
end

defmodule Datumo.LiveTest.Pages.Home do
  use Phoenix.LiveView
  use Datumo.Live.Home, model: Datumo.LiveTest.Model

  @impl true
  def render(assigns), do: ~H"<p>{@datumo.label}</p>"
end

defmodule Datumo.LiveTest.Router do
  use Phoenix.Router
  import Phoenix.LiveView.Router

  scope "/", Datumo.LiveTest.Pages do
    live("/", Home)
    live("/place-order", PlaceOrder)
    live("/products", Products)
    live("/add-product", AddProduct)
    live("/stock", Stock)
    live("/catalogue", Catalogue)
  end
end

# The same pages where an app with areas puts them: not at their default
# paths, one with a route parameter.
defmodule Datumo.LiveTest.AreaRouter do
  use Phoenix.Router
  import Phoenix.LiveView.Router

  scope "/admin", Datumo.LiveTest.Pages do
    live("/products", Products)
    live("/products/:product_id/order", PlaceOrder)
  end
end
