defmodule Mix.Tasks.Datumo.Capability.Install do
  @shortdoc "Configures a capability for dev, test and prod"
  @moduledoc """
  Configures a capability (`Datumo.Capability`, since 0.7.57) from its own
  spec: its `dev:` config in `config/dev.exs`, its `test:` config in
  `config/test.exs`, its `prod:` config in `config/runtime.exs` (inside
  `if config_env() == :prod`), and the libraries' config the capability
  names in `also:`. Then prints the variables the server needs.

      mix datumo.capability.install Datumo.Mail

  It never touches `model.ex`: the code that calls the capability, or a pack
  that requires it, is what makes the app use it. A file that already has
  `config :<app>, <Capability>` is left alone, so running it twice changes
  nothing. The capability's package must be a dependency already.
  """
  use Mix.Task

  @impl true
  def run(args) do
    capability =
      case args do
        [name] -> Module.concat([name])
        _ -> Mix.raise("usage: mix datumo.capability.install Capability.Module")
      end

    Mix.Task.run("compile")
    app = Mix.Project.config()[:app]

    unless Datumo.Capability.capability?(capability),
      do:
        Mix.raise(
          "#{inspect(capability)} isn't a capability (use Datumo.Capability); add its package"
        )

    spec = Datumo.Capability.spec(capability)

    for {file, config, prod?} <- [
          {"config/dev.exs", spec.dev, false},
          {"config/test.exs", spec.test, false},
          {"config/runtime.exs", spec.prod, true}
        ],
        config != [] do
      write(file, app, capability, config, prod?)
    end

    for {where, apps} <- spec.also, {other, keys} <- apps, {key, value} <- keys do
      write_also(file_for(where), other, key, value)
    end

    Mix.shell().info("")
    Mix.shell().info("#{spec.name} (contract #{spec.contract}) is configured. Left to do:")

    for {name, kind} <- spec.env do
      Mix.shell().info("  * #{name} in the server's .env: #{describe(kind)}")
    end

    Mix.shell().info(
      "  * mix datumo.check: says whether the app uses it and its config is complete here"
    )
  end

  @doc false
  def block(app, capability, config, prod?) do
    lines =
      config
      |> Enum.map(fn {k, v} -> "#{k}: #{inspect(v)}" end)
      |> Enum.join(",\n")

    if prod? do
      body = lines |> String.split("\n") |> Enum.map_join("\n", &("    " <> &1))

      "\nif config_env() == :prod do\n  config #{inspect(app)}, #{inspect(capability)},\n" <>
        body <> "\nend\n"
    else
      body = lines |> String.split("\n") |> Enum.map_join("\n", &("  " <> &1))
      "\nconfig #{inspect(app)}, #{inspect(capability)},\n" <> body <> "\n"
    end
  end

  @doc false
  def write(file, app, capability, config, prod?) do
    existing = if File.exists?(file), do: File.read!(file), else: "import Config\n"
    pattern = ~r/config\s+#{Regex.escape(inspect(app))},\s*#{Regex.escape(inspect(capability))}\b/

    if Regex.match?(pattern, existing) do
      Mix.shell().info("#{file}: already configures #{inspect(capability)}, left alone")
    else
      File.mkdir_p!(Path.dirname(file))

      File.write!(
        file,
        String.trim_trailing(existing) <> "\n" <> block(app, capability, config, prod?)
      )

      Mix.shell().info("#{file}: configures #{inspect(capability)}")
    end
  end

  defp file_for(:config), do: "config/config.exs"
  defp file_for(:dev), do: "config/dev.exs"
  defp file_for(:test), do: "config/test.exs"
  defp file_for(:runtime), do: "config/runtime.exs"

  # Another app's key (`config :swoosh, :api_client, …`), unless the file
  # sets it already, in either form.
  defp write_also(file, other, key, value) do
    existing = if File.exists?(file), do: File.read!(file), else: "import Config\n"
    o = Regex.escape(inspect(other))
    k = Regex.escape(to_string(key))
    pattern = ~r/config\s+#{o},\s*(:#{k}\b|[^\n]*\b#{k}:)/

    if Regex.match?(pattern, existing) do
      Mix.shell().info("#{file}: already sets #{inspect(other)} #{key}, left alone")
    else
      File.mkdir_p!(Path.dirname(file))
      line = "config #{inspect(other)}, #{inspect(key)}, #{inspect(value)}\n"
      File.write!(file, insert(existing, line))
      Mix.shell().info("#{file}: sets #{inspect(other)} #{key}")
    end
  end

  # Before `import_config`, so the environment's files still override it.
  # The index is in bytes (accents before it count twice), so the cut is too.
  @doc false
  def insert(existing, line) do
    case Regex.run(~r/^import_config\b.*$/m, existing, return: :index) do
      [{at, _}] ->
        before = binary_part(existing, 0, at)
        rest = binary_part(existing, at, byte_size(existing) - at)
        String.trim_trailing(before) <> "\n\n" <> line <> "\n" <> rest

      nil ->
        String.trim_trailing(existing) <> "\n\n" <> line
    end
  end

  defp describe(:secret), do: "a secret you fill in"
  defp describe(:generated_secret), do: "a secret the deploy setup generates"
  defp describe(:placeholder), do: "a value you fill in"
  defp describe({:default, value}), do: "defaults to #{inspect(value)}"
  defp describe(other), do: inspect(other)
end
