# Pages for Datumo.LiveCheckTest: the field check reads each page's source,
# so each lives in this file on its own terms.
defmodule Datumo.LiveTest.CheckPages.HandForm do
  use Phoenix.LiveView
  use Datumo.Live.Page, model: Datumo.LiveTest.Model, slice: "Add product"

  @impl true
  def render(assigns) do
    ~H"""
    <input name={@form[:name].name} /><input name={@form[:colour].name} />
    """
  end

  def after_success(_events, socket), do: {:noreply, socket}
end
