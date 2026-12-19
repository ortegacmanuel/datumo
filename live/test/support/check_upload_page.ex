# A page with a file, for Datumo.LiveCheckTest: the field check reads the
# page's source file, so it lives on its own.
defmodule Datumo.LiveTest.CheckPages.UploadForm do
  use Phoenix.LiveView

  use Datumo.Live.Page,
    model: Datumo.LiveTest.Model,
    slice: "Add product",
    uploads: [picture: [accept: ~w(.png), fills: [:name]]]

  @impl true
  def render(assigns) do
    ~H"""
    <.live_file_input upload={@uploads.picture} />
    """
  end

  def store(:picture, _file, _socket), do: {:ok, %{name: "picture.png"}}
end
