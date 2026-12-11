import Config

# Its own store, emptied before every run (the `test` alias).
config :<%= @app %>, fact_path: "data/test/fact_db"

# The scenarios run in memory; the automations don't run in the background.
config :<%= @app %>, Datumo.App, start?: false
<%= if @web or @mcp do %>
# Nothing listens during tests.
config :<%= @app %>, :serve, false
<% end %>
config :logger, level: :warning
