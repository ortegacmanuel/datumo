defmodule Datumo.LiveUploadTest do
  use ExUnit.Case, async: true

  alias Datumo.LiveTest.CheckPages.UploadForm

  defp mounted do
    {:ok, socket} =
      UploadForm.mount(%{}, %{}, %Phoenix.LiveView.Socket{router: Datumo.LiveTest.Router})

    socket
  end

  test "submitted without a file, the fields it fills say they're missing" do
    {:noreply, socket} = UploadForm.handle_event("submit", %{"command" => %{}}, mounted())

    field = socket.assigns.form[:name]
    assert field.errors != []
    assert Phoenix.Component.used_input?(field)
  end

  test "while choosing, without a file, those fields don't say so yet" do
    {:noreply, socket} = UploadForm.handle_event("validate", %{"command" => %{}}, mounted())

    refute Phoenix.Component.used_input?(socket.assigns.form[:name])
  end
end
