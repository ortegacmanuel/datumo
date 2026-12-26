defmodule Mix.Tasks.Datumo.Ide do
  @shortdoc "Shows the app's event model in the browser, verified against the code"
  @moduledoc """
  Starts the Datumo IDE: the model in the browser, with the code checked
  against it (`Datumo.IDE`). It views, verifies and inspects the model; it
  never edits it.

      mix datumo.ide
      mix datumo.ide --port 4041
      mix datumo.ide --node namu            # attach to `iex --sname namu -S mix phx.server`
      mix datumo.ide --node app@10.0.0.5 --cookie secret

  `mix datumo.dev` starts the app and this IDE attached to it, in one
  command.

  It prints a URL with a one-time token; open it. It listens only on
  `127.0.0.1` (default port 4040) and doesn't start the app. Keep it
  running while you work: the page recompiles the project and reloads when
  the model or the verification change.

  With `--node`, the **Live** lens shows the running app: how many events
  of each type it holds, each automation's to-do list and the rows it gave up
  on, and the last events of a type; the **Inspect** lens reads a view
  there now, with the arguments you give. The IDE connects to that node
  (`--cookie` if it isn't `~/.erlang.cookie`'s) and calls `Datumo.Inspector`
  there, which only reads; the app needs Datumo 0.7.21 or later (0.7.22
  to read views). Note that a
  connected node can do anything on the other: attach only to nodes you may
  operate.

  Needs `:plug` and `:bandit` (Datumo's optional dependencies) in the app.
  The model module and the rules come from `config :my_app, Datumo.Rules`.
  """
  use Mix.Task

  # An optional dependency: the task refuses to run without it.
  @compile {:no_warn_undefined, [Bandit]}

  @impl true
  def run(args) do
    {opts, _} =
      OptionParser.parse!(args,
        strict: [port: :integer, node: :string, cookie: :string, exit_with_node: :boolean]
      )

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
        rules: config,
        lands: fn -> Datumo.Loop.story?(config.model) end
      )

    if opts[:node] do
      case Datumo.IDE.Live.attach(opts[:node], config.model, opts[:cookie]) do
        {:ok, node} ->
          Mix.shell().info("Attached to #{node} (read-only)")
          if opts[:exit_with_node], do: exit_with(node)

        {:error, message} ->
          Mix.raise(message)
      end
    end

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

  # `--exit-with-node` (what `mix datumo.dev` passes): the IDE stops when the
  # app it's attached to does.
  defp exit_with(node) do
    spawn(fn ->
      Node.monitor(node, true)

      receive do
        {:nodedown, ^node} -> System.halt(0)
      end
    end)
  end
end
