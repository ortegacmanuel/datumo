defmodule Mix.Tasks.Datumo.Dev do
  @shortdoc "Runs the app with the IDE attached to it: one command for development"
  @moduledoc """
  Runs the app, and the Datumo IDE attached to it (its **Live** and
  **Inspect** lenses on the running app), in one command:

      mix datumo.dev               # the app's `mix dev`
      iex -S mix datumo.dev        # the same, with a shell in the app
      mix datumo.dev --ide-port 4041 --name shop

  It compiles the project, makes this VM a distributed node (`--name`, the
  app's name by default, short names; it starts `epmd` when it isn't
  running), starts `mix datumo.ide --node …` as a separate OS process
  attached to it, and then runs the app: `phx.server` in a Phoenix app,
  `run --no-halt` otherwise (aliases apply, so `datumo.setup` still runs
  first). The IDE prints its URL; it stops when the app does.

  The IDE is a separate VM on purpose: it recompiles the project as the
  model changes, which mustn't load code into the running app. Restart
  `mix datumo.dev` for the app to pick up a change, as with `phx.server`
  without a code reloader. Options: `--name`, `--ide-port` (default 4040),
  `--no-ide` (just the named node). Both listen only on 127.0.0.1.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, rest} =
      OptionParser.parse!(args, strict: [name: :string, ide_port: :integer, ide: :boolean])

    Mix.Task.run("compile")
    app = Mix.Project.config()[:app]
    node = distribute(opts[:name] || to_string(app))

    if Keyword.get(opts, :ide, true), do: start_ide(node, opts[:ide_port] || 4040)

    if Mix.Task.get("phx.server"),
      do: Mix.Task.run("phx.server", rest),
      else: Mix.Task.run("run", ["--no-halt" | rest])
  end

  defp distribute(name) do
    if Node.alive?() do
      Node.self()
    else
      epmd()

      case Node.start(String.to_atom(name), :shortnames) do
        {:ok, _} ->
          Mix.shell().info("The app runs as #{Node.self()}")
          Node.self()

        {:error, reason} ->
          Mix.raise(
            "couldn't make this a distributed node #{inspect(name)}: #{inspect(reason)} " <>
              "(is another `mix datumo.dev` running? try --name)"
          )
      end
    end
  end

  # `Node.start/2` needs epmd; `--sname` starts it, `Node.start` doesn't.
  defp epmd do
    case :os.find_executable(~c"epmd") do
      false -> :ok
      epmd -> System.cmd(to_string(epmd), ["-daemon"])
    end
  end

  defp start_ide(node, port) do
    mix = :os.find_executable(~c"mix") || Mix.raise("can't find `mix` to start the IDE")

    spawn(fn ->
      port =
        Port.open({:spawn_executable, mix}, [
          :binary,
          :stderr_to_stdout,
          :exit_status,
          args: [
            "datumo.ide",
            "--node",
            to_string(node),
            "--port",
            to_string(port),
            "--exit-with-node"
          ],
          env: [{~c"MIX_ENV", to_charlist(Mix.env())}]
        ])

      relay(port)
    end)
  end

  # The IDE's output (its URL, its errors) on this terminal, marked.
  defp relay(port) do
    receive do
      {^port, {:data, data}} ->
        for line <- String.split(data, "\n", trim: true), do: IO.puts("[ide] " <> line)
        relay(port)

      {^port, {:exit_status, 0}} ->
        :ok

      {^port, {:exit_status, status}} ->
        IO.puts("[ide] stopped (#{status}); the app keeps running")
    end
  end
end
