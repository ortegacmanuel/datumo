defmodule DatumoLive.MixProject do
  use Mix.Project

  @version "0.1.28"
  @source_url "https://github.com/ortegacmanuel/datumo"

  def project do
    [
      app: :datumo_live,
      version: @version,
      elixir: "~> 1.18",
      elixirc_paths: if(Mix.env() == :test, do: ["lib", "test/support"], else: ["lib"]),
      deps: deps(),
      package: package(),
      description:
        "LiveView pages for a Datumo model: forms, tables and navigation from model.ex",
      docs: [
        main: "readme",
        extras: ["README.md", "CHANGELOG.md"],
        source_url_pattern: "#{@source_url}/blob/datumo_live-v#{@version}/live/%{path}#L%{line}"
      ],
      source_url: @source_url
    ]
  end

  def application, do: [extra_applications: [:logger]]

  # In the Datumo repo it builds against Datumo beside it; `DATUMO_HEX=1 mix
  # hex.publish` publishes it against the released Datumo.
  defp deps do
    [
      if(System.get_env("DATUMO_HEX"),
        do: {:datumo, "~> 0.7.90"},
        else: {:datumo, path: ".."}
      ),
      {:phoenix_live_view, "~> 1.1"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:phoenix_ecto, "~> 4.6", only: :test},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      files: ~w(lib mix.exs README.md CHANGELOG.md LICENSE)
    ]
  end
end
