defmodule Datumo.Gen.Shape do
  @moduledoc """
  Whether a slice's code still has the shape the generators gave it, apart
  from its leaves.

  A module is compared with what the generators write for it today, from the
  model (`Datumo.Gen`), after both drop what's free to change:

    * everywhere: `alias`/`import`/`require`, docs and module attributes
      other than `@behaviour` and `@derive`, private functions, the options
      of `use`;
    * the leaves: a decider's, a read model's and a processor's callbacks
      (`query`, `apply_event`, `execute`, `work`…), and a command's
      `changeset` (its validations) and `generated/1` (the fields the server
      fills).

  What's left must be equal: a command's `embedded_schema`, an event's
  `@derive` and `defstruct`, a decider's `use Datumo.StateChange`, and no
  other public function. Helper code goes in a module of its own in the
  slice's folder (`Datumo.Rules.SliceContract`).
  """

  @leaves %{
    decider: ~w(query next_query append_condition initial_state apply_event execute)a,
    read_model: ~w(query next_query initial_state apply_event project scope args visible?)a,
    processor: ~w(work pass todo_args key)a,
    command: [:changeset, :generated],
    input: [:validate, :generated],
    event: []
  }

  @doc "The file a module was compiled from."
  def source(module) do
    with {:module, _} <- Code.ensure_loaded(module),
         path when is_list(path) <- module.module_info(:compile)[:source] do
      {:ok, List.to_string(path)}
    else
      _ -> {:error, "#{inspect(module)}: no source file"}
    end
  end

  @doc "A module's top-level statements, with metadata, and its file."
  def statements(module) do
    with {:ok, file} <- source(module),
         {:ok, ast} <- Code.string_to_quoted(File.read!(file), columns: true),
         {:ok, body} <- find(ast, module) do
      {:ok, file, body}
    else
      {:error, message} when is_binary(message) -> {:error, message}
      _ -> {:error, "#{inspect(module)}: its source doesn't parse"}
    end
  end

  defp find(ast, module) do
    {_, found} =
      Macro.prewalk(ast, :error, fn
        {:defmodule, _, [{:__aliases__, _, parts}, [do: body]]} = node, :error ->
          if Module.concat(parts) == module,
            do: {node, {:ok, block(body)}},
            else: {node, :error}

        node, acc ->
          {node, acc}
      end)

    with :error <- found, do: {:error, "#{inspect(module)}: not found in its source"}
  end

  defp block(nil), do: []
  defp block({:__block__, _, statements}), do: statements
  defp block(statement), do: [statement]

  @doc """
  The differences between `module`'s code and `expected` (the source the
  generators write for it), as messages. `role` is `:command`, `:event`,
  `:decider`, `:read_model` or `:processor`.
  """
  def compare(module, role, expected) do
    with {:ok, file, actual} <- statements(module),
         {:ok, ast} <- Code.string_to_quoted(expected),
         {:ok, wanted} <- find(ast, module) do
      actual = normalize(actual, role)
      wanted = normalize(wanted, role)
      file = Path.relative_to_cwd(file)

      Enum.map(
        actual -- wanted,
        &"#{file}: #{short(&1)} isn't the generators' (#{inspect(module)})"
      ) ++
        Enum.map(wanted -- actual, &"#{file}: #{short(&1)} is missing (#{inspect(module)})")
    else
      {:error, message} -> [message]
    end
  end

  defp normalize(statements, role) do
    statements
    |> Enum.reject(&free?(&1, Map.fetch!(@leaves, role)))
    |> Enum.map(fn
      # `use Datumo.StateView` (since 0.7.95) is the behaviour and its query/1.
      {:use, meta, [{:__aliases__, _, [:Datumo, :StateView]} | _]} ->
        {:@, meta, [{:behaviour, meta, [{:__aliases__, meta, [:Datumo, :StateView]}]}]}

      {:use, meta, [module | _opts]} ->
        {:use, meta, [module]}

      other ->
        other
    end)
    |> Enum.map(&strip/1)
  end

  defp free?({kind, _, _}, _leaves) when kind in [:alias, :import, :require], do: true
  defp free?({:@, _, [{name, _, _}]}, _leaves), do: name not in [:behaviour, :derive]
  defp free?({kind, _, _}, _leaves) when kind in [:defp, :defmacrop], do: true
  defp free?({:def, _, [head | _]}, leaves), do: fun(head) in leaves
  defp free?(_statement, _leaves), do: false

  defp fun({:when, _, [call | _]}), do: fun(call)
  defp fun({name, _, _}) when is_atom(name), do: name
  defp fun(_head), do: nil

  defp arity({:when, _, [call | _]}), do: arity(call)
  defp arity({_, _, args}) when is_list(args), do: length(args)
  defp arity(_head), do: 0

  defp strip(ast) do
    Macro.prewalk(ast, fn
      {a, meta, b} when is_list(meta) -> {a, [], b}
      other -> other
    end)
  end

  defp short({:def, _, [head | _]}), do: "`def #{fun(head)}/#{arity(head)}`"

  defp short(ast) do
    text = ast |> Macro.to_string() |> String.split("\n") |> hd()
    if String.length(text) > 80, do: "`#{String.slice(text, 0, 77)}...`", else: "`#{text}`"
  end

  @doc """
  The functions of `module` that still raise `Datumo.NotWritten`:
  `[%{function:, arity:, file:, line:}]`.
  """
  def unwritten(module) do
    case statements(module) do
      {:ok, file, statements} ->
        for {:def, meta, [head, body]} <- statements,
            not_written?(body),
            uniq: true,
            do: %{
              function: fun(head),
              arity: arity(head),
              file: Path.relative_to_cwd(file),
              line: meta[:line]
            }

      {:error, _} ->
        []
    end
    |> Enum.uniq_by(&{&1.function, &1.arity})
  end

  defp not_written?(body) do
    {_, found} =
      Macro.prewalk(body, false, fn
        {:raise, _, [{:__aliases__, _, [:Datumo, :NotWritten]} | _]} = node, _ -> {node, true}
        node, acc -> {node, acc}
      end)

    found
  end
end
