defmodule Mix.Tasks.Datumo.Reorder do
  @shortdoc "Puts the model's steps (or chapters) in order"
  @moduledoc """
  Moves steps inside their chapter, or chapters inside the model, in
  `model.ex` (since 0.7.103). The model's order is the timeline's: chapters
  as declared, steps top to bottom.

      mix datumo.reorder
      mix datumo.reorder --reference path/to/model.json
      mix datumo.reorder "Close the loan" --after "Return a book"
      mix datumo.reorder --chapter "4 · Waitlist" --before "3 · Returns"

  - With no step, each chapter's steps take the reference's order (the one
    `mix datumo.validate` compares with: `reference:` in the config, or
    `--reference`), where `mix datumo.validate` prints `order: …`. A step
    only the model has stays right after the step it follows now.
  - With a step and `--after` or `--before`, the step moves next to the
    other one, in its chapter: for an app without a reference.
  - With `--chapter` and `--after` or `--before`, the chapter moves. That's
    the only way to order chapters: a reference doesn't hold their order.
    A chapter is named as with the generators: its name, or the start of it.

  Each step moves with the comment lines just above it; nothing else
  changes. The model is compiled after the move and the order rule checked
  (left-only: a view's step, a repeat's too, reads only events told above
  it). When the new order breaks either, the file is put back, nothing is
  written and the problems are printed; problems the model had before
  don't count. `--dry-run` prints the new order without writing.
  """
  use Mix.Task

  alias Datumo.Gen.Reorder

  @impl true
  def run(args) do
    {opts, argv} =
      OptionParser.parse!(args,
        strict: [
          reference: :string,
          chapter: :string,
          after: :string,
          before: :string,
          dry_run: :boolean
        ]
      )

    ctx = Mix.DatumoGen.setup()
    source = File.read!(ctx.model_file)
    at = Mix.DatumoGen.placement(opts)

    {result, said} =
      case {argv, opts[:chapter], at} do
        {[], nil, nil} -> by_reference(ctx, source, opts)
        {[], chapter, {_, _} = at} -> move_chapter(ctx, source, chapter, at)
        {[step], nil, {_, _} = at} -> move_step(ctx, source, step, at)
        {[], _, nil} -> Mix.raise("--chapter moves a chapter: give --after or --before")
        {[_], nil, nil} -> Mix.raise("say where the step goes: --after \"…\" or --before \"…\"")
        _ -> Mix.raise(usage())
      end

    case result do
      :unchanged ->
        Mix.shell().info("Already in order: nothing to move.")

      {:error, message} ->
        Mix.raise("nothing written: " <> message)

      {:ok, new_source} ->
        Mix.shell().info(said)
        if opts[:dry_run], do: :ok, else: write(ctx, source, new_source)
    end
  end

  defp by_reference(ctx, source, opts) do
    config = ctx.config
    config = if opts[:reference], do: %{config | reference: opts[:reference]}, else: config

    reference =
      Datumo.Rules.reference(config) ||
        Mix.raise(
          "no reference model (`reference:` in the config, or --reference): " <>
            ~s|move a step with mix datumo.reorder "Step" --after "Other"|
        )

    {:ok, chapters} = ok!(Reorder.layout(source))
    in_source = MapSet.new(chapters, & &1.name)

    orders =
      ctx.model
      |> Reorder.from_reference(reference)
      |> Map.filter(fn {chapter, _} -> MapSet.member?(in_source, chapter) end)

    if orders == %{} do
      {:unchanged, nil}
    else
      said =
        Enum.map_join(orders, "\n", fn {chapter, order} -> steps_said(chapter, order) end)

      {Reorder.steps(source, orders), said}
    end
  end

  defp move_step(ctx, source, step, at) do
    case Enum.find(Datumo.Model.steps(ctx.model), fn {_, s} -> s.name == step end) do
      nil ->
        {{:error, "no step #{inspect(step)} in the model"}, nil}

      {chapter, _} ->
        order = for c <- ctx.model.chapters, c.name == chapter, s <- c.slices, do: s.name

        case Reorder.move(order, step, at) do
          {:ok, ^order} ->
            {:unchanged, nil}

          {:ok, new} ->
            {Reorder.steps(source, %{chapter => new}), steps_said(chapter, new)}

          {:error, _} ->
            {_, other} = at

            {{:error,
              "no step #{inspect(other)} in #{inspect(chapter)}: a step moves inside its chapter"},
             nil}
        end
    end
  end

  defp move_chapter(ctx, source, chapter, {side, other}) do
    chapter = named!(ctx, chapter)
    other = named!(ctx, other)
    {:ok, chapters} = ok!(Reorder.layout(source))
    order = Enum.map(chapters, & &1.name)

    for name <- [chapter, other], name not in order do
      Mix.raise(
        "nothing written: the chapter #{inspect(name)} isn't in #{ctx.model_file} (a pack's?)"
      )
    end

    case Reorder.move(order, chapter, {side, other}) do
      {:ok, ^order} ->
        {:unchanged, nil}

      {:ok, new} ->
        said = "The chapters:\n" <> numbered(new)
        {Reorder.chapters(source, new), said}

      {:error, message} ->
        {{:error, message}, nil}
    end
  end

  defp named!(ctx, given) do
    case Datumo.Gen.chapter_named(ctx.model, given) do
      {:ok, name} -> name
      {:error, message} -> Mix.raise(message)
      {:new, _} -> Mix.raise("no chapter #{inspect(given)} in the model")
    end
  end

  defp write(ctx, old_source, new_source) do
    File.write!(ctx.model_file, Mix.DatumoGen.format(ctx.model_file, new_source))

    checked =
      case compile() do
        :ok ->
          case Reorder.broken(ctx.model, ctx.config.model.__datumo_model__()) do
            [] -> :ok
            messages -> {:error, messages}
          end

        error ->
          error
      end

    case checked do
      :ok ->
        Mix.shell().info([:green, "* updating ", :reset, ctx.model_file])

      {:error, messages} ->
        File.write!(ctx.model_file, old_source)
        compile()

        Mix.raise(
          "nothing written: the new order breaks the model:\n" <>
            Enum.map_join(messages, "\n", &"  * #{&1}")
        )
    end
  end

  defp compile do
    for task <- ~w(compile.all compile.elixir), do: Mix.Task.reenable(task)

    case Mix.Task.rerun("compile", ["--return-errors"]) do
      {:error, diagnostics} -> {:error, Enum.map(diagnostics, &message/1)}
      _ -> :ok
    end
  end

  # A compile diagnostic without its trace: the checks the model broke.
  defp message(%{message: message}) do
    message
    |> String.replace(~r/\A\*\* \(CompileError\) [^:]*: /, "")
    |> String.split("\n")
    |> Enum.reject(&Regex.match?(~r/^\s+(\(.*\) |lib\/|test\/)/, &1))
    |> Enum.join("\n    ")
    |> String.trim()
  end

  defp message(other), do: inspect(other)

  defp ok!({:ok, _} = ok), do: ok
  defp ok!({:error, message}), do: Mix.raise("nothing written: " <> message)

  defp steps_said(chapter, order), do: "#{chapter}:\n" <> numbered(order)

  defp numbered(names) do
    names |> Enum.with_index(1) |> Enum.map_join("\n", fn {n, i} -> "  #{i}. #{n}" end)
  end

  defp usage do
    """
    mix datumo.reorder [--reference path]
    mix datumo.reorder "Step" --after "Other"     (or --before)
    mix datumo.reorder --chapter "Chapter" --before "Other chapter"     (or --after)
    """
  end
end
