defmodule <%= @mod %>.RulesTest do
  # The architecture rules (`Datumo.Rules`), from `config :<%= @app %>, Datumo.Rules`.
  use Datumo.Rules.Test, app: :<%= @app %>
end
