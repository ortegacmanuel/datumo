# Two structs of one event type, for `Datumo.Freeze`'s tests.
defmodule Datumo.FreezeTest.PlotRegistered do
  @derive {Datumo.Event, type: "PlotRegistered", tags: [:plot_id, region: [:address, "regionId"]]}
  defstruct [:plot_id, :address, :registered_at]
end

# A second struct of the same type, with a subset of the fields and another
# path for one tag: the contract is the union.
defmodule Datumo.FreezeTest.PlotRegisteredByImport do
  @derive {Datumo.Event, type: "PlotRegistered", tags: [:plot_id, region: [:origin, :region_id]]}
  defstruct [:plot_id, :origin]
end

defmodule Datumo.FreezeTest.RegisterPlot do
  defstruct [:plot_id]
end

defmodule Datumo.FreezeTest.Decider do
  use Datumo.StateChange

  @impl true
  def query(_cmd), do: Datumo.Query.types(["PlotRegistered"])
  @impl true
  def initial_state, do: nil
  @impl true
  def apply_event(state, _event), do: state
  @impl true
  def execute(_state, _cmd), do: {:ok, []}
end

defmodule Datumo.FreezeTest.Model do
  use Datumo.Model, name: "Plots"

  alias Datumo.FreezeTest, as: T

  chapter "Plots" do
    state_change "Register plot" do
      command T.RegisterPlot
      decider T.Decider
      produces T.PlotRegistered
    end

    state_change "Import plot" do
      command T.RegisterPlot, name: "ImportPlot"
      decider T.Decider
      produces T.PlotRegisteredByImport
    end
  end

  produced_elsewhere "PlotSold"
  retired("PlotSurveyed", because: :fields)
end

# The same event with the field types the model declares (since 0.7.91).
defmodule Datumo.FreezeTest.TypedModel do
  use Datumo.Model, name: "Typed plots"

  alias Datumo.FreezeTest, as: T

  chapter "Plots" do
    state_change "Register plot" do
      command T.RegisterPlot
      decider T.Decider

      event T.PlotRegistered,
        fields: [plot_id: :string, address: :map, registered_at: :utc_datetime]
    end
  end
end
