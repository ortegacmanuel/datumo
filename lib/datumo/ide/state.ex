defmodule Datumo.IDE.State do
  @moduledoc false
  # What `Datumo.IDE` shows: the model, its verification and the page,
  # rebuilt only when a recompile changed something. One process, so two
  # tabs polling never compile at once.

  use GenServer

  defstruct [:compile, :model, :rules, :lands, :current]

  @doc """
  Options: `model:` a function returning the `%Datumo.Model{}`, `rules:` a
  `Datumo.Rules` configuration or `nil`, `lands:` a function saying whether
  the app lands on the story (`Datumo.Loop.story?/1`), `compile:` a function returning
  `:ok`, `:noop` or `{:error, [message]}` (default: Mix's `compile.elixir`).
  """
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Recompiles if needed; returns `%{stamp, html, model, report}`."
  def current, do: GenServer.call(__MODULE__, :current, :infinity)

  @impl true
  def init(opts) do
    {:ok,
     %__MODULE__{
       compile: Keyword.get(opts, :compile, &compile/0),
       model: Keyword.fetch!(opts, :model),
       rules: Keyword.get(opts, :rules),
       lands: Keyword.get(opts, :lands, fn -> false end)
     }}
  end

  @impl true
  def handle_call(:current, _from, state) do
    current =
      case state.compile.() do
        :noop when state.current != nil and state.current.report != nil -> state.current
        {:error, messages} -> broken(state.current, messages)
        _ -> build(state)
      end

    {:reply, current, %{state | current: current}}
  end

  defp build(state) do
    model = state.model.()
    report = Datumo.Verify.run(model, rules: state.rules)
    stamp = Integer.to_string(:erlang.phash2({model, Datumo.Verify.to_map(report)}))
    html = Datumo.IDE.Page.render(model, report, stamp, root: File.cwd!(), lands: state.lands.())
    %{stamp: stamp, html: html, model: model, report: report}
  rescue
    error -> broken(nil, [Exception.message(error)])
  end

  defp broken(previous, messages) do
    stamp = Integer.to_string(:erlang.phash2({:broken, messages}))

    html = [
      "<!DOCTYPE html>\n<html lang=\"en\"><head><meta charset=\"utf-8\"><title>Doesn't compile</title>",
      "<style>body{font:14px/1.45 system-ui,sans-serif;margin:24px;color:#1d2329}",
      "pre{white-space:pre-wrap;background:#fff6f5;border-left:3px solid #d93025;padding:10px}</style>",
      script(stamp),
      "</head><body><h1>The project doesn't compile</h1>",
      "<p>The page comes back when it does.</p>",
      Enum.map(messages, &["<pre>", esc(&1), "</pre>"]),
      "</body></html>"
    ]

    %{
      stamp: stamp,
      html: IO.iodata_to_binary(html),
      model: previous && previous.model,
      report: nil
    }
  end

  # The page asks for the stamp every two seconds and reloads when it changed.
  defp script(stamp) do
    """
    <script>
    (function poll() {
      setTimeout(function () {
        fetch("/stamp", {cache: "no-store"})
          .then(function (r) { return r.ok ? r.text() : null; })
          .then(function (s) { if (s && s !== "#{stamp}") location.reload(); else poll(); })
          .catch(poll);
      }, 2000);
    })();
    </script>
    """
  end

  defp compile do
    Mix.Task.reenable("compile.elixir")

    case Mix.Task.run("compile.elixir", ["--return-errors"]) do
      {:noop, _} ->
        :noop

      {:error, diagnostics} ->
        {:error,
         for(d <- diagnostics, d.severity == :error, do: "#{d.file}: #{d.message}")
         |> case do
           [] -> ["compile error"]
           messages -> messages
         end}

      _ ->
        :ok
    end
  end

  defp esc(text) do
    text
    |> to_string()
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
  end
end
