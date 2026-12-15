defmodule <%= @mod %>.Identity do
  @moduledoc """
  Who is calling the model (`Datumo.Identity`), and what they may call.

  An actor is an account, `%{account_id: "…", roles: ["…"]}`: it may call
  the slices whose `access` is one of its roles (`access :student` for a
  "student"), and `:signed_in` ones; anyone may call the `:public` ones.
  It's the shape datumo_auth's accounts have, so the same rules hold before
  people sign in (fake accounts in development) and after: adding
  datumo_auth changes nothing here, its sessions and API keys are found
  below.<%= if @web or @mcp do %> A request over <%= Enum.join(Enum.filter([@web && "HTTP", @mcp && "MCP"], & &1), " or ") %> that sends
  `Authorization: Bearer <token>` with the token in `config :<%= @app %>,
  :api_token` (`<%= String.upcase(@app) %>_API_TOKEN` in production) is the "api" account,
  which may call any slice; otherwise it's no one, and reaches only the
  `:public` slices.<% end %> Automations act as `:system`, which only code in
  the app can name.
  """
  @behaviour Datumo.Identity

  @impl true
  def allowed?(%{account_id: "api"}, _access), do: true
  def allowed?(%{account_id: id}, :signed_in) when is_binary(id), do: true

  def allowed?(%{account_id: id, roles: roles}, access) when is_binary(id) and is_list(roles),
    do: to_string(access) in roles

  def allowed?(_actor, _access), do: false

  @impl true
  def audit(%{account_id: id} = actor),
    do: %{"account_id" => id, "roles" => Map.get(actor, :roles, [])}

  def audit(_actor), do: %{}
<%= if @web or @mcp do %>
  @impl true
  def identify(conn) do
    token = Application.get_env(:<%= @app %>, :api_token)

    with "Bearer " <> sent <- conn |> Plug.Conn.get_req_header("authorization") |> List.first(""),
         true <- is_binary(token) and Plug.Crypto.secure_compare(sent, token) do
      %{account_id: "api", roles: []}
    else
      _ -> signed_in(conn)
    end
  end

  # With datumo_auth in the app: an account's API key or its session.
  defp signed_in(conn) do
    if Code.ensure_loaded?(Datumo.Auth.Identity),
      do: apply(Datumo.Auth.Identity, :identify, [conn])
  end
<% end %>end
