defmodule Datumo.Live.HomeAvailableTest do
  # Not async: it turns the switch on in the application's environment.
  use ExUnit.Case, async: false

  alias Datumo.LiveTest.Pages.Home

  @clerk %{role: :clerk}

  setup do
    {:ok, store} = Datumo.Store.Memory.start_link()
    :persistent_term.put({Datumo.LiveTest.Store, :store}, store)

    on_exit(fn ->
      :persistent_term.erase({Datumo.LiveTest.Store, :store})
      Application.delete_env(:datumo_live, Datumo.Available)
    end)
  end

  defp switch(config), do: Application.put_env(:datumo_live, Datumo.Available, config)

  defp home do
    socket = %Phoenix.LiveView.Socket{
      router: Datumo.LiveTest.Router,
      assigns: %{__changed__: %{}, flash: %{}, actor: @clerk}
    }

    {:ok, socket} = Home.mount(%{}, %{}, socket)
    socket
  end

  defp titles(actions), do: Enum.map(actions, & &1.title)

  test "with the switch off, the home is as it was" do
    datumo = home().assigns.datumo
    assert titles(datumo.actions) == ["Add product"]
    assert datumo.refused == []
  end

  # The shop's decider refuses everything (:sold_out), but "Add product"
  # needs a name the clerk hasn't given: it can't tell yet, so it stays.
  test "with it on, each action is tried first; one it can't tell about stays" do
    switch(enabled: true)
    datumo = home().assigns.datumo
    assert titles(datumo.actions) == ["Add product"]
    assert datumo.refused == []
  end

  test "refused: it goes, or with show_refused it's there to grey out, with why" do
    refused = [%{title: "Add product", status: :refused, reason: :sold_out, says: nil}]

    switch(enabled: true)
    {:noreply, socket} = Home.handle_info({:datumo_available, refused}, home())
    assert socket.assigns.datumo.actions == []
    assert socket.assigns.datumo.refused == []

    switch(enabled: true, show_refused: true)
    {:noreply, socket} = Home.handle_info({:datumo_available, refused}, home())
    assert socket.assigns.datumo.actions == []

    assert [%{title: "Add product", says: "Not possible right now."}] =
             socket.assigns.datumo.refused

    says = [%{hd(refused) | says: "We're out of stock."}]
    {:noreply, socket} = Home.handle_info({:datumo_available, says}, home())
    assert [%{says: "We're out of stock."}] = socket.assigns.datumo.refused
  end

  test "a new list: the actions follow it" do
    switch(enabled: true)
    socket = home()
    list = [%{title: "Add product", status: :available, reason: nil, says: nil}]

    {:noreply, socket} = Home.handle_info({:datumo_available, list}, socket)
    assert titles(socket.assigns.datumo.actions) == ["Add product"]

    nothing = [%{title: "Add product", status: :nothing_to_do, reason: nil, says: nil}]
    {:noreply, socket} = Home.handle_info({:datumo_available, nothing}, socket)
    assert socket.assigns.datumo.actions == []
  end

  test "only for the actors the switch names" do
    switch(enabled: true, actors: [:manager])
    assert titles(home().assigns.datumo.actions) == ["Add product"]
  end
end
