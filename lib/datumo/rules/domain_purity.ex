defmodule Datumo.Rules.DomainPurity do
  @moduledoc """
  A declared `:domain` module is pure: it reads no store, folds no events and
  reads no clock. It holds shared knowledge (a catalogue, a calendar rule) that
  several slices use; the moment it folds events it is a hidden read model that
  couples them.

  A module `Catalogue.Calendar` lives in `lib/<app>/catalogue/calendar.ex`.

  Pending entries: domain module names.
  """
  @behaviour Datumo.Rules

  alias Datumo.Rules

  @forbidden [
    {~r/\bFact\.|\bDatumo\.(Reader|Decide|Store)\b/, "reads the store"},
    {~r/\bapply_event\b|"event_type"/, "folds events"},
    {~r/utc_now|utc_today/, "reads the clock"}
  ]

  @impl true
  def name, do: :domain_purity

  @impl true
  def description, do: "a declared domain module reads no store, folds no events, reads no clock"

  @impl true
  def check(config) do
    for name <- config.domain,
        file = "#{Rules.lib(config)}/#{Macro.underscore(name)}.ex",
        offence <- offences(file),
        do: {name, "#{Rules.relative(config, file)}: #{offence}"}
  end

  defp offences(file) do
    if File.exists?(file) do
      source = File.read!(file)
      for {pattern, what} <- @forbidden, source =~ pattern, do: what
    else
      ["declared in :domain, but there is no such file"]
    end
  end
end
