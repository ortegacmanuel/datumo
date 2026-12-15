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
  def allowed?(%{role: role}, access), do: role == access
  def allowed?(_, _), do: false
  @impl true
  def audit(_), do: %{}
  @impl true
  def identify(_), do: nil
end

defmodule Datumo.LiveTest.Model do
  use Datumo.Model, name: "Shop", identity: Datumo.LiveTest.Identity

  alias Datumo.LiveTest

  vocabulary do
    label(:product_id, "Product")
    label(:size, "Size", values: [small: "S", large: "L"])
    message(:yes, "Sí")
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

    state_view "Stock" do
      read_model LiveTest.Products
      reads [LiveTest.OrderPlaced]
      access :manager
    end
  end
end
