import Config

# The architecture rules (`Datumo.Rules`) and what the Datumo tasks read:
# `model:` is the event model.
config :<%= @app %>, Datumo.Rules, model: <%= @mod %>.Model
<%= if @web or @mcp do %>
# Where Datumo's transports listen (`<%= @mod %>.Application`).
config :<%= @app %>, :serve, true
<%= if @web do %>config :<%= @app %>, :web_port, 4000
<% end %><%= if @mcp do %>config :<%= @app %>, :mcp_port, 4001
<% end %><% end %>
import_config "#{config_env()}.exs"
