defmodule Datumo.Gen.PackOps do
  @moduledoc """
  What an app does with a pack it brought in, after `mix
  datumo.pack.install` (since 0.7.44): see what a newer model version
  changes (`diff/3`), take a slice over as its own (`eject/4`), or remove
  the pack (`remove/3`). Each change is ops for the generator tasks, as
  `Datumo.Gen.Change`'s are.
  """

  alias Datumo.Gen.Edit
  alias Datumo.Pack
  alias Datumo.Pack.{Lock, Use}

  ## Remove

  @doc """
  Removes `pack` from the app: its `pack` line gets `retired: date`. Its
  slices stay as tombstones, so the events it wrote stay readable and their
  types reserved; nothing of it runs or is served, and its hooks may go.
  The package stays a dependency: its event structs are the store's.
  """
  def remove(ctx, pack, %Date{} = date) do
    source = File.read!(ctx.model_file)

    case Edit.pack_options(source, pack) do
      nil ->
        {:error, ["the model doesn't bring in #{inspect(pack)}"]}

      opts ->
        if Keyword.has_key?(opts, :retired) do
          {:error, ["#{inspect(pack)} is removed already (`retired:`)"]}
        else
          update = fn opts ->
            {:ok, Keyword.delete(opts, :hooks) ++ [retired: Edit.quoted(inspect(date))]}
          end

          case Edit.update_pack(source, pack, update, ctx.lwp) do
            {:ok, model} -> {:ok, [{:write, ctx.model_file, model}]}
            {:error, message} -> {:error, [message]}
          end
        end
    end
  end

  ## Diff

  @doc """
  What moving the app's `pack` line to version `to` (default: the pack's
  latest) changes: `{:ok, from, to, lines}`, each line a change to a slice,
  to the hooks, or to a slice the app took over (`except:`), which it must
  port by hand.
  """
  def diff(%Datumo.Model{packs: packs}, pack, to \\ nil) do
    case Enum.find(packs, &match?(%Use{module: ^pack}, &1)) do
      nil ->
        {:error, "the model doesn't bring in #{inspect(pack)}"}

      %Use{version: from, except: except} ->
        to = to || Enum.max(Pack.versions(pack))

        if Pack.version_model(pack, to) == nil do
          {:error,
           "#{inspect(pack)} has no model version #{inspect(to)}: #{inspect(Pack.versions(pack))}"}
        else
          {:ok, from, to, lines(Lock.snapshot(pack, from), Lock.snapshot(pack, to), except)}
        end
    end
  end

  defp lines(old, new, except) do
    {o, n} = {slices(old), slices(new)}
    names = Enum.uniq(Map.keys(o) ++ Map.keys(n))

    slice_lines =
      for name <- names, o[name] != n[name] do
        taken = if name in except, do: " (the app took it over: port it by hand)", else: ""

        cond do
          o[name] == nil ->
            "+ slice #{inspect(name)} (#{n[name]["type"]})" <> taken

          n[name] == nil ->
            "- slice #{inspect(name)}" <> taken

          true ->
            "~ slice #{inspect(name)}: #{Enum.join(changed(o[name], n[name]), ", ")}" <> taken
        end
      end

    {oh, nh} = {old["hooks"], new["hooks"]}

    hook_lines =
      Enum.map(nh -- oh, fn [h, a] -> "+ hook #{h}/#{a}: write it in the hooks module" end) ++
        Enum.map(oh -- nh, fn [h, a] -> "- hook #{h}/#{a}: no longer called" end)

    slice_lines ++ hook_lines
  end

  defp slices(snapshot) do
    for c <- snapshot["chapters"], s <- c["slices"], into: %{}, do: {s["name"], s}
  end

  defp changed(old, new) do
    for key <- Enum.uniq(Map.keys(old) ++ Map.keys(new)) |> Enum.sort(),
        old[key] != new[key],
        do: key
  end

  ## Eject

  @doc """
  Takes the pack slice `name` (as the pack names it: "Request erasure") over
  as the app's own:

    * its entry joins the app's model, in the chapter `opts[:chapter]`
      (default: the pack's chapter's name), with its expanded name kept
      ("datumo.erasure/Request erasure"), so nothing served or stored
      changes; its `access:` moves with it;
    * its command, decider, read model, processor and scenarios are copied
      into the app as `<into>.<…>` (`opts[:into]`, default
      `<App>.<Pack's last name>`), each in its own file;
    * the `pack` line gets it in `except:`.

  The events stay the pack's: they're frozen, and their structs come from
  the package. Code copied that calls the pack (`Datumo.Pack.hook/3`,
  `settings/1`, …) still needs it installed: `{:ok, ops, calls}` lists those.
  """
  def eject(ctx, pack, name, opts \\ []) do
    with {:ok, use} <- installed(ctx.model, pack),
         :ok <- if(name in use.except, do: {:error, "#{name} is taken over already"}, else: :ok),
         model_module = Pack.version_model(pack, use.version),
         {:ok, chapter, slice} <- pack_slice(model_module, name),
         {:ok, model_file} <- Datumo.Gen.Shape.source(model_module),
         {:ok, node, aliases} <- slice_node(File.read!(model_file), name) do
      into = opts[:into] || "#{ctx.namespace}.#{pack |> Module.split() |> List.last()}"
      ns = use.name
      renames = renames(slice, pack, into)
      source = File.read!(ctx.model_file)
      pack_opts = Edit.pack_options(source, pack)
      access = pack_opts |> Keyword.get(:access) |> then(&if(&1, do: Edit.plain(&1), else: []))
      access_of = Enum.find_value(access, fn {k, v} -> if to_string(k) == name, do: v end)

      entry =
        node
        |> expand(aliases)
        |> rename(renames)
        |> entry(ns, access_of)
        |> Code.quoted_to_algebra(
          locals_without_parens: Datumo.Model.locals_without_parens() ++ ctx.lwp
        )
        |> Inspect.Algebra.format(98)
        |> IO.iodata_to_binary()
        |> Kernel.<>("\n")

      except = Enum.uniq(use.except ++ [name])

      update = fn opts ->
        opts =
          opts
          |> put_opt(:except, Edit.quoted(inspect(except)))
          |> then(fn opts ->
            case Enum.reject(access, fn {k, _} -> to_string(k) == name end) do
              ^access -> opts
              [] -> Keyword.delete(opts, :access)
              rest -> put_opt(opts, :access, Edit.quoted(inspect(rest)))
            end
          end)

        {:ok, opts}
      end

      with {:ok, model} <- Datumo.Gen.insert(source, opts[:chapter] || chapter, entry),
           {:ok, model} <- Edit.update_pack(model, pack, update, ctx.lwp),
           {:ok, files} <- copies(renames, ns, name) do
        calls =
          for {:write, _, text} <- files,
              [call] <- Regex.scan(~r/Datumo\.Pack\.\w+[?!]?/, text),
              uniq: true,
              do: call

        {:ok, files ++ [{:write, ctx.model_file, model}], calls}
      else
        {:error, message} -> {:error, [message]}
      end
    else
      {:error, message} -> {:error, [message]}
    end
  end

  defp installed(model, pack) do
    case Enum.find(model.packs, &match?(%Use{module: ^pack}, &1)) do
      nil -> {:error, "the model doesn't bring in #{inspect(pack)}"}
      %Use{retired: %Date{}} -> {:error, "#{inspect(pack)} is removed (`retired:`)"}
      use -> {:ok, use}
    end
  end

  defp pack_slice(model_module, name) do
    model = model_module.__datumo_model__()

    case Enum.find(Datumo.Model.all_slices(model), fn {_, s} -> s.name == name end) do
      nil -> {:error, "#{inspect(model_module)} has no slice #{inspect(name)}"}
      {chapter, slice} -> {:ok, chapter, slice}
    end
  end

  @kinds [:state_change, :state_view, :automation]

  # The slice's node in the pack model's source, and the source's aliases.
  defp slice_node(source, name) do
    {:ok, ast} = Code.string_to_quoted(source)

    {_, {node, aliases}} =
      Macro.prewalk(ast, {nil, %{}}, fn
        {kind, _, [^name, [do: _]]} = n, {nil, aliases} when kind in @kinds ->
          {n, {n, aliases}}

        {:alias, _, [{:__aliases__, _, parts}, [as: {:__aliases__, _, [as]}]]} = n, {s, a} ->
          {n, {s, Map.put(a, as, parts)}}

        {:alias, _, [{{:., _, [{:__aliases__, _, base}, :{}]}, _, many}]} = n, {s, a} ->
          {n,
           {s,
            Enum.reduce(many, a, fn {:__aliases__, _, parts}, a ->
              Map.put(a, List.last(parts), base ++ parts)
            end)}}

        {:alias, _, [{:__aliases__, _, parts}]} = n, {s, a} ->
          {n, {s, Map.put(a, List.last(parts), parts)}}

        n, acc ->
          {n, acc}
      end)

    if node, do: {:ok, node, aliases}, else: {:error, "no slice #{inspect(name)} in its source"}
  end

  defp expand(node, aliases) do
    Macro.prewalk(node, fn
      {:__aliases__, meta, [head | rest]} = n ->
        case aliases do
          %{^head => parts} -> {:__aliases__, meta, parts ++ rest}
          _ -> n
        end

      n ->
        n
    end)
  end

  # The slice's leaf modules, each with its name in the app. Not its events.
  defp renames(%Datumo.Model.Slice{} = s, pack, into) do
    prefix = Module.split(pack)

    for module <-
          [
            s.command && s.command.module,
            s.decider,
            s.read_model && s.read_model.module,
            s.processor && s.processor.module,
            s.scenarios_module
          ],
        module != nil,
        uniq: true do
      parts = Module.split(module)

      rest =
        if List.starts_with?(parts, prefix),
          do: Enum.drop(parts, length(prefix)),
          else: [List.last(parts)]

      {module, Module.concat([into | rest])}
    end
  end

  defp rename(node, renames) do
    Macro.prewalk(node, fn
      {:__aliases__, meta, parts} = n ->
        case List.keyfind(renames, Module.concat(parts), 0) do
          {_, new} -> {:__aliases__, meta, new |> Module.split() |> Enum.map(&String.to_atom/1)}
          nil -> n
        end

      n ->
        n
    end)
  end

  # The pack's names, as the app's model knows them.
  defp entry({kind, meta, [name, [do: body]]}, ns, access) do
    statements =
      case body do
        {:__block__, _, list} -> list
        one -> [one]
      end

    statements =
      Enum.map(statements, fn
        {:todo, m, [todo]} when is_binary(todo) ->
          {:todo, m, ["#{ns}/#{todo}"]}

        # The expansion's names: the processor's and the read model's.
        {word, m, [module, opts]} when word in [:processor, :read_model] and is_list(opts) ->
          opts =
            Enum.map(opts, fn
              {:name, n} when is_binary(n) -> {:name, "#{ns}/#{n}"}
              other -> other
            end)

          {word, m, [module, opts]}

        other ->
          other
      end) ++ if(access, do: [{:access, [], [access]}], else: [])

    {kind, meta, ["#{ns}/#{name}", [do: {:__block__, [], statements}]]}
  end

  defp put_opt(opts, key, value) do
    if Keyword.has_key?(opts, key),
      do: List.keyreplace(opts, key, 0, {key, value}),
      else: opts ++ [{key, value}]
  end

  # Each leaf module's source, renamed, in its own file.
  defp copies(renames, ns, name) do
    longest_first = Enum.sort_by(renames, fn {old, _} -> -String.length(inspect(old)) end)

    Enum.reduce_while(renames, {:ok, []}, fn {old, new}, {:ok, acc} ->
      case module_source(old) do
        {:ok, text} ->
          text =
            text
            |> split_brace_aliases()
            |> then(fn text ->
              Enum.reduce(longest_first, text, fn {o, n}, t ->
                Regex.replace(~r/\b#{Regex.escape(inspect(o))}\b(?!\.[A-Z])/, t, inspect(n))
              end)
            end)
            |> String.replace(~s(slice: "#{name}"), ~s(slice: "#{ns}/#{name}"))

          path = Path.join("lib", Macro.underscore(inspect(new)) <> ".ex")
          {:cont, {:ok, acc ++ [{:write, path, text}]}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
  end

  # `defmodule M do … end`, cut from its file.
  defp module_source(module) do
    with {:ok, file} <- Datumo.Gen.Shape.source(module),
         text = File.read!(file),
         {:ok, ast} <- Code.string_to_quoted(text, token_metadata: true) do
      {_, found} =
        Macro.prewalk(ast, nil, fn
          {:defmodule, meta, [{:__aliases__, _, parts} | _]} = n, nil ->
            if Module.concat(parts) == module,
              do: {n, {meta[:line], meta[:end][:line]}},
              else: {n, nil}

          n, acc ->
            {n, acc}
        end)

      case found do
        {from, to} ->
          lines = text |> String.split("\n") |> Enum.slice((from - 1)..(to - 1))
          {:ok, Enum.join(lines, "\n") <> "\n"}

        nil ->
          {:error, "#{inspect(module)} isn't a top-level module of #{file}"}
      end
    else
      {:error, {_, message, token}} -> {:error, "#{inspect(module)}: #{message}#{token}"}
      {:error, _} = error -> error
    end
  end

  # `alias A.{B, C}` as `alias A.B` and `alias A.C`, so each can be renamed.
  defp split_brace_aliases(text) do
    Regex.replace(~r/^(\s*)alias ([\w.]+)\.\{([^}]+)\}\s*$/m, text, fn _, indent, base, many ->
      many
      |> String.split(",")
      |> Enum.map_join("\n", &"#{indent}alias #{base}.#{String.trim(&1)}")
    end)
  end
end
