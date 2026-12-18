defmodule Datumo.LiveCheckTest do
  use ExUnit.Case, async: true

  alias Datumo.Live.Check
  alias Datumo.LiveTest.{CheckPages, Model, Pages, Router}

  test "without_page: api and legacy, or a flat list" do
    assert %{titles: ["A", "B"], api: ["A"], legacy: ["B"], flat?: false} =
             Check.without_page(api: ["A"], legacy: ["B"])

    assert %{titles: ["A"], flat?: true, legacy: []} = Check.without_page(["A"])
    assert %{titles: [], flat?: false} = Check.without_page(nil)
    assert %{titles: [], flat?: false} = Check.without_page([])

    assert_raise ArgumentError, ~r/api: and legacy:/, fn -> Check.without_page(other: ["A"]) end
  end

  test "the loop: generated pages land well; an own after_success can't be checked" do
    assert Check.loop_warnings(Model, Router, [
             {"Place order", Pages.PlaceOrder},
             {"Products", Pages.Products}
           ]) == []

    assert [warning] = Check.loop_warnings(Model, Router, [{"Add product", CheckPages.HandForm}])
    assert warning =~ "has its own after_success/2"
  end

  test "the fields: a hand-made form has the command's inputs, no more, no fewer" do
    assert [warning] = Check.field_warnings(Model, [{"Add product", CheckPages.HandForm}])
    assert warning =~ "has an input colour the command doesn't have"

    # Generated pages go over the model's fields: nothing to hold them to.
    assert Check.field_warnings(Model, [{"Place order", Pages.PlaceOrder}]) == []
  end
end
