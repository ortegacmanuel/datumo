import Config

# The event store, under the project (`/data/` is ignored by git).
config :<%= @app %>, fact_path: "data/fact_db"
<%= if @web or @mcp do %>
# A token for trying the transports in development (`<%= @mod %>.Identity`).
config :<%= @app %>, :api_token, "dev-token"
<% end %>
