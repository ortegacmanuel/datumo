defmodule DatumoNew.MixProject do
  use Mix.Project

  # Released in step with Datumo: the app it makes depends on this version.
  @version "0.7.32"
  @source_url "https://github.com/ortegacmanuel/datumo"

  def project do
    [
      app: :datumo_new,
      version: @version,
      elixir: "~> 1.15",
      start_permanent: false,
      deps: deps(),
      package: package(),
      description: "mix datumo.new: a new Datumo app, its model empty",
      docs: [
        main: "readme",
        extras: ["README.md"],
        source_url_pattern: "#{@source_url}/blob/v#{@version}/installer/%{path}#L%{line}"
      ],
      source_url: @source_url
    ]
  end

  def application, do: [extra_applications: [:eex]]

  defp deps, do: [{:ex_doc, "~> 0.34", only: :docs, runtime: false}]

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      files: ~w(lib templates mix.exs README.md LICENSE)
    ]
  end
end
