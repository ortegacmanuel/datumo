defmodule Datumo.Live.HomeConfigTest do
  # The app's config is global: not async.
  use ExUnit.Case, async: false

  alias Datumo.Live.Home
  alias Datumo.LiveTest.Model

  setup do
    on_exit(fn -> Application.delete_env(:datumo_live, Datumo.Live.Home) end)
  end

  defp homes(homes), do: Application.put_env(:datumo_live, Datumo.Live.Home, homes: homes)

  test "no config, no home in the model: the whole start" do
    assert Home.chosen(Model, :clerk) == nil
    assert Home.check(Model) == {[], []}
  end

  test "the app's choice, per actor" do
    homes(clerk: [views: ["Catalogue"]])
    assert Home.chosen(Model, :clerk) == %{views: ["Catalogue"], actions: []}
    assert Home.chosen(Model, :manager) == nil
    assert Home.check(Model) == {[], []}
  end

  test "a home names only what its actor starts from, and a declared actor" do
    start = Datumo.Menu.start(Model.__datumo_model__(), :clerk)
    refute "Stock" in start.views

    homes(clerk: [views: ["Stock"]], nobody: [views: []], manager: [view: ["Stock"]])
    {problems, []} = Home.check(Model)

    assert [
             "config Datumo.Live.Home homes: :clerk \"Stock\" isn't one of its start's views" <>
               _,
             "config Datumo.Live.Home homes: :nobody isn't a declared actor",
             "config Datumo.Live.Home homes: :manager is `[views: [\"…\"], actions: [\"…\"]]`" <>
               _
           ] = problems
  end
end
