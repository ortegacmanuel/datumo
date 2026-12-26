defmodule Datumo.Gen.Edit do
  @moduledoc """
  Edits to files that exist: the model and a slice's generated modules. Each
  takes a source and returns `{:ok, source}` or `{:error, message}`.

  The source is parsed with its comments and printed back the way `mix
  format` does, so an edit changes only what it's for: comments, leaves and
  the rest of the file stay as they are. `locals_without_parens` is the
  app's (its formatter's), so the DSL prints without parentheses.
  """

  @parse [
    literal_encoder: &__MODULE__.encode/2,
    token_metadata: true,
    unescape: false,
    columns: true
  ]

  @doc false
  def encode(literal, meta), do: {:ok, {:__block__, meta, [literal]}}

  @doc "Parses, applies `fun` to the AST (`{:ok, ast}` or `{:error, m}`), prints."
  def edit(source, fun, locals_without_parens \\ []) do
    with {:ok, ast, comments} <- parse(source),
         {:ok, ast} <- fun.(ast) do
      {:ok, print(ast, comments, locals_without_parens)}
    end
  end

  defp parse(source) do
    case Code.string_to_quoted_with_comments(source, @parse) do
      {:ok, ast, comments} -> {:ok, ast, comments}
      {:error, {meta, message, token}} -> {:error, "line #{meta[:line]}: #{message}#{token}"}
    end
  end

  defp print(ast, comments, lwp) do
    lwp = Datumo.Model.locals_without_parens() ++ [field: 2, field: 3] ++ lwp

    ast
    |> Code.quoted_to_algebra(comments: comments, escape: false, locals_without_parens: lwp)
    |> Inspect.Algebra.format(98)
    |> IO.iodata_to_binary()
    |> Kernel.<>("\n")
  end

  @doc "A snippet of code as a node, encoded as the parsed source is."
  def quoted(snippet) do
    {:ok, ast} = Code.string_to_quoted(snippet, Keyword.delete(@parse, :columns))
    ast
  end

  defp lit({:__block__, _, [value]}), do: value
  defp lit(value), do: value

  defp statements({:__block__, _, list}) when is_list(list) and length(list) != 1, do: list
  defp statements({:__block__, _, [one]} = node) when not is_tuple(one), do: [node]
  defp statements({:__block__, _, [one]}), do: [one]
  defp statements(nil), do: []
  defp statements(node), do: [node]

  defp block([one]), do: one
  defp block(list), do: {:__block__, [], list}

  defp do_body([{key, body}]) do
    if lit(key) == :do, do: {:ok, key, body}, else: :error
  end

  defp do_body(_), do: :error

  ## The model

  @kinds [:state_change, :state_view, :automation]

  @doc "Applies `fun` to the statements of the slice called `title`."
  def update_slice(ast, title, fun) do
    {ast, found} =
      Macro.prewalk(ast, :none, fn
        {kind, meta, [name, opts]} = node, :none when kind in @kinds ->
          with true <- lit(name) == title,
               {:ok, key, body} <- do_body(opts) do
            case fun.(statements(body)) do
              {:ok, list} -> {{kind, meta, [name, [{key, block(list)}]]}, :ok}
              {:error, _} = error -> {node, error}
            end
          else
            _ -> {node, :none}
          end

        node, acc ->
          {node, acc}
      end)

    case found do
      :ok -> {:ok, ast}
      :none -> {:error, "no slice #{inspect(title)} in the model's source"}
      error -> error
    end
  end

  @doc """
  The model with the chapter-level `event` for `type` (an event of the
  contract no slice produces yet) taken out, or replaced by `replacement`
  (a statement's source) when given.
  """
  def replace_contract_event(source, type, replacement \\ nil, lwp \\ []) do
    edit(
      source,
      fn ast ->
        {ast, found} =
          Macro.prewalk(ast, false, fn
            {:chapter, meta, [name, opts]} = node, found ->
              with {:ok, key, body} <- do_body(opts),
                   list = statements(body),
                   true <- Enum.any?(list, &contract_event?(&1, type)) do
                kept =
                  Enum.flat_map(list, fn s ->
                    cond do
                      not contract_event?(s, type) -> [s]
                      replacement -> [quoted(replacement)]
                      true -> []
                    end
                  end)

                {{:chapter, meta, [name, [{key, block(kept)}]]}, true}
              else
                _ -> {node, found}
              end

            node, found ->
              {node, found}
          end)

        if found,
          do: {:ok, ast},
          else: {:error, "no `event` #{type} in a chapter of the model's source"}
      end,
      lwp
    )
  end

  defp contract_event?({:event, _, [arg | _]}, type) do
    case lit(arg) do
      ^type -> true
      {:__aliases__, _, parts} -> parts |> List.last() |> to_string() == type
      _ -> false
    end
  end

  defp contract_event?(_statement, _type), do: false

  @doc "Applies `fun` to the top-level statements of the module named `module`."
  def update_module(ast, module, fun) do
    {ast, found} =
      Macro.prewalk(ast, :none, fn
        {:defmodule, meta, [{:__aliases__, _, parts} = name, opts]} = node, :none ->
          with true <- Module.concat(parts) == module,
               {:ok, key, body} <- do_body(opts) do
            case fun.(statements(body)) do
              {:ok, list} -> {{:defmodule, meta, [name, [{key, block(list)}]]}, :ok}
              {:error, _} = error -> {node, error}
            end
          else
            _ -> {node, :none}
          end

        node, acc ->
          {node, acc}
      end)

    case found do
      :ok -> {:ok, ast}
      :none -> {:error, "no module #{inspect(module)} in the source"}
      error -> error
    end
  end

  @doc "The model with `statement` added to the slice, after its `after` statements."
  def add_to_slice(source, title, statement, after_words, lwp \\ []) do
    edit(
      source,
      &update_slice(&1, title, fn list ->
        {:ok, insert_after(list, after_words, quoted(statement))}
      end),
      lwp
    )
  end

  defp insert_after(list, words, node) do
    index =
      list
      |> Enum.with_index()
      |> Enum.filter(fn {s, _} -> word(s) in words end)
      |> List.last()

    case index do
      nil -> list ++ [node]
      {_, i} -> List.insert_at(list, i + 1, node)
    end
  end

  defp word({w, _, args}) when is_atom(w) and is_list(args), do: w
  defp word(_), do: nil

  @doc """
  The model with the `fields:` (and `tags:`, unless `nil`) of the slice's
  command or event whose module ends in `name` replaced. `marks` (a command's
  `generated:` and `optional:`) are set when given, and dropped when `[]`.
  """
  def set_element(source, title, element, name, fields, tags, lwp \\ [], marks \\ []) do
    edit(
      source,
      &update_slice(&1, title, fn list ->
        {list, found} =
          Enum.map_reduce(list, false, fn
            {^element, meta, [alias_node, opts]} = s, false ->
              if last(alias_node) == name,
                do:
                  {{element, meta,
                    [
                      alias_node,
                      opts
                      |> put_opts(fields: fields_text(fields), tags: tags && inspect(tags))
                      |> put_marks(marks)
                    ]}, true},
                else: {s, false}

            {^element, meta, [alias_node]} = s, false ->
              if last(alias_node) == name,
                do:
                  {{element, meta,
                    [
                      alias_node,
                      []
                      |> put_opts(fields: fields_text(fields), tags: tags && inspect(tags))
                      |> put_marks(marks)
                    ]}, true},
                else: {s, false}

            s, found ->
              {s, found}
          end)

        if found,
          do: {:ok, list},
          else:
            {:error,
             "the slice #{inspect(title)} has no #{element} #{name} in the model's source"}
      end),
      lwp
    )
  end

  defp last({:__aliases__, _, parts}), do: parts |> List.last() |> to_string()
  defp last({:own, _, [node]}), do: last(node)
  defp last(_), do: nil

  @doc """
  The model with values added to the line of `kind` (`:command` or
  `:event`) named `name` (since 0.7.95): in the slice `title`, `values`
  (`[{field, source}]`, markers included); in each repeat of it with a
  block, `repeat_values` (the same fields, values only), since a repeat's
  line lists every field.
  """
  def add_line_values(source, title, kind, name, values, repeat_values, lwp \\ []) do
    put = fn values ->
      fn list ->
        {list, found} =
          Enum.map_reduce(list, false, fn
            {^kind, meta, [alias_node | rest]} = s, false ->
              if last(alias_node) == name do
                opts = List.first(rest) || []
                {{kind, meta, [alias_node, put_opts(opts, values)]}, true}
              else
                {s, false}
              end

            s, found ->
              {s, found}
          end)

        {:ok, list, found}
      end
    end

    edit(
      source,
      fn ast ->
        with {:ok, ast} <-
               update_slice(ast, title, fn list ->
                 case put.(values).(list) do
                   {:ok, list, true} -> {:ok, list}
                   _ -> {:error, "no `#{kind}` #{name} in #{inspect(title)}"}
                 end
               end) do
          {:ok, update_repeats(ast, title, fn list -> put.(repeat_values).(list) end)}
        end
      end,
      lwp
    )
  end

  @doc """
  The model with the line of `kind` named `name` in the slice `title`
  saying `own(Name)` (since 0.7.95, `mix datumo.eject`): the module is the
  app's now. A `validates_input` line goes: an own command checks its input
  in its own changeset.
  """
  def own_line(source, title, kind, name, lwp \\ []) do
    edit(
      source,
      fn ast ->
        update_slice(ast, title, fn list ->
          {list, found} =
            Enum.map_reduce(list, false, fn
              {^kind, meta, [{:__aliases__, _, [_]} = alias_node | rest]} = s, false ->
                if last(alias_node) == name,
                  do: {{kind, meta, [{:own, [], [alias_node]} | rest]}, true},
                  else: {s, false}

              s, found ->
                {s, found}
            end)

          list =
            if kind == :command,
              do: Enum.reject(list, &match?({:validates_input, _, _}, &1)),
              else: list

          if found,
            do: {:ok, list},
            else: {:error, "no `#{kind} #{name}` with a short name in #{inspect(title)}"}
        end)
      end,
      lwp
    )
  end

  @doc """
  The source without the scenarios called `names` (since 0.7.95, `mix
  datumo.scenarios.covered --remove`): in the slice `title`'s `scenarios do
  … end` of the model (which goes when it's left empty), or, with `title`
  `nil`, anywhere in a scenarios file.
  """
  def remove_scenarios(source, title, names, lwp \\ []) do
    drop = fn list ->
      Enum.reject(list, fn
        {:scenario, _, [name | _]} -> lit(name) in names
        _ -> false
      end)
    end

    edit(
      source,
      fn ast ->
        if title do
          update_slice(ast, title, fn list ->
            {:ok,
             Enum.flat_map(list, fn
               {:scenarios, meta, [[{key, body}]]} = s ->
                 if lit(key) == :do do
                   case drop.(statements(body)) do
                     [] -> []
                     kept -> [{:scenarios, meta, [[{key, block(kept)}]]}]
                   end
                 else
                   [s]
                 end

               s ->
                 [s]
             end)}
          end)
        else
          {:ok,
           Macro.prewalk(ast, fn
             {:defmodule, meta, [name, [{key, body}]]} ->
               {:defmodule, meta, [name, [{key, block(drop.(statements(body)))}]]}

             node ->
               node
           end)}
        end
      end,
      lwp
    )
  end

  @doc "The model without the slice `title`'s `scenarios Module` line."
  def drop_scenarios_line(source, title, lwp \\ []) do
    edit(
      source,
      fn ast ->
        update_slice(ast, title, fn list ->
          {:ok, Enum.reject(list, &match?({:scenarios, _, [{:__aliases__, _, _}]}, &1))}
        end)
      end,
      lwp
    )
  end

  @doc """
  The model with a statement added to each repeat of `title` that has a
  block whose lines tell a state change (it lists its command and events).
  """
  def add_to_repeats(source, title, statement, lwp \\ []) do
    edit(
      source,
      fn ast ->
        {:ok,
         update_repeats(ast, title, fn list ->
           if Enum.any?(list, &match?({:command, _, _}, &1)),
             do: {:ok, list ++ [quoted(statement)], true},
             else: {:ok, list, false}
         end)}
      end,
      lwp
    )
  end

  defp update_repeats(ast, title, fun) do
    Macro.prewalk(ast, fn
      {:repeats, meta, [name, opts | rest]} = node ->
        with true <- lit(name) == title,
             {kw, do_kw} <- split_do(opts, rest),
             {:ok, key, body} <- do_body(do_kw),
             {:ok, list, true} <- fun.(statements(body)) do
          rebuild_repeat(meta, name, kw, rest, key, block(list))
        else
          _ -> node
        end

      node ->
        node
    end)
  end

  # `repeats "X", as: "Y" do … end` parses as `[name, [as: …, do: …]]` or,
  # with the block apart, `[name, [as: …], [do: …]]`.
  defp split_do(opts, []) when is_list(opts) do
    {do_kw, kw} = Enum.split_with(opts, fn {k, _} -> lit(k) == :do end)
    if do_kw == [], do: nil, else: {kw, do_kw}
  end

  defp split_do(opts, [do_kw]) when is_list(do_kw), do: {opts, do_kw}
  defp split_do(_opts, _rest), do: nil

  defp rebuild_repeat(meta, name, kw, [], key, body),
    do: {:repeats, meta, [name, kw ++ [{key, body}]]}

  defp rebuild_repeat(meta, name, kw, [_], key, body),
    do: {:repeats, meta, [name, kw, [{key, body}]]}

  defp fields_text(fields),
    do: "[#{Enum.map_join(fields, ", ", fn {n, t} -> "#{n}: #{inspect(t)}" end)}]"

  defp put_marks(opts, marks) do
    Enum.reduce(marks, opts, fn
      {key, []}, acc -> Enum.reject(acc, fn {k, _} -> lit(k) == key end)
      {key, names}, acc -> put_opts(acc, [{key, inspect(names)}])
    end)
  end

  # Replaces or adds keyword options, keeping the others where they are.
  defp put_opts(opts, values) do
    opts = if is_list(opts), do: opts, else: lit(opts)

    Enum.reduce(values, opts, fn
      {_key, nil}, acc ->
        acc

      {key, text}, acc ->
        [{k, v}] = quoted("x(#{key}: #{text})") |> elem(2) |> hd()

        case Enum.find_index(acc, fn {k2, _} -> lit(k2) == key end) do
          nil -> acc ++ [{k, v}]
          i -> List.replace_at(acc, i, {elem(Enum.at(acc, i), 0), v})
        end
    end)
  end

  @doc "The model with `ref` added to the reads of the view `title`."
  def add_read(source, title, ref, lwp \\ []) do
    edit(
      source,
      &update_slice(&1, title, fn list ->
        case Enum.split_with(list, fn s -> word(s) == :reads end) do
          {[{:reads, meta, [items]}], _} ->
            items = List.wrap(lit(items)) ++ [quoted(ref)]

            {:ok,
             Enum.map(list, fn
               {:reads, _, _} -> {:reads, meta, [{:__block__, [], [items]}]}
               s -> s
             end)}

          _ ->
            {:error, "the view #{inspect(title)} has no `reads` in the model's source"}
        end
      end),
      lwp
    )
  end

  @doc """
  The model with a view's `reads` split along its steps (since 0.7.95,
  `mix datumo.gen.reads --split`): the owning slice `title` keeps the reads
  in `own` (event types), each repeat in `repeats` (`[{as, [type]}]`) gets
  a `reads` with its own, added to what it says already (a repeat without
  a block gets one). `named` says how a type is written in the owning
  `reads`: `%{type => module's last segment}` (`nil` for a type string).
  """
  def split_reads(source, title, own, repeats, named, lwp \\ []) do
    edit(
      source,
      fn ast ->
        with {:ok, ast, items} <- take_reads(ast, title, own, named) do
          {:ok,
           Enum.reduce(repeats, ast, fn {as, types}, ast ->
             put_repeat_reads(ast, as, Enum.map(types, &Map.fetch!(items, &1)))
           end)}
        end
      end,
      lwp
    )
  end

  # The owning `reads` left with `own`; the items of every type, by type.
  defp take_reads(ast, title, own, named) do
    {_, items} =
      Macro.prewalk(ast, nil, fn
        {kind, _, [name, opts]} = node, nil when kind in @kinds ->
          with true <- lit(name) == title,
               {:ok, _key, body} <- do_body(opts),
               {[{:reads, _, [items]}], _} <-
                 Enum.split_with(statements(body), &(word(&1) == :reads)) do
            {node, List.wrap(lit(items))}
          else
            _ -> {node, nil}
          end

        node, acc ->
          {node, acc}
      end)

    if items == nil do
      {:error, "the view #{inspect(title)} has no `reads` in the model's source"}
    else
      by_type =
        Map.new(named, fn {type, last_name} ->
          {type,
           Enum.find(items, fn item ->
             lit(item) == type or (last_name != nil and last(item) == last_name)
           end) || quoted(inspect(type))}
        end)

      kept = for type <- own, do: Map.fetch!(by_type, type)

      with {:ok, ast} <-
             update_slice(ast, title, fn list ->
               {:ok,
                Enum.map(list, fn
                  {:reads, meta, _} -> {:reads, meta, [{:__block__, [], [kept]}]}
                  s -> s
                end)}
             end),
           do: {:ok, ast, by_type}
    end
  end

  defp put_repeat_reads(ast, as, items) do
    Macro.prewalk(ast, fn
      {:repeats, meta, [name, opts | rest]} = node ->
        kw = if is_list(opts), do: opts, else: []

        if Enum.any?(kw, fn {k, v} -> lit(k) == :as and lit(v) == as end) do
          case split_do(opts, rest) do
            {kw, do_kw} ->
              {:ok, key, body} = do_body(do_kw)
              list = statements(body)

              list =
                case Enum.split_with(list, fn s -> word(s) == :reads end) do
                  {[{:reads, rmeta, [old]}], others} ->
                    [{:reads, rmeta, [{:__block__, [], [List.wrap(lit(old)) ++ items]}]} | others]

                  {[], others} ->
                    [{:reads, [], [{:__block__, [], [items]}]} | others]
                end

              rebuild_repeat(meta, name, kw, rest, key, block(list))

            nil ->
              line = meta[:line] || 1

              {:repeats, meta ++ [do: [line: line], end: [line: line]],
               [
                 name,
                 kw,
                 [{{:__block__, [line: line], [:do]}, {:reads, [], [{:__block__, [], [items]}]}}]
               ]}
          end
        else
          node
        end

      node ->
        node
    end)
  end

  @doc "The model with the slice's `status` replaced by `statement` (`nil` removes it)."
  def set_status(source, title, statement, lwp \\ []) do
    edit(
      source,
      &update_slice(&1, title, fn list ->
        list = Enum.reject(list, fn s -> word(s) == :status end)
        {:ok, if(statement, do: list ++ [quoted(statement)], else: list)}
      end),
      lwp
    )
  end

  @doc """
  The model with the slice a tombstone: its events (`event`, `produces`) and
  `statement` (its `status :retired`), nothing else; and `retired` lines added
  at the end of the model.
  """
  def tombstone(source, title, statement, retired, lwp \\ []) do
    edit(
      source,
      fn ast ->
        with {:ok, ast} <-
               update_slice(ast, title, fn list ->
                 {:ok,
                  Enum.filter(list, fn s -> word(s) in [:event, :produces] end) ++
                    [quoted(statement)]}
               end) do
          add_to_model(ast, retired)
        end
      end,
      lwp
    )
  end

  @doc "The model with `lines` (model-level statements) added at its end."
  def add_model_lines(source, lines, lwp \\ []),
    do: edit(source, &add_to_model(&1, lines), lwp)

  defp add_to_model(ast, []), do: {:ok, ast}

  defp add_to_model({:defmodule, _, [{:__aliases__, _, parts} | _]} = ast, lines) do
    update_module(ast, Module.concat(parts), fn list ->
      {:ok, list ++ Enum.map(lines, &quoted/1)}
    end)
  end

  defp add_to_model(_ast, _lines), do: {:error, "the model's source isn't one `defmodule`"}

  defp update_model({:defmodule, _, [{:__aliases__, _, parts} | _]} = ast, fun),
    do: update_module(ast, Module.concat(parts), fun)

  defp update_model(_ast, _fun), do: {:error, "the model's source isn't one `defmodule`"}

  ## Generated modules

  @doc "A command's source with fields added to its `embedded_schema`."
  def add_schema_fields(source, module, fields, lwp \\ []) do
    edit(
      source,
      &update_module(&1, module, fn list ->
        {list, found} =
          Enum.map_reduce(list, false, fn
            {:embedded_schema, meta, [opts]}, false ->
              {:ok, key, body} = do_body(opts)
              added = for {n, t} <- fields, do: quoted("field :#{n}, #{inspect(t)}")
              {{:embedded_schema, meta, [[{key, block(statements(body) ++ added)}]]}, true}

            s, found ->
              {s, found}
          end)

        if found, do: {:ok, list}, else: {:error, "#{inspect(module)} has no `embedded_schema`"}
      end),
      lwp
    )
  end

  @doc """
  A command's source with `use Datumo.Command, generated: …, optional: …`
  as given, and a `generated/1` leaf (raising `Datumo.NotWritten`) when it
  has generated fields and no `generated/1` yet.
  """
  def set_command_marks(source, module, generated, optional, lwp \\ []) do
    opts =
      [generated: generated, optional: optional]
      |> Enum.reject(fn {_, names} -> names == [] end)
      |> Enum.map_join(fn {key, names} -> ", #{key}: #{inspect(names)}" end)

    edit(
      source,
      &update_module(&1, module, fn list ->
        list =
          Enum.map(list, fn
            {:use, _, [{:__aliases__, _, [:Datumo, :Command]} | _]} ->
              quoted("use Datumo.Command#{opts}")

            s ->
              s
          end)

        has_leaf? =
          Enum.any?(list, fn statement ->
            match?({:def, _, [{:generated, _, [_]} | _]}, statement)
          end)

        leaf =
          if generated != [] and not has_leaf?,
            do: [
              quoted("""
              def generated(_actor),
                do: raise(Datumo.NotWritten, "#{module |> Module.split() |> List.last()}: generated/1, #{Enum.join(generated, ", ")}")
              """)
            ],
            else: []

        {:ok, list ++ leaf}
      end),
      lwp
    )
  end

  @doc """
  An event's source with `defstruct` and `@derive` as given. `personal` (the
  fields `@derive` keeps out of `inspect/1`) is written when not `[]`.
  """
  def set_event(source, module, type, keys, tags, lwp \\ [], personal \\ []) do
    derive = derive_opts(tags, personal)

    edit(
      source,
      &update_module(&1, module, fn list ->
        {:ok,
         Enum.map(list, fn
           {:defstruct, _, _} ->
             quoted("defstruct #{inspect(keys)}")

           {:@, _, [{:derive, _, _}]} ->
             quoted("@derive {Datumo.Event, type: #{inspect(type)}#{derive}}")

           s ->
             s
         end)}
      end),
      lwp
    )
  end

  @doc "An event's source with its `@derive` as given, the rest kept."
  def set_derive(source, module, type, tags, personal, lwp \\ []) do
    edit(
      source,
      &update_module(&1, module, fn list ->
        if Enum.any?(list, fn s -> match?({:@, _, [{:derive, _, _}]}, s) end),
          do:
            {:ok,
             Enum.map(list, fn
               {:@, _, [{:derive, _, _}]} ->
                 quoted(
                   "@derive {Datumo.Event, type: #{inspect(type)}#{derive_opts(tags, personal)}}"
                 )

               s ->
                 s
             end)},
          else: {:error, "#{inspect(module)} has no `@derive {Datumo.Event, …}`"}
      end),
      lwp
    )
  end

  @doc false
  def derive_opts(tags, personal) do
    if(tags == [], do: "", else: ", tags: #{inspect(tags)}") <>
      if personal == [], do: "", else: ", personal: #{inspect(personal)}"
  end

  @doc """
  The model with the option `key` (its source `text`) set on the `event`
  whose module ends in `name`: produced by the slice `title`, or, with
  `title` `nil`, in a chapter (the contract).
  """
  def set_event_option(source, title, name, key, text, lwp \\ []) do
    put = fn list ->
      {list, found} =
        Enum.map_reduce(list, false, fn
          {:event, meta, [alias_node | rest]} = s, false ->
            if last(alias_node) == name do
              opts = List.first(rest) || []
              {{:event, meta, [alias_node, put_opts(opts, [{key, text}])]}, true}
            else
              {s, false}
            end

          s, found ->
            {s, found}
        end)

      if found, do: {:ok, list}, else: {:error, "no `event` #{name} in the model's source"}
    end

    edit(
      source,
      fn ast ->
        if title, do: update_slice(ast, title, put), else: update_contract(ast, name, put)
      end,
      lwp
    )
  end

  @doc """
  The model with the event whose module ends in `name`, in the slice
  `title` (live or retired), given `values` (`[{key, source}]`, e.g.
  `{:fields, "[a: :string]"}`). A `produces` that names it gives it up for
  an `event` statement with those options (since 0.7.46).
  """
  def put_event(source, title, name, values, lwp \\ []) do
    edit(
      source,
      &update_slice(&1, title, fn list ->
        cond do
          Enum.any?(list, fn s -> event_named?(s, name) end) ->
            {:ok,
             Enum.map(list, fn
               {:event, meta, [alias_node | rest]} = s ->
                 if last(alias_node) == name,
                   do: {:event, meta, [alias_node, put_opts(List.first(rest) || [], values)]},
                   else: s

               s ->
                 s
             end)}

          true ->
            from_produces(list, name, values)
        end
      end),
      lwp
    )
  end

  defp event_named?({:event, _, [alias_node | _]}, name), do: last(alias_node) == name
  defp event_named?(_statement, _name), do: false

  defp from_produces(list, name, values) do
    {list, found} =
      Enum.flat_map_reduce(list, nil, fn
        {:produces, meta, [arg]} = s, nil ->
          items = lit(arg)
          items = if is_list(items), do: items, else: [arg]

          case Enum.split_with(items, &(last(&1) == name)) do
            {[alias_node], rest} ->
              event = {:event, meta, [alias_node, put_opts([], values)]}

              kept =
                if rest == [],
                  do: [],
                  else: [{:produces, meta, [{:__block__, [], [rest]}]}]

              {kept ++ [event], alias_node}

            _ ->
              {[s], nil}
          end

        s, found ->
          {[s], found}
      end)

    if found, do: {:ok, list}, else: {:error, "no event #{name} in the slice"}
  end

  @doc """
  The model with the `retired` line of `type` (a type string, or a module
  whose name ends in `name`) given `values`, as `put_event/5` (since 0.7.46).
  """
  def put_retired(source, type, name, values, lwp \\ []) do
    edit(
      source,
      &update_model(&1, fn list ->
        {list, found} =
          Enum.map_reduce(list, false, fn
            {:retired, meta, [arg, opts]} = s, false ->
              if lit(arg) == type or (is_binary(name) and last(arg) == name),
                do: {{:retired, meta, [arg, put_opts(opts, values)]}, true},
                else: {s, false}

            s, found ->
              {s, found}
          end)

        if found, do: {:ok, list}, else: {:error, "no `retired` #{type} in the model's source"}
      end),
      lwp
    )
  end

  defp update_contract(ast, name, fun) do
    {ast, found} =
      Macro.prewalk(ast, :none, fn
        {:chapter, meta, [chapter, opts]} = node, :none ->
          with {:ok, key, body} <- do_body(opts),
               list = statements(body),
               true <- Enum.any?(list, &contract_event?(&1, name)),
               {:ok, list} <- fun.(list) do
            {{:chapter, meta, [chapter, [{key, block(list)}]]}, :ok}
          else
            {:error, _} = error -> {node, error}
            _ -> {node, :none}
          end

        node, acc ->
          {node, acc}
      end)

    case found do
      :ok -> {:ok, ast}
      :none -> {:error, "no `event` #{name} in a chapter of the model's source"}
      error -> error
    end
  end

  @doc """
  The model with `purpose` (its source, `purpose :account, erase:
  :on_request`) added to its `personal_purposes` block, which is added at the
  end of the model when it has none.
  """
  def add_purpose(source, purpose, lwp \\ []) do
    edit(
      source,
      fn
        {:defmodule, _, [{:__aliases__, _, parts} | _]} = ast ->
          update_module(ast, Module.concat(parts), fn list ->
            {list, found} =
              Enum.map_reduce(list, false, fn
                {:personal_purposes, meta, [opts]} = s, false ->
                  case do_body(opts) do
                    {:ok, key, body} ->
                      {{:personal_purposes, meta,
                        [[{key, block(statements(body) ++ [quoted(purpose)])}]]}, true}

                    :error ->
                      {s, false}
                  end

                s, found ->
                  {s, found}
              end)

            if found,
              do: {:ok, list},
              else: {:ok, list ++ [quoted("personal_purposes do\n#{purpose}\nend")]}
          end)

        _ ->
          {:error, "the model's source isn't one `defmodule`"}
      end,
      lwp
    )
  end

  @doc """
  The model with `statement` (a `label` or a `message`, as source) in its
  `vocabulary` block, in place of the one for the same word and name
  (`label :due_on`) when there is one. A model without a vocabulary gets the
  block before its first chapter.
  """
  def put_vocabulary(source, statement, lwp \\ []),
    do: put_in_block(source, :vocabulary, statement, lwp)

  @doc """
  The model with `statement` (an `actor`, as source) in its `actors` block,
  in place of the one with the same name when there is one. A model without
  actors gets the block before its first chapter (after its vocabulary).
  """
  def put_actor(source, statement, lwp \\ []),
    do: put_in_block(source, :actors, statement, lwp)

  defp put_in_block(source, block_word, statement, lwp) do
    node = quoted(statement)
    {word, _, [name | _]} = node
    same = fn s -> match?({^word, _, [_ | _]}, s) and lit(hd(elem(s, 2))) == lit(name) end

    edit(
      source,
      fn ast ->
        update_model(ast, fn list ->
          {list, found} =
            Enum.map_reduce(list, false, fn
              {^block_word, meta, [opts]} = s, false ->
                case do_body(opts) do
                  {:ok, key, body} ->
                    body = statements(body)

                    body =
                      case Enum.find_index(body, same) do
                        nil -> body ++ [node]
                        i -> List.replace_at(body, i, node)
                      end

                    {{block_word, meta, [[{key, block(body)}]]}, true}

                  :error ->
                    {s, false}
                end

              s, found ->
                {s, found}
            end)

          if found do
            {:ok, list}
          else
            at = Enum.find_index(list, &match?({:chapter, _, _}, &1)) || length(list)
            {:ok, List.insert_at(list, at, quoted("#{block_word} do\n#{statement}\nend"))}
          end
        end)
      end,
      lwp
    )
  end

  @doc """
  The model with the view's `read_model` line given `shape` (its options as
  source, `"returns: :list, fields: [...]"`), in place of the `returns:`,
  `fields:` and `args:` it had; its other options stay.
  """
  def set_read_model_shape(source, title, shape, lwp \\ []) do
    {:read_model, _, [_, new]} = quoted("read_model X, " <> shape)

    edit(
      source,
      fn ast ->
        update_slice(ast, title, fn list ->
          case Enum.find_index(list, &(word(&1) == :read_model)) do
            nil ->
              {:error, "the view #{inspect(title)} has no `read_model` in the model's source"}

            i ->
              {:read_model, meta, [module | rest]} = Enum.at(list, i)

              kept =
                for {k, v} <- List.flatten(rest),
                    lit(k) not in [:returns, :fields, :args, :next_step],
                    do: {k, v}

              {:ok, List.replace_at(list, i, {:read_model, meta, [module, kept ++ new]})}
          end
        end)
      end,
      lwp
    )
  end

  @doc """
  The model with the slice's `refusals` saying `text` for `reason`: the
  statement added, or its entry for `reason` replaced.
  """
  def put_refusal(source, title, reason, text, lwp \\ []) do
    edit(
      source,
      fn ast ->
        update_slice(ast, title, fn list ->
          {words, list} =
            case Enum.find_index(list, &(word(&1) == :refusals)) do
              nil ->
                {[], list}

              i ->
                {:refusals, _, [kw]} = Enum.at(list, i)
                {plain(kw), List.delete_at(list, i)}
            end

          words =
            if Keyword.has_key?(words, reason),
              do: Keyword.replace!(words, reason, text),
              else: words ++ [{reason, text}]

          statement =
            "refusals " <>
              Enum.map_join(words, ", ", fn {k, v} ->
                Macro.inspect_atom(:key, k) <> " " <> inspect(v)
              end)

          {:ok, list ++ [quoted(statement)]}
        end)
      end,
      lwp
    )
  end

  @doc """
  The model's source with a `pack` line, after its `use`, `alias` and
  other `pack` lines. Refuses a second line for the same pack.
  """
  def add_pack(source, pack, line, lwp \\ []) do
    edit(
      source,
      fn
        {:defmodule, _, [{:__aliases__, _, parts} | _]} = ast ->
          update_module(ast, Module.concat(parts), fn list ->
            if Enum.any?(list, &pack_line?(&1, pack)) do
              {:error, "the model already brings in #{inspect(pack)}"}
            else
              # After the last `use`/`alias`/`pack`/…, or after the
              # module's leading attributes (`@moduledoc`) when it has none.
              at =
                case list
                     |> Enum.with_index()
                     |> Enum.filter(fn {node, _} ->
                       match?({k, _, _} when k in [:use, :alias, :pack, :require, :import], node)
                     end)
                     |> List.last() do
                  {_, i} -> i + 1
                  nil -> Enum.find_index(list, &(not match?({:@, _, _}, &1))) || length(list)
                end

              {:ok, List.insert_at(list, at, quoted(line))}
            end
          end)

        _ ->
          {:error, "the model's source isn't one `defmodule`"}
      end,
      lwp
    )
  end

  @doc """
  The model with the options of its `pack` line for `pack` changed: `fun`
  gets them as `[{key, node}]` and returns them changed (`{:ok, list}` or
  `{:error, message}`). A new value is a node: `quoted("~D[2026-12-12]")`.
  """
  def update_pack(source, pack, fun, lwp \\ []) do
    edit(
      source,
      fn
        {:defmodule, _, [{:__aliases__, _, parts} | _]} = ast ->
          update_module(ast, Module.concat(parts), fn list ->
            case Enum.find_index(list, &pack_line?(&1, pack)) do
              nil ->
                {:error, "the model doesn't bring in #{inspect(pack)}"}

              i ->
                {:pack, meta, [name | rest]} = Enum.at(list, i)
                opts = for {k, v} <- List.flatten(rest), do: {lit(k), v}

                with {:ok, opts} <- fun.(opts) do
                  keyword =
                    for {k, v} <- opts, do: {{:__block__, [format: :keyword], [k]}, v}

                  {:ok, List.replace_at(list, i, {:pack, meta, [name, keyword]})}
                end
            end
          end)

        _ ->
          {:error, "the model's source isn't one `defmodule`"}
      end,
      lwp
    )
  end

  @doc "The `pack` line's options for `pack`, as `[{key, node}]`; `nil` without one."
  def pack_options(source, pack) do
    with {:ok, ast, _} <- parse(source) do
      {_, found} =
        Macro.prewalk(ast, nil, fn
          {:pack, _, [{:__aliases__, _, parts} | rest]} = node, nil ->
            if Module.concat(parts) == pack,
              do: {node, for({k, v} <- List.flatten(rest), do: {lit(k), v})},
              else: {node, nil}

          node, acc ->
            {node, acc}
        end)

      found
    else
      _ -> nil
    end
  end

  @doc "A node as plain Elixir data (literals, lists, keywords, dates)."
  def plain(node) do
    node
    |> Macro.prewalk(fn
      {:__block__, _, [value]} -> value
      other -> other
    end)
    |> Code.eval_quoted()
    |> elem(0)
  end

  defp pack_line?({:pack, _, [{:__aliases__, _, parts} | _]}, pack),
    do: Module.concat(parts) == pack

  defp pack_line?(_, _), do: false

  @doc """
  A read model's source with an `apply_event/2` clause for `type` that
  raises `Datumo.NotWritten`, before its catch-all clause when it has one.
  """
  def add_apply_event(source, module, title, type, lwp \\ []) do
    clause =
      quoted("""
      def apply_event(_state, %{"event_type" => #{inspect(type)}}),
        do: raise(Datumo.NotWritten, "#{title}: apply_event/2 for #{type}")
      """)

    edit(
      source,
      &update_module(&1, module, fn list ->
        catch_all =
          Enum.find_index(list, fn
            {:def, _, [{:apply_event, _, [_, {var, _, ctx}]} | _]}
            when is_atom(var) and is_atom(ctx) ->
              true

            _ ->
              false
          end)

        {:ok, if(catch_all, do: List.insert_at(list, catch_all, clause), else: list ++ [clause])}
      end),
      lwp
    )
  end

  @doc "A scenarios module's source with `scenario` (code) added at the end."
  def add_scenario(source, module, scenario, lwp \\ []) do
    edit(
      source,
      &update_module(&1, module, fn list -> {:ok, list ++ [quoted(scenario)]} end),
      lwp
    )
  end

  @doc "A source with `alias` lines added after the module's last alias, unless there."
  def add_aliases(source, module, modules, lwp \\ []) do
    edit(
      source,
      &update_module(&1, module, fn list ->
        present =
          for {:alias, _, [{:__aliases__, _, parts} | _]} <- list, do: Module.concat(parts)

        new = for m <- modules, Module.concat([m]) not in present, do: quoted("alias #{m}")
        {:ok, insert_many_after(list, :alias, new)}
      end),
      lwp
    )
  end

  defp insert_many_after(list, _word, []), do: list

  defp insert_many_after(list, word, nodes) do
    case list
         |> Enum.with_index()
         |> Enum.filter(fn {s, _} -> word(s) == word end)
         |> List.last() do
      nil ->
        # After the last `use` (and the @moduledoc above it), else first.
        case list |> Enum.with_index() |> Enum.filter(fn {s, _} -> word(s) == :use end) do
          [] ->
            {docs, rest} = Enum.split_while(list, &moduledoc?/1)
            docs ++ nodes ++ rest

          uses ->
            {_, i} = List.last(uses)
            {before, rest} = Enum.split(list, i + 1)
            before ++ nodes ++ rest
        end

      {_, i} ->
        {before, rest} = Enum.split(list, i + 1)
        before ++ nodes ++ rest
    end
  end

  defp moduledoc?({:@, _, [{:moduledoc, _, _}]}), do: true
  defp moduledoc?(_statement), do: false
end
