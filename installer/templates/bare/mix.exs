defmodule <%= @mod %>.MixProject do
  use Mix.Project

  def project do
    [
      app: :<%= @app %>,
      version: "0.1.0",
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps()
    ]
  end

  def application do
    [
      mod: {<%= @mod %>.Application, []},
      extra_applications: [:logger]
    ]
  end

  defp deps do
    [
      # The framework: the model, its slices, scenarios, transports.
      <%= @datumo_dep %>,
      # The event store: files, no database.
      {:fact, "~> 0.4.2"},
      # Commands are Ecto embedded schemas: cast and validated, no database.
      {:ecto, "~> 3.12"},
      {:jason, "~> 1.4"}<%= if @web or @mcp do %>,
      # <%= Enum.join(Enum.filter([@web && "Datumo.Web", @mcp && "Datumo.MCP.Plug"], & &1), " and ") %> over HTTP; `mix datumo.ide` too.
      {:plug, "~> 1.16"},
      {:bandit, "~> 1.5"}<% end %>
    ]
  end

  defp aliases do
    [
      # The store exists before anything reads it.
      setup: ["deps.get", "datumo.setup"],
      # Every run starts from an empty test store.
      test: ["datumo.reset", "datumo.setup", "test"]
    ]
  end
end
