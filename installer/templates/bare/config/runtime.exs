import Config

if config_env() == :prod do
  config :<%= @app %>, :fact_path, System.get_env("FACT_PATH") || "/opt/<%= @app %>/data/fact_db"
<%= if @web or @mcp do %>  config :<%= @app %>, :api_token, System.get_env("<%= String.upcase(@app) %>_API_TOKEN")
<% end %>end
