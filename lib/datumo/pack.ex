defmodule Datumo.Pack do
  @moduledoc """
  A whole capability brought into an app's model through one line (since
  0.7.41): its chapters, slices, events and scenarios come from a library,
  and the app's `model.ex` says only which pack, at which version, with which
  settings.

      pack Datumo.Erasure,
        version: 1,
        hooks: Library.Packs.Erasure,
        subject: :member_id,
        labels: [chapter: "Datos personales", "Request erasure": "Olvidar a la persona"],
        access: ["Request erasure": :admin],
        except: []

  ## Writing a pack

  A pack is a module that `use`s `Datumo.Pack`, and one model module per
  version of its model (`use Datumo.Model`, with chapters like any app's):

      defmodule Datumo.Erasure do
        use Datumo.Pack,
          namespace: "datumo.erasure",
          versions: [{1, Datumo.Erasure.Model.V1}],
          options: [subject: :atom, deadline_days: {:integer, 30}],
          hooks: [may_request?: 2, notify_recipients: 1]
      end

    * `namespace:` (`<owner>.<pack>`) prefixes every event type and tag the
      pack's model declares: `datumo.erasure.ErasureRequested`,
      `datumo.erasure.subject:u1`. The app's queries never match the pack's
      events by accident, nor the pack's the app's.
    * `versions:` the model versions this release provides, each with its
      model module. A release adds versions; it never drops one an app may
      be on, and never changes a type an app may have deployed.
    * `options:` the settings an app may give on its `pack` line: a type
      (`:atom`, `:integer`, `:string`, `:boolean`), or `{type, default}`.
    * `hooks:` the functions the app writes (name and arity), in the module
      its `pack` line names (`hooks:`); `mix datumo.pack.install` writes them
      as unwritten leaves. The pack calls them with `hook/3`.

  ## In the app

  The pack's chapters join the app's model when it compiles, so every check,
  scenario, transport, the IDE and the JSON model see them. A pack slice is
  named `<namespace>/<name>` (`datumo.erasure/Request erasure`), and carries
  `pack:` and the app's `label:`. `labels:` names, in the app's language,
  the chapter (`chapter:`), slices, commands and events; stored names never
  change. `access:` serves a pack slice like an app's (without, it isn't
  served). `except:` leaves pack slices out: ones the app doesn't use, or
  has taken over as its own.

  The rule that keeps the two apart: **a pack never names an app's events or
  modules**. The app reads the pack's events and sends its commands; what
  the pack needs from the app comes through its hooks, or as command data.
  """

  alias Datumo.Model
  alias Datumo.Model.{Chapter, Element, Slice}

  defmodule Spec do
    @moduledoc "A pack's declaration (`use Datumo.Pack`)."
    defstruct module: nil, namespace: nil, versions: [], options: [], hooks: []
    @type t :: %__MODULE__{}
  end

  defmodule Use do
    @moduledoc """
    A pack as one app's model uses it: its namespace and module, the model
    version, the app's hooks module and settings, and the slices left out.
    """
    defstruct name: nil, module: nil, version: nil, hooks: nil, settings: %{}, except: []
    @type t :: %__MODULE__{}
  end

  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      @doc false
      def __datumo_pack__,
        do: %Datumo.Pack.Spec{
          module: __MODULE__,
          namespace: Keyword.fetch!(unquote(opts), :namespace),
          versions: Keyword.fetch!(unquote(opts), :versions),
          options: Keyword.get(unquote(opts), :options, []),
          hooks: Keyword.get(unquote(opts), :hooks, [])
        }
    end
  end

  @known [:version, :hooks, :labels, :access, :except]

  @doc false
  # The pack's chapters as the app uses them, its `Use`, and the problems:
  # `{chapters, use, problems}`.
  def expand(module, opts) do
    say = fn message -> "pack #{inspect(module)}: #{message}" end

    with {:module, _} <- Code.ensure_compiled(module),
         true <- function_exported?(module, :__datumo_pack__, 0) do
      spec = module.__datumo_pack__()
      say = fn message -> "pack #{spec.namespace}: #{message}" end
      version = Keyword.get(opts, :version)

      case List.keyfind(spec.versions, version, 0) do
        nil ->
          {[], nil,
           [
             say.(
               "`version:` is one of #{inspect(Enum.map(spec.versions, &elem(&1, 0)))}, not #{inspect(version)}"
             )
           ]}

        {^version, model_module} ->
          expand(spec, model_module.__datumo_model__(), version, opts, say)
      end
    else
      _ -> {[], nil, [say.("isn't a pack (use Datumo.Pack)")]}
    end
  end

  defp expand(spec, %Model{} = pm, version, opts, say) do
    ns = spec.namespace
    names = for c <- pm.chapters, s <- c.slices, do: s.name
    option_names = Enum.map(spec.options, &elem(&1, 0))
    labels = Map.new(Keyword.get(opts, :labels, []), fn {k, v} -> {to_string(k), v} end)
    access = Map.new(Keyword.get(opts, :access, []), fn {k, v} -> {to_string(k), v} end)
    except = opts |> Keyword.get(:except, []) |> Enum.map(&to_string/1)
    {settings, setting_problems} = settings(spec.options, opts)
    hook_problems = hooks(spec.hooks, Keyword.get(opts, :hooks))

    labelled =
      ["chapter" | names] ++
        for(
          c <- pm.chapters,
          s <- c.slices,
          e <- [s.command | s.produces],
          e != nil,
          do: short(e, ns)
        ) ++
        for(c <- pm.chapters, e <- c.events, do: short(e, ns))

    problems =
      Enum.map(Keyword.keys(opts) -- (@known ++ option_names), &say.("unknown option `#{&1}:`")) ++
        setting_problems ++
        hook_problems ++
        for(
          n <- except,
          n not in names,
          do: say.("`except:` names no slice of it: #{inspect(n)}")
        ) ++
        for(
          n <- Map.keys(access),
          n not in names,
          do: say.("`access:` names no slice of it: #{inspect(n)}")
        ) ++
        for(
          n <- Map.keys(labels),
          n not in labelled,
          do: say.("`labels:` names nothing of it: #{inspect(n)}")
        ) ++
        namespace_problems(pm, ns, say)

    mark = %{name: ns, version: version}

    chapters =
      for %Chapter{} = c <- pm.chapters do
        %{
          c
          | name: "#{ns}/#{c.name}",
            label: labels["chapter"],
            pack: mark,
            events: Enum.map(c.events, &label(&1, labels, ns)),
            slices:
              for %Slice{} = s <- c.slices, s.name not in except do
                %{
                  s
                  | name: "#{ns}/#{s.name}",
                    label: labels[s.name],
                    pack: mark,
                    # Served only as the app says: the pack can't open the app.
                    access: atom_access(Map.get(access, s.name)),
                    command: label(s.command, labels, ns),
                    produces: Enum.map(s.produces, &label(&1, labels, ns))
                }
              end
        }
      end

    use = %Use{
      name: ns,
      module: spec.module,
      version: version,
      hooks: Keyword.get(opts, :hooks),
      settings: settings,
      except: except
    }

    {chapters, use, problems}
  end

  defp atom_access(nil), do: nil
  defp atom_access(access) when is_atom(access), do: access
  defp atom_access(access), do: String.to_atom(to_string(access))

  # An element's name without the namespace: an event's type, a command's module's last part.
  defp short(%Element{module: m} = e, ns) do
    cond do
      String.starts_with?(e.name || "", ns <> ".") -> String.replace_prefix(e.name, ns <> ".", "")
      is_atom(m) and m != nil -> m |> Module.split() |> List.last()
      true -> e.name
    end
  end

  defp label(nil, _labels, _ns), do: nil
  defp label(%Element{} = e, labels, ns), do: %{e | label: labels[short(e, ns)]}

  defp namespace_problems(%Model{} = pm, ns, say) do
    events =
      for(c <- pm.chapters, s <- c.slices, e <- s.produces, do: e) ++
        for(c <- pm.chapters, e <- c.events, do: e)

    for %Element{} = e <- Enum.uniq_by(events, & &1.name),
        problem <-
          if(String.starts_with?(e.name, ns <> "."),
            do: [],
            else: ["the event #{e.name} isn't in its namespace (#{ns}.…)"]
          ) ++
            for(
              t <- e.tags || [],
              not String.starts_with?(t, ns <> "."),
              do: "#{e.name}'s tag #{t} isn't in its namespace (#{ns}.…)"
            ),
        do: say.(problem)
  end

  defp settings(options, opts) do
    Enum.reduce(options, {%{}, []}, fn {name, type}, {acc, problems} ->
      {type, default} = with({t, d} <- type, do: {t, d}, else: (t -> {t, :none}))

      case Keyword.fetch(opts, name) do
        {:ok, value} ->
          if type?(type, value),
            do: {Map.put(acc, name, value), problems},
            else:
              {acc,
               problems ++ ["pack option `#{name}:` is #{inspect(type)}, not #{inspect(value)}"]}

        :error when default == :none ->
          {acc, problems ++ ["pack option `#{name}:` is required"]}

        :error ->
          {Map.put(acc, name, default), problems}
      end
    end)
  end

  defp type?(:atom, v), do: is_atom(v)
  defp type?(:integer, v), do: is_integer(v)
  defp type?(:string, v), do: is_binary(v)
  defp type?(:boolean, v), do: is_boolean(v)
  defp type?(_type, _v), do: true

  defp hooks([], nil), do: []

  defp hooks([_ | _], nil),
    do: ["`hooks:` names the module with its hooks (mix datumo.pack.install writes it)"]

  defp hooks(specs, module) do
    case Code.ensure_compiled(module) do
      {:module, _} ->
        missing =
          for {name, arity} <- specs,
              not function_exported?(module, name, arity),
              do: "#{name}/#{arity}"

        if missing == [],
          do: [],
          else: ["#{inspect(module)} lacks the hook(s) #{Enum.join(missing, ", ")}"]

      # Still compiling in this build: the model's late check looks again.
      {:error, :unavailable} ->
        []

      _ ->
        ["the hooks module #{inspect(module)} doesn't exist"]
    end
  end

  ## At run time

  @doc """
  Makes `model`'s packs' hooks and settings known to `hook/3` and
  `settings/1`. `Datumo.App` calls it when it starts.
  """
  def register(model) do
    for %Use{} = use <- model.__datumo_model__().packs,
        do: :persistent_term.put({__MODULE__, use.module}, use)

    :ok
  end

  @doc "The app's settings for `pack` (its `pack` line, with the defaults)."
  def settings(pack), do: registered!(pack).settings

  @doc "Calls the app's hook `name` of `pack` with `args`."
  def hook(pack, name, args) when is_list(args), do: apply(registered!(pack).hooks, name, args)

  defp registered!(pack) do
    :persistent_term.get({__MODULE__, pack}, nil) ||
      raise ArgumentError,
            "#{inspect(pack)} isn't in a running app's model (Datumo.App registers it)"
  end
end
