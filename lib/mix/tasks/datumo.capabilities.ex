defmodule Mix.Tasks.Datumo.Capabilities do
  @shortdoc "Lists the capabilities the app uses, who needs them, and their config here"
  @moduledoc """
  Lists the capabilities (`Datumo.Capability`) the app uses: who needs each
  one (a pack's `requires:`, or the code that calls it), whether it's
  configured in this environment, and whether it's on. Also the ones
  configured but not used.

      mix datumo.capabilities
      MIX_ENV=test mix datumo.capabilities
  """
  use Mix.Task

  @impl true
  def run(_args) do
    config = Mix.Tasks.Datumo.Validate.config()
    module = config.model || Mix.raise("no model: set `model:` in `config :app, Datumo.Rules`")
    Code.ensure_loaded!(module)
    app = config.app
    used = Datumo.Capability.used(module)

    if used == %{} do
      Mix.shell().info("The app uses no capability.")
    end

    for {capability, who} <- Enum.sort(used) do
      line =
        cond do
          not Datumo.Capability.capability?(capability) ->
            "not installed (add its package)"

          not Datumo.Capability.configured?(capability, app) ->
            "NOT configured in #{Mix.env()}"

          Datumo.Capability.enabled?(capability, app) ->
            "configured, on"

          true ->
            "configured, off"
        end

      name =
        if Datumo.Capability.capability?(capability),
          do: "#{Datumo.Capability.spec(capability).name} (#{inspect(capability)})",
          else: inspect(capability)

      Mix.shell().info("#{name}: #{line}")
      for w <- who, do: Mix.shell().info("  needed by #{w}")
    end

    unused =
      for {key, _} <- Application.get_all_env(app),
          is_atom(key),
          not Map.has_key?(used, key),
          Datumo.Capability.capability?(key),
          do: key

    for capability <- unused do
      Mix.shell().info(
        "#{Datumo.Capability.spec(capability).name} (#{inspect(capability)}): configured, not used"
      )
    end
  end
end
