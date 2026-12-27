defmodule Datumo.Gen.Reorder do
  @moduledoc """
  Moves steps inside their chapter, and chapters inside the model, in the
  model's source (since 0.7.103). The order of `model.ex` is the timeline's
  order: chapters as declared, steps top to bottom.

  Text is moved, not rewritten: each step (or chapter) moves as its lines,
  with the comment lines just above it; what stands between steps (blank
  lines, a chapter's contract events) stays where it is. `mix
  datumo.reorder` compiles the result and checks the order rule
  (`broken/2`): it writes nothing when the new order breaks either.

  Functions take a source and return `{:ok, source}` or `{:error, message}`.
  """

  alias Datumo.Model

  @steps [:state_change, :state_view, :automation]

  @doc """
  The source's chapters, in order: `[%{name, first, last, steps: [%{title,
  first, last}]}]`, lines counted from 1. A block's `first` is its first
  comment line when comments stand right above it.
  """
  def layout(source) do
    with {:ok, ast} <- parse(source) do
      lines = String.split(source, "\n")

      case module_body(ast) do
        {:ok, items, body_end} ->
          chapters =
            items
            |> blocks(lines, body_end)
            |> Enum.flat_map(fn
              {{:chapter, meta, [name, [{:do, body} | _]]}, first, last} when is_binary(name) ->
                steps =
                  body
                  |> steps_of()
                  |> blocks(lines, meta[:end][:line])
                  |> Enum.flat_map(fn {node, first, last} ->
                    case step_title(node) do
                      nil -> []
                      title -> [%{title: title, first: first, last: last}]
                    end
                  end)

                [%{name: name, first: first, last: last, steps: steps}]

              _ ->
                []
            end)

          {:ok, chapters}

        :error ->
          {:error, "the model has no `defmodule … do … end`"}
      end
    end
  end

  @doc """
  The source with the steps of each chapter in `orders` (`%{chapter =>
  [title]}`) in that order. Every step of the chapter must be listed once.
  """
  def steps(source, orders) when is_map(orders) do
    with {:ok, chapters} <- layout(source) do
      lines = String.split(source, "\n")

      Enum.reduce_while(orders, {:ok, []}, fn {chapter, order}, {:ok, moves} ->
        case Enum.find(chapters, &(&1.name == chapter)) do
          nil ->
            {:halt, {:error, "no chapter #{inspect(chapter)} in the model's source"}}

          c ->
            case permutation(c.steps, & &1.title, order, "chapter #{inspect(chapter)}") do
              {:ok, blocks} -> {:cont, {:ok, [{c.steps, blocks} | moves]}}
              error -> {:halt, error}
            end
        end
      end)
      |> case do
        {:ok, moves} ->
          slots = Enum.flat_map(moves, fn {slots, _} -> slots end)
          blocks = Enum.flat_map(moves, fn {_, blocks} -> blocks end)
          {:ok, permute(lines, slots, blocks)}

        error ->
          error
      end
    end
  end

  @doc "The source with its chapters in `order` (every chapter of the source, once)."
  def chapters(source, order) do
    with {:ok, chapters} <- layout(source),
         {:ok, blocks} <- permutation(chapters, & &1.name, order, "the model") do
      {:ok, permute(String.split(source, "\n"), chapters, blocks)}
    end
  end

  @doc """
  What a new order breaks (since 0.7.103): the order rules' problems the
  model `after` has and the model `before` hadn't, as messages. The one
  order rule is left-only (`Datumo.Rules.LeftOnly`): a view's step reads
  only events told above it, a repeat's step as any other.
  """
  def broken(%Model{} = before, %Model{} = after_) do
    had = MapSet.new(Datumo.Rules.LeftOnly.problems(before))

    for problem <- Datumo.Rules.LeftOnly.problems(after_),
        not MapSet.member?(had, problem),
        do: message(problem)
  end

  defp message({_, message}) when is_binary(message), do: message
  defp message(message) when is_binary(message), do: message
  defp message(other), do: inspect(other)

  @doc """
  `order` with `item` moved before or after `other` (`{:before, other}`,
  `{:after, other}`).
  """
  def move(order, item, {side, other}) when side in [:before, :after] do
    cond do
      item == other ->
        {:error, "#{inspect(item)} can't move #{side} itself"}

      item not in order ->
        {:error, "no #{inspect(item)} here"}

      other not in order ->
        {:error, "no #{inspect(other)} here"}

      true ->
        rest = List.delete(order, item)
        at = Enum.find_index(rest, &(&1 == other)) + if(side == :after, do: 1, else: 0)
        {:ok, List.insert_at(rest, at, item)}
    end
  end

  @doc """
  The steps' new order in each chapter whose shared steps the reference has
  in another order (`%{chapter => [title]}`; chapters already in order are
  left out). A step only the code has stays right after the step it follows
  now; one at the chapter's start stays there.
  """
  def from_reference(%Model{} = code, %Model{} = reference) do
    ref = Map.new(reference.chapters, &{&1.name, Enum.map(&1.slices, fn s -> s.name end)})

    for chapter <- code.chapters,
        order = Enum.map(chapter.slices, & &1.name),
        new = by_reference(order, Map.get(ref, chapter.name, [])),
        new != order,
        into: %{},
        do: {chapter.name, new}
  end

  defp by_reference(order, ref_order) do
    shared = MapSet.intersection(MapSet.new(order), MapSet.new(ref_order))

    # Groups: the code-only steps at the start, then each shared step with
    # the code-only steps after it.
    {lead, groups} =
      Enum.reduce(order, {[], []}, fn title, {lead, groups} ->
        cond do
          MapSet.member?(shared, title) -> {lead, [{title, [title]} | groups]}
          groups == [] -> {lead ++ [title], groups}
          true -> {lead, update_head(groups, title)}
        end
      end)

    rank = ref_order |> Enum.with_index() |> Map.new()

    lead ++
      (groups
       |> Enum.reverse()
       |> Enum.sort_by(fn {title, _} -> Map.fetch!(rank, title) end)
       |> Enum.flat_map(fn {_, titles} -> titles end))
  end

  defp update_head([{head, titles} | rest], title), do: [{head, titles ++ [title]} | rest]

  ## Blocks of lines

  # The items' line ranges: from the comment lines right above each one to
  # its last line, found as the last line before the next item that isn't
  # blank or that item's own comments.
  defp blocks(items, lines, container_end) do
    starts = Enum.map(items, &first_line/1)
    nexts = tl(starts ++ [container_end])

    items
    |> Enum.zip(Enum.zip(starts, nexts))
    |> Enum.map(fn {item, {start, next}} ->
      {item, leading_comments(lines, start), last_line(lines, start, next)}
    end)
  end

  defp leading_comments(lines, start) do
    Enum.reduce_while((start - 1)..1//-1, start, fn n, first ->
      if comment?(Enum.at(lines, n - 1)), do: {:cont, n}, else: {:halt, first}
    end)
  end

  defp last_line(lines, start, next) do
    Enum.reduce_while((next - 1)..start//-1, start, fn n, _ ->
      line = Enum.at(lines, n - 1)
      if blank?(line) or comment?(line), do: {:cont, start}, else: {:halt, n}
    end)
  end

  defp comment?(nil), do: false
  defp comment?(line), do: String.starts_with?(String.trim_leading(line), "#")
  defp blank?(line), do: String.trim(line) == ""

  defp first_line(node) do
    {_, min} =
      Macro.prewalk(node, nil, fn
        {_, meta, _} = n, acc when is_list(meta) ->
          case meta[:line] do
            nil -> {n, acc}
            line -> {n, if(acc, do: min(acc, line), else: line)}
          end

        n, acc ->
          {n, acc}
      end)

    min
  end

  # Every block keeps its slot's place: block i goes where slot i was.
  defp permute(lines, slots, blocks) do
    slots = Enum.zip(slots, blocks) |> Enum.sort_by(fn {slot, _} -> slot.first end)

    {out, at} =
      Enum.reduce(slots, {[], 1}, fn {slot, block}, {out, at} ->
        gap = Enum.slice(lines, (at - 1)..(slot.first - 2)//1)
        text = Enum.slice(lines, (block.first - 1)..(block.last - 1)//1)
        {out ++ gap ++ text, slot.last + 1}
      end)

    Enum.join(out ++ Enum.drop(lines, at - 1), "\n")
  end

  defp permutation(items, key, order, where) do
    keys = Enum.map(items, key)

    cond do
      Enum.sort(keys) != Enum.sort(order) ->
        missing = keys -- order
        unknown = order -- keys

        {:error,
         "the new order of #{where} must list each of its parts once" <>
           if(missing != [],
             do: "; missing: #{Enum.map_join(missing, ", ", &inspect/1)}",
             else: ""
           ) <>
           if(unknown != [],
             do: "; not in it: #{Enum.map_join(unknown, ", ", &inspect/1)}",
             else: ""
           )}

      true ->
        by_key = Map.new(items, &{key.(&1), &1})
        {:ok, Enum.map(order, &Map.fetch!(by_key, &1))}
    end
  end

  ## The AST

  defp parse(source) do
    case Code.string_to_quoted(source, token_metadata: true, columns: true) do
      {:ok, ast} ->
        {:ok, ast}

      {:error, {meta, message, token}} ->
        {:error, "the model doesn't parse (line #{meta[:line]}): #{message}#{token}"}
    end
  end

  defp module_body({:defmodule, meta, [_, [{:do, body} | _]]}),
    do: {:ok, steps_of(body), meta[:end][:line]}

  defp module_body({:__block__, _, [first | _]}), do: module_body(first)
  defp module_body(_), do: :error

  defp steps_of({:__block__, _, list}), do: list
  defp steps_of(one), do: [one]

  defp step_title({kind, _, [title | _]}) when kind in @steps and is_binary(title), do: title

  defp step_title({:repeats, _, [_, opts | _]}) when is_list(opts) do
    case Keyword.get(opts, :as) do
      title when is_binary(title) -> title
      _ -> nil
    end
  end

  defp step_title(_), do: nil
end
