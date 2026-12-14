defmodule DatumoMail.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/ortegacmanuel/datumo"

  def project do
    [
      app: :datumo_mail,
      version: @version,
      elixir: "~> 1.18",
      elixirc_paths: if(Mix.env() == :test, do: ["lib", "test/support"], else: ["lib"]),
      deps: deps(),
      package: package(),
      description: "Sending e-mail as a Datumo capability, over Swoosh's adapters",
      docs: [
        main: "readme",
        extras: ["README.md", "CHANGELOG.md"],
        source_url_pattern:
          "#{@source_url}/blob/datumo_mail-v#{@version}/capabilities/mail/%{path}#L%{line}"
      ],
      source_url: @source_url
    ]
  end

  def application, do: [extra_applications: [:logger, :ssl, :inets]]

  # In the Datumo repo it builds against Datumo beside it; `DATUMO_HEX=1 mix
  # hex.publish` publishes it against the released Datumo.
  defp deps do
    [
      if(System.get_env("DATUMO_HEX"),
        do: {:datumo, "~> 0.7.58"},
        else: {:datumo, path: "../.."}
      ),
      {:swoosh, "~> 1.31"},
      {:req, "~> 0.5"},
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
