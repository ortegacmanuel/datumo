defmodule Datumo.Live.RowsAvailableTest do
  # Not async: it turns the switch on in the application's environment.
  use ExUnit.Case, async: false

  alias Datumo.Live
  alias Datumo.Live.Page
  alias Datumo.LiveTest.Rows.Model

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

  # The shelf as its page (or a home's section) loads it.
  defp shelf do
    datumo =
      Map.merge(%{model: Model, title: "Shelf", refusal: nil}, Page.view_spec(Model, "Shelf"))

    Page.load(datumo, %{}, @clerk, &Live.actions(&1.model, &1.title, &1.view_fields, @clerk))
  end

  # The products whose row offers "Restock".
  defp offering(datumo) do
    [restock] = datumo.actions
    for row <- datumo.rows, Live.offered?(restock, row), do: row.product_id
  end

  test "with the switch off, every row offers its actions" do
    assert offering(shelf()) == ["p1", "gone", "full"]
  end

  test "with it on, a row the decider refuses, or with nothing to do, doesn't" do
    switch(enabled: true)
    assert offering(shelf()) == ["p1"]
  end

  test "only the first row_cap rows are tried; the rest keep their links" do
    switch(enabled: true, row_cap: 1)
    assert offering(shelf()) == ["p1", "gone", "full"]

    switch(enabled: true, row_cap: 2)
    assert offering(shelf()) == ["p1", "full"]
  end

  test "only for the actors the switch names" do
    switch(enabled: true, actors: [:manager])
    assert offering(shelf()) == ["p1", "gone", "full"]
  end

  test "an app's own actions are left as they are" do
    switch(enabled: true)
    own = [%{label: "Print", path: "/print"}]
    assert Live.try_rows(Model, @clerk, own, shelf().rows) == own
  end
end
