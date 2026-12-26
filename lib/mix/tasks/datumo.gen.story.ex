defmodule Mix.Tasks.Datumo.Gen.Story do
  @shortdoc "Writes a step's story values where the model has none yet"
  @moduledoc """
  Writes a step's example values on its lines (since 0.7.99), where the
  model has none yet; reports, never changes, what differs.

      mix datumo.gen.story "Lend book" \\
        --command '{"book_id": "b1", "due_on": "2026-03-05"}' \\
        --event 'BookLent={"book_id": "b1"}'
      mix datumo.gen.story "Loans after the return" --reads BookReturned \\
        --rows '[]'

  For a modelling tool's translator (a build kit) that has a step's
  examples: the values are JSON, cast to each field's type. On the step
  that owns the slice, a value replaces only the generators' placeholder,
  keeping its marker; a view's rows go only on a line without any. A repeat
  without lines gets them: `--reads`, and the read model's `--rows`,
  `--row` and `--args`, or the command and event lines (every field; those
  not given keep the original's values). Each difference with what the
  model says is printed (`differs: …`), nothing overwritten.

  Options: `--command`, `--event Type=JSON` (more than once), `--reads
  A,B`, `--rows`, `--row`, `--args`, `--todo-row` (an automation's).
  See `Datumo.Gen.Story`.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, argv} =
      OptionParser.parse!(args,
        strict: [
          command: :string,
          event: :keep,
          reads: :string,
          rows: :string,
          row: :string,
          args: :string,
          todo_row: :string
        ]
      )

    title = Mix.DatumoGen.title!(argv)
    ctx = Mix.DatumoGen.setup()

    given =
      %{
        command: json(opts[:command], "--command"),
        events:
          case Keyword.get_values(opts, :event) do
            [] -> nil
            events -> Map.new(events, &event/1)
          end,
        reads:
          opts[:reads] && String.split(opts[:reads], ",", trim: true) |> Enum.map(&String.trim/1),
        rows: json(opts[:rows], "--rows"),
        row: json(opts[:row], "--row"),
        args: json(opts[:args], "--args"),
        todo_row: json(opts[:todo_row], "--todo-row")
      }
      |> Enum.reject(fn {_, v} -> is_nil(v) end)
      |> Map.new()

    case Datumo.Gen.Story.put(ctx, title, given) do
      {:error, problems} ->
        Mix.raise("nothing changed:\n" <> Enum.map_join(problems, "\n", &"  * #{&1}"))

      {:ok, ops, report} ->
        if ops != [], do: Mix.DatumoGen.apply_change({:ok, ops}, nil)
        for line <- report, do: Mix.shell().info("differs: " <> line)
        if ops == [] and report == [], do: Mix.shell().info("#{title}: nothing to write")
    end
  end

  defp event(text) do
    case String.split(text, "=", parts: 2) do
      [type, json] -> {String.trim(type), json(json, "--event #{type}")}
      _ -> Mix.raise(~s|--event is Type=JSON: BookLent='{"book_id": "b1"}'|)
    end
  end

  defp json(nil, _flag), do: nil

  defp json(text, flag) do
    case Jason.decode(text) do
      {:ok, value} -> value
      {:error, _} -> Mix.raise("#{flag} isn't JSON: #{text}")
    end
  end
end
