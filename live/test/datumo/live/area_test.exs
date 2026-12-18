defmodule Datumo.LiveAreaTest do
  use ExUnit.Case, async: true

  alias Datumo.Live.Area
  alias Datumo.LiveTest.{Model, Pages, Router}

  @clerk %{roles: [:clerk]}
  @manager %{roles: [:manager]}
  @account %{roles: [:signed_in]}

  test "the actor the area is for goes in; another actor, elsewhere; nobody, to sign in" do
    assert Area.check(Model, :clerk, @clerk) == :ok
    assert Area.check(Model, :clerk, @manager) == :elsewhere
    assert Area.check(Model, :clerk, @account) == :elsewhere
    assert Area.check(Model, :clerk, nil) == :sign_in
    assert Area.check(Model, :clerk, %{}) == :sign_in
  end

  test "a public area lets everyone in" do
    assert Area.check(Model, :public, nil) == :ok
    assert Area.check(Model, :public, @manager) == :ok
  end

  test "the door is an on_mount: in, or away with the model's words" do
    assert {:cont, _} = Area.on_mount(:clerk, %{}, %{}, socket(Pages.Products, @clerk))

    assert {:halt, away} = Area.on_mount(:clerk, %{}, %{}, socket(Pages.Products, @manager))
    assert away.redirected == {:redirect, %{to: "/", status: 302}}
    assert away.assigns.flash == %{"error" => "That part is for someone else."}

    assert {:halt, away} = Area.on_mount(:clerk, %{}, %{}, socket(Pages.Products, nil))
    assert away.redirected == {:redirect, %{to: "/sign-in", status: 302}}

    assert {:halt, away} =
             Area.on_mount({:clerk, sign_in: "/entrar"}, %{}, %{}, socket(Pages.Products, nil))

    assert away.redirected == {:redirect, %{to: "/entrar", status: 302}}
  end

  test "an app's own LiveView in the area names the model" do
    assert_raise ArgumentError, ~r/name it/i, fn ->
      Area.on_mount(:clerk, %{}, %{}, socket(Datumo.LiveAreaTest, @clerk))
    end

    assert {:cont, _} =
             Area.on_mount({:clerk, model: Model}, %{}, %{}, socket(Datumo.LiveAreaTest, @clerk))
  end

  defp socket(view, actor) do
    %Phoenix.LiveView.Socket{
      view: view,
      router: Router,
      assigns: %{__changed__: %{}, flash: %{}, actor: actor}
    }
  end
end
