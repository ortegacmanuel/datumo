defmodule Datumo.MixProject do
  use Mix.Project

  @version "0.7.113"
  @source_url "https://github.com/ortegacmanuel/datumo"

  def project do
    [
      app: :datumo,
      version: @version,
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      escript: [main_module: Datumo.CLI, name: "datumo", app: nil],
      description:
        "An Elixir framework for building information systems, with Event Modeling and event sourcing built in.",
      package: package(),
      docs: docs(),
      source_url: @source_url
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  def application do
    # :inets and :ssl for the erasure ledger's mirror (Datumo.Ledger.S3, :httpc):
    # declared, so a release carries them.
    [extra_applications: [:logger, :inets, :ssl]]
  end

  defp deps do
    [
      {:fact, "~> 0.4.2"},
      {:ecto, "~> 3.12"},
      {:jason, "~> 1.4"},
      {:telemetry, "~> 1.0"},
      {:igniter, "~> 0.8", optional: true},
      {:plug, "~> 1.16", optional: true},
      {:bandit, "~> 1.5", optional: true},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      files:
        ~w(lib priv .formatter.exs mix.exs README.md LICENSE CHANGELOG.md usage-rules.md usage-rules)
    ]
  end

  defp docs do
    [
      main: "readme",
      extras: [
        "README.md",
        "guides/two-operations.md",
        "guides/the-datumo-way.md",
        "guides/building-courses.md",
        "guides/people-and-sign-in.md",
        "guides/fifteen-minutes.md",
        "guides/capabilities.md",
        "guides/available-now.md",
        "CHANGELOG.md"
      ],
      groups_for_extras: [Guides: ~r{guides/}],
      source_ref: "v#{@version}",
      groups_for_modules: [
        Slices: [
          Datumo.Decide,
          Datumo.StateChange,
          Datumo.StateView,
          Datumo.Event,
          Datumo.Command,
          Datumo.Scenario
        ],
        Runtime: [Datumo.App, Datumo.Processor],
        Store: [Datumo.Query, Datumo.Store, Datumo.Store.Fact, Datumo.Store.Memory, Datumo.Reader],
        "Personal data": [~r/^Datumo\.Store\.Personal/, ~r/^Datumo\.Vault/, ~r/^Datumo\.Ledger/],
        "Ways in": [
          Datumo.Entry,
          Datumo.Identity,
          Datumo.Transport,
          Datumo.Web,
          Datumo.Web.OpenAPI,
          Datumo.MCP,
          Datumo.MCP.Plug,
          Datumo.RateLimit,
          Datumo.CLI
        ],
        Model: [~r/^Datumo\.Model/, Datumo.Freeze],
        Packs: [~r/^Datumo\.Pack/],
        IDE: [Datumo.Verify, Datumo.IDE, Datumo.Inspector],
        Rules: ~r/^Datumo\.Rules/
      ]
    ]
  end
end
