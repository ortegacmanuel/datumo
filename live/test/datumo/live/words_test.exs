defmodule Datumo.Live.WordsTest do
  use ExUnit.Case, async: false

  alias Datumo.Live
  alias Datumo.Live.Words
  alias Datumo.LiveTest.Model

  test "a page's words name its fields and their values, over the model's" do
    words = Words.from_options(labels: [quantity: "How many"], values: [size: [large: "Big"]])

    datumo = %{
      model: Model,
      title: "Place order",
      fields: Live.fields(Model, "Place order"),
      columns: Live.columns(Model, "Products"),
      words: words
    }

    %{fields: fields} = Words.apply(datumo, words)
    by = Map.new(fields, &{&1.name, &1})

    assert by.quantity.label == "How many"
    assert by.product_id.label == "Product"
    assert by.size.options == [{"Big", "large"}]
    assert by.size.input == "select"
  end

  test "a column's values in the page's words, else the model's" do
    datumo = %{model: Model, title: "Products"}
    column = %{name: :status, label: "Status", values: %{"waitlisted" => "On the waitlist"}}

    assert Live.cell(datumo, column, "waitlisted") == "On the waitlist"
    assert Live.cell(datumo, column, :waitlisted) == "On the waitlist"
    assert Live.cell(datumo, column, "enrolled") == "enrolled"
    assert Live.cell(datumo, %{name: :in_stock}, true) == "Sí"
    assert Live.cell(datumo, column, nil) == nil
  end

  test "a page's words nest: its forms, its sections, a form it opened" do
    words = Words.from_options(labels: [name: "Product name"])

    section = %{
      columns: [%{name: :name, label: "Name"}],
      view_fields: [%{name: :name, label: "Name"}]
    }

    datumo = %{sections: [section], forms: [], open: nil, words: words}

    %{sections: [s]} = Words.apply(datumo, words)
    assert [%{label: "Product name"}] = s.columns
    assert [%{label: "Product name"}] = s.view_fields
  end

  test "words that aren't a keyword list of words are refused where the page says them" do
    assert_raise ArgumentError, ~r/labels:/, fn -> Words.from_options(labels: [name: :x]) end
    assert_raise ArgumentError, ~r/values:/, fn -> Words.from_options(values: [size: "S"]) end
  end

  test "the words a model still says, for a new page to keep" do
    assert Words.said(Model, ["Place order"]) == %{
             labels: [product_id: "Product"],
             values: [size: [small: "S", large: "L"]]
           }

    assert Words.options(%{labels: [], values: []}) == ""
    assert Words.options(%{labels: [a: "A"], values: []}) == ",\n    labels: [a: \"A\"]"
  end

  test "a new page keeps the words its model still says, formatted" do
    page =
      Datumo.Live.Templates.page(
        "ShopWeb",
        ShopWeb.Pages.PlaceOrder,
        Model,
        "Place order",
        :state_change
      )

    assert page =~ """
             use ShopWeb, :live_view

             use Datumo.Live.Page,
               model: Datumo.LiveTest.Model,
               slice: "Place order",
               labels: [product_id: "Product"],
               values: [size: [small: "S", large: "L"]]
           """

    assert {:ok, _} = Code.string_to_quoted(page)
  end

  test "the app's screen words, under the slice's own" do
    Application.put_env(:datumo_live, :words, done: "Saved.", yes: "Yep")
    on_exit(fn -> Application.delete_env(:datumo_live, :words) end)

    assert Live.message(Model, "Place order", :done) == "Saved."
    assert Live.message?(Model, "Place order", :done)
    # The model still says :yes (its old vocabulary): it comes first.
    assert Live.message(Model, "Place order", :yes) == "Sí"
    refute Live.message?(Model, "Place order", :nothing_said)
  end

  test "a boolean cell says the app's screen words when the model says none" do
    Application.put_env(:datumo_live, :words, yes: "Sí", no: "No")
    on_exit(fn -> Application.delete_env(:datumo_live, :words) end)

    assert Live.cell(%Datumo.Model{}, nil, :in_stock, true) == "Sí"
    assert Live.cell(%Datumo.Model{}, nil, :in_stock, false) == "No"
  end

  test "a view's columns named by its rows' string keys take the page's words" do
    words =
      Words.from_options(labels: [estado: "Estado"], values: [estado: [invitada: "Invitada"]])

    datumo = %{columns: [%{name: "estado", label: "Estado raw", type: nil}]}

    [column] = Words.apply(datumo, words).columns
    assert column.label == "Estado"
    assert column.values == %{"invitada" => "Invitada"}
  end
end
