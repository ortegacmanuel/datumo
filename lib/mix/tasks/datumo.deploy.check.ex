defmodule Mix.Tasks.Datumo.Deploy.Check do
  @shortdoc "Runs each capability's checks on the server, in the running app"
  @moduledoc """
  Runs `Datumo.Capability.check/2` in the app running on the server, over
  SSH: for each capability the app uses, its config there and its own
  checks (mail: the HTTP client, DNS, TLS, a test send). A failed or skipped
  check prints the capability's setup steps.

      mix datumo.deploy.check root@203.0.113.10
      mix datumo.deploy.check root@203.0.113.10 --send-to you@example.com

  `--send-to` is passed to the checks (mail sends one test message there).
  Without a target it reads the server from `deploy/server.env`. Runs as
  root on the server, like `mix datumo.deploy.setup`, through
  `bin/<app> rpc`: nothing is restarted, and the app's variables are the
  ones it was started with (restart it after editing `.env`).
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, argv} = OptionParser.parse!(args, strict: [send_to: :string])
    app = Mix.Project.config()[:app]
    Mix.Task.run("compile")
    config = Datumo.Rules.config(app: app)
    model = config.model || Mix.raise("no model: set `model:` in `config :#{app}, Datumo.Rules`")

    target =
      case argv do
        [target] -> target
        [] -> server_target()
        _ -> Mix.raise("mix datumo.deploy.check [USER@SERVER] [--send-to ADDRESS]")
      end

    send_to = opts[:send_to]

    if send_to && not Regex.match?(~r/^[^\s"'\\`$<>]+@[^\s"'\\`$<>]+$/, send_to),
      do: Mix.raise("--send-to #{inspect(send_to)} isn't an address")

    script = script(app, model, send_to)

    {out, status} =
      System.cmd(
        "ssh",
        ["-o", "BatchMode=yes", target, "bash -s"],
        input: script,
        stderr_to_stdout: true
      )

    out
    |> String.split("\n")
    |> Enum.reject(&String.starts_with?(&1, "DATUMO check "))
    |> Enum.join("\n")
    |> String.trim_trailing()
    |> Mix.shell().info()

    cond do
      status != 0 -> Mix.raise("the check couldn't run on #{target} (exit #{status})")
      String.contains?(out, "DATUMO check error") -> Mix.raise("a check failed on #{target}")
      String.contains?(out, "DATUMO check ok") -> :ok
      true -> Mix.raise("no result from the app on #{target}: is it running?")
    end
  end

  @doc false
  # Never halts the node: it's the running app. The result is a line the
  # developer's side reads.
  def script(app, model, send_to) do
    opts = if send_to, do: ", send_to: #{inspect(send_to)}", else: ""

    expr =
      "IO.puts(\"DATUMO check \" <> to_string(Datumo.Capability.check(#{inspect(model)}#{opts})))"

    """
    set -eu
    APP=#{app}
    BASE=/opt/$APP
    [ "$(id -u)" = 0 ] || { echo "run it as root (mix datumo.deploy.check root@SERVER)" >&2; exit 1; }
    [ -x "$BASE/current/bin/$APP" ] || { echo "no release in $BASE/current: deploy first" >&2; exit 1; }
    RELEASE_COOKIE=$(sed -n 's/^RELEASE_COOKIE=//p' "$BASE/.env")
    export RELEASE_COOKIE
    cd /
    runuser -u "$APP" -- "$BASE/current/bin/$APP" rpc '#{expr}'
    """
  end

  defp server_target do
    path = "deploy/server.env"

    host =
      if File.exists?(path) do
        Enum.find_value(String.split(File.read!(path), "\n"), fn
          "HOST=" <> host when host != "" -> String.trim(host)
          _ -> nil
        end)
      end

    if host,
      do: "root@" <> host,
      else: Mix.raise("no server in #{path}: mix datumo.deploy.check USER@SERVER")
  end
end
