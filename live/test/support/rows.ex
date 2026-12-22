# A model whose rows answer differently when tried (S3): "gone" is refused,
# "full" has nothing to do, any other product can be restocked.
defmodule Datumo.LiveTest.Rows.Restock do
  use Datumo.Command

  embedded_schema do
    field(:product_id, :string)
  end
end

defmodule Datumo.LiveTest.Rows.Restocked do
  @derive {Datumo.Event, type: "Restocked", tags: [:product_id]}
  defstruct [:product_id]
end

defmodule Datumo.LiveTest.Rows.Decider do
  use Datumo.StateChange

  alias Datumo.LiveTest.Rows.Restocked

  @impl true
  def query(_cmd), do: Datumo.Query.types(["Restocked"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(state, _event), do: state
  @impl true
  def execute(%{product_id: "gone"}, _state), do: {:error, :discontinued}
  def execute(%{product_id: "full"}, _state), do: {:ok, []}
  def execute(%{product_id: id}, _state), do: {:ok, [%Restocked{product_id: id}]}
end

defmodule Datumo.LiveTest.Rows.Shelf do
  @behaviour Datumo.StateView
  @impl true
  def query(_), do: Datumo.Query.types(["Restocked"])
  @impl true
  def initial_state,
    do: [
      %{product_id: "p1", name: "Tea"},
      %{product_id: "gone", name: "Old tea"},
      %{product_id: "full", name: "Coffee"}
    ]

  @impl true
  def apply_event(s, _), do: s
end

defmodule Datumo.LiveTest.Rows.Model do
  use Datumo.Model,
    name: "Rows",
    identity: Datumo.LiveTest.Identity,
    store: {Datumo.LiveTest.Store, :get, []}

  alias Datumo.LiveTest.Rows

  actors do
    actor(:clerk, "Clerk")
  end

  chapter "Shelf" do
    state_view "Shelf" do
      read_model Rows.Shelf, returns: :list, fields: [product_id: :string, name: :string]
      reads [Rows.Restocked]
      access :clerk
    end

    state_change "Restock" do
      command Rows.Restock
      decider Rows.Decider
      produces Rows.Restocked
      access :clerk
    end
  end
end
