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

  test "a view's columns: its shape, or its first row's keys" do
    assert Enum.map(Live.columns(Model, "Products"), &{&1.name, &1.label}) == [
             product_id: "Product",
             name: "Name",
             in_stock: "In stock"
           ]

    assert Enum.map(Live.columns(Model, "Stock", [%{"b" => 1, "a" => 2}]), & &1.name) == [
             "a",
             "b"
           ]

    assert Live.columns(Model, "Stock", []) == []
  end

  test "a cell in the model's words, nothing for nil" do
    assert Live.cell(Model, "Products", :in_stock, true) == "Sí"
    assert Live.cell(Model, "Products", :in_stock, false) == "No"
    assert Live.cell(Model, "Place order", :size, :large) == "L"
    assert Live.cell(Model, "Products", :name, nil) == nil
    assert Live.cell(Model, "Products", :on, ~D[2026-12-15]) == "2026-12-15"
    assert Live.value(%{"name" => "Tea"}, :name) == "Tea"
  end

  test "a view's actions: the chapter's state changes the actor may call, filled from the row" do
    columns = Live.columns(Model, "Products")
    assert [action] = Live.actions(Model, "Products", columns, %{role: :clerk})
    assert action.title == "Place order"
    assert action.fields == [:product_id]
    assert Live.link(action, %{product_id: "p 1"}) == "/place-order?product_id=p+1"
    assert Live.actions(Model, "Products", columns, %{role: :manager}) == []
  end

  test "the slices a page can show" do
    assert for({_, s} <- Live.served(Model), do: s.name) == ["Place order", "Products", "Stock"]
  end

  test "the entry point's messages, and the readable name of one the model doesn't say" do
    assert Live.message(Model, "Place order", :forbidden) == "You aren't allowed to do this."
    assert Live.message(Model, "Place order", :done) == "Done"
  end
end
