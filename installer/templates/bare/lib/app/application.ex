defmodule <%= @mod %>.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    fact_path = Application.get_env(:<%= @app %>, :fact_path, "data/fact_db")

    children =
      [
        # The event store: files, no database. First, so nothing runs against
        # a store that isn't up.
        {Fact.Supervisor, databases: [fact_path]},
        # The automations of the model, each a `Datumo.Processor`.
        {Datumo.App,
         model: <%= @mod %>.Model,
         store: &fact_db/0,
         config: Application.get_env(:<%= @app %>, Datumo.App, [])}
      ] ++ transports()

    opts = [strategy: :one_for_one, name: <%= @mod %>.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @doc "The FACT database id, once the store can take an append."
  def fact_db, do: Datumo.Store.Fact.database_id!("fact_db")
<%= if @web or @mcp do %>
  # The model over HTTP, checked as any caller is (`<%= @mod %>.Identity`).
  defp transports do
    if Application.get_env(:<%= @app %>, :serve, true) do
      [<%= if @web do %>
        {Datumo.Web, model: <%= @mod %>.Model, port: Application.get_env(:<%= @app %>, :web_port, 4000)}<%= if @mcp do %>,<% end %><% end %><%= if @mcp do %>
        {Datumo.MCP.Plug, model: <%= @mod %>.Model, port: Application.get_env(:<%= @app %>, :mcp_port, 4001)}<% end %>
      ]
    else
      []
    end
  end
<% else %>
  defp transports, do: []
<% end %>end
