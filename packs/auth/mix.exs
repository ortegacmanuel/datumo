defmodule DatumoAuth.MixProject do
  use Mix.Project

  @version "0.1.8"
  @source_url "https://github.com/ortegacmanuel/datumo"

  def project do
    [
      app: :datumo_auth,
      version: @version,
      elixir: "~> 1.18",
      elixirc_paths: if(Mix.env() == :test, do: ["lib", "test/support"], else: ["lib"]),
      deps: deps(),
      package: package(),
      description:
        "Accounts, sign-in, sessions, API keys and roles as a Datumo pack: every fact an event",
      docs: [
        main: "readme",
        extras: ["README.md", "CHANGELOG.md"],
        source_url_pattern:
          "#{@source_url}/blob/datumo_auth-v#{@version}/packs/auth/%{path}#L%{line}"
      ],
      source_url: @source_url
    ]
  end

  def application, do: [extra_applications: [:logger, :crypto]]

  # In the Datumo repo it builds against Datumo beside it; `DATUMO_HEX=1 mix
  # hex.publish` publishes it against the released Datumo.
  defp deps do
    [
      if(System.get_env("DATUMO_HEX"),
        do: {:datumo, "~> 0.7.113"},
        else: {:datumo, path: "../..", override: true}
      ),
      # Model version 2 mails (invitations, resets, notices) through the
      # mail capability; an app on version 1 doesn't need it.
      if(System.get_env("DATUMO_HEX"),
        do: {:datumo_mail, "~> 0.1", optional: true},
        else: {:datumo_mail, path: "../../capabilities/mail", optional: true}
      ),
      {:argon2_elixir, "~> 4.0"},
      # Verifies the bcrypt hashes of accounts imported from an app that used
      # it, and rehashes them on their next sign-in.
      {:bcrypt_elixir, "~> 3.0", optional: true},
      {:plug, "~> 1.15", optional: true},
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
