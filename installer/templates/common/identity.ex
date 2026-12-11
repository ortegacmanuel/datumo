defmodule <%= @mod %>.Identity do
  @moduledoc """
  Who is calling the model (`Datumo.Identity`). A starting point: replace it
  with the app's own actors and access.

  As it stands an actor is `%{user: name}`, and any actor may call any
  slice.<%= if @web or @mcp do %> A request over <%= Enum.join(Enum.filter([@web && "HTTP", @mcp && "MCP"], & &1), " or ") %> is the "api" user when it
  sends `Authorization: Bearer <token>` with the token in
  `config :<%= @app %>, :api_token` (`<%= String.upcase(@app) %>_API_TOKEN` in production);
  otherwise it's no one, and reaches only the `:public` slices.<% end %>
  Automations act as `:system`, which only code in the app can name.
  """
  @behaviour Datumo.Identity

  @impl true
  def allowed?(%{user: name}, _access) when is_binary(name), do: true
  def allowed?(_actor, _access), do: false

  @impl true
  def audit(%{user: name}), do: %{"user" => name}
  def audit(_actor), do: %{}
<%= if @web or @mcp do %>
  @impl true
  def identify(conn) do
    token = Application.get_env(:<%= @app %>, :api_token)

    with "Bearer " <> sent <- conn |> Plug.Conn.get_req_header("authorization") |> List.first(""),
         true <- is_binary(token) and Plug.Crypto.secure_compare(sent, token) do
      %{user: "api"}
    else
      _ -> nil
    end
  end
<% end %>end
