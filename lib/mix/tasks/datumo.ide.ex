defmodule Mix.Tasks.Datumo.Ide do
  @shortdoc "Shows the app's event model in the browser, verified against the code"
  @moduledoc """
  Starts the Datumo IDE: the model in the browser, with the code checked
  against it (`Datumo.IDE`). It views, verifies and inspects the model; it
  never edits it.

      mix datumo.ide
      mix datumo.ide --port 4041

  It prints a URL with a one-time token; open it. It listens only on
  `127.0.0.1` (default port 4040) and doesn't start the app. Keep it
  running while you work: the page recompiles the project and reloads when
  the model or the verification change.

  Needs `:plug` and `:bandit` (Datumo's optional dependencies) in the app.
  The model module and the rules come from `config :my_app, Datumo.Rules`.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [port: :integer])

    unless Code.ensure_loaded?(Bandit) and Code.ensure_loaded?(Plug) do
      Mix.raise("mix datumo.ide needs :plug and :bandit in the app's deps")
    end

    config = Mix.Tasks.Datumo.Validate.config()
    # fails early, with the message, when the model isn't configured
    Mix.Tasks.Datumo.Validate.code_model(config)

    {:ok, _} = Application.ensure_all_started(:bandit)

    {:ok, _} =
      Datumo.IDE.State.start_link(
        model: fn -> Mix.Tasks.Datumo.Validate.code_model(config) end,
        rules: config
      )

    token = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    port = opts[:port] || 4040

    {:ok, _} =
      Bandit.start_link(
        plug: {Datumo.IDE, token: token},
        ip: {127, 0, 0, 1},
        port: port,
        startup_log: false
      )

    Mix.shell().info("Datumo IDE: http://127.0.0.1:#{port}/?token=#{token}")

    unless iex_running?(), do: Process.sleep(:infinity)
  end

  defp iex_running?, do: Code.ensure_loaded?(IEx) and IEx.started?()
end
