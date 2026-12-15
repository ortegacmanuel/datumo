defmodule Datumo.Pack do
  @moduledoc """
  A whole piece of domain brought into an app's model through one line (since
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
      model module (`{2, MyPack.Model.V2}`, or `{2, MyPack.Model.V2, hooks:
      [...]}` when the version asks for other hooks). A version also says
      which capabilities it needs (`requires: [Datumo.Mail]`, or
      `[{Datumo.Mail, contract: 1}]`) and which variables the deploy recipe
      must put in the server's `.env` (`env: [TOKEN_SECRET:
      :generated_secret]`, named `<APP>_TOKEN_SECRET` there; see
      `Datumo.Capability`). A release adds
      versions; it never drops one an app may be on, and never changes a
      type an app may have deployed: `mix datumo.pack.lock` and `mix
      datumo.pack.check` hold it to that.
    * `options:` the settings an app may give on its `pack` line: a type
      (`:atom`, `:integer`, `:string`, `:boolean`), or `{type, default}`.
    * `hooks:` the functions the app writes (name and arity), in the module
      its `pack` line names (`hooks:`); `mix datumo.pack.install` writes them
      as unwritten leaves. The pack calls them with `hook/3`. A version may
      ask for others (above).

  ## In the app

  The pack's chapters join the app's model when it compiles, so every check,
  scenario, transport, the IDE and the JSON model see them. A pack slice is
  named `<namespace>/<name>` (`datumo.erasure/Request erasure`), and carries
  `pack:` and the app's `label:`. `labels:` names, in the app's language,
  the chapter (`chapter:`), slices, commands and events; stored names never
  change. `access:` serves a pack slice like an app's (without, it isn't
  served). `except:` leaves pack slices out: ones the app doesn't use, or
  has taken over as its own (`mix datumo.pack.eject`). `retired: ~D[…]`
  removes the pack (`mix datumo.pack.remove`): its slices stay as
  tombstones, so its events stay readable, and nothing of it runs.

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
    defstruct name: nil,
              module: nil,
              version: nil,
              hooks: nil,
              settings: %{},
              except: [],
              retired: nil

    @type t :: %__MODULE__{}
  end

  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      @datumo_pack_opts opts
      @doc false
      def __datumo_pack__,
        do: %Datumo.Pack.Spec{
          module: __MODULE__,
          namespace: Keyword.fetch!(@datumo_pack_opts, :namespace),
          versions: Keyword.fetch!(@datumo_pack_opts, :versions),
          options: Keyword.get(@datumo_pack_opts, :options, []),
          hooks: Keyword.get(@datumo_pack_opts, :hooks, [])
        }
    end
  end

  @known [:version, :hooks, :labels, :access, :except, :retired]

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

      case version_model(spec, version) do
        nil ->
          {[], nil,
           [
             say.(
               "`version:` is one of #{inspect(Enum.map(spec.versions, &elem(&1, 0)))}, not #{inspect(version)}"
             )
           ]}

        model_module ->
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
    retired = Keyword.get(opts, :retired)

    # A retired pack runs nothing: its hooks may be gone.
    hook_problems =
      if retired, do: [], else: hook_problems(hooks(spec, version), Keyword.get(opts, :hooks))

    retired_problems =
      if retired == nil or is_struct(retired, Date),
        do: [],
        else: [say.("`retired:` is the date it was removed (~D[…]), not #{inspect(retired)}")]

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
        retired_problems ++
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
                    todo: if(is_binary(s.todo), do: "#{ns}/#{s.todo}", else: s.todo),
                    read_model: named(s.read_model, ns),
                    processor: named(s.processor, ns),
                    command: label(s.command, labels, ns),
                    produces: Enum.map(s.produces, &label(&1, labels, ns))
                }
                |> with_vocabulary(pm.vocabulary)
                |> retire(retired)
              end
        }
      end

    use = %Use{
      name: ns,
      module: spec.module,
      version: version,
      hooks: Keyword.get(opts, :hooks),
      settings: settings,
      except: except,
      retired: if(is_struct(retired, Date), do: retired)
    }

    {chapters, use, problems}
  end

  # The pack's vocabulary, carried onto each of its slices: its command's
  # fields' words and the messages for the reasons its scenarios expect, under
  # what the slice says itself. The app's vocabulary goes over both
  # (`Datumo.Vocabulary`).
  defp with_vocabulary(%Slice{} = s, %Model.Vocabulary{} = v) do
    expected = Model.expected_refusals(s)

    refusals =
      s.refusals ++
        for {reason, text} <- v.messages,
            to_string(reason) in expected,
            not Keyword.has_key?(s.refusals, reason),
            do: {reason, text}

    %{s | refusals: refusals, command: element_vocabulary(s.command, v)}
  end

  defp element_vocabulary(%Element{module: module} = e, v)
       when is_atom(module) and module != nil do
    fields =
      cond do
        is_list(e.fields) ->
          Keyword.keys(e.fields)

        Code.ensure_loaded?(module) and function_exported?(module, :__struct__, 0) ->
          module.__struct__() |> Map.from_struct() |> Map.keys()

        true ->
          []
      end

    pick = fn own, words ->
      own = own || []
      extra = for {f, w} <- words, f in fields, not Keyword.has_key?(own, f), do: {f, w}
      if own ++ extra == [], do: nil, else: own ++ extra
    end

    %{e | labels: pick.(e.labels, v.labels), values: pick.(e.values, v.values)}
  end

  defp element_vocabulary(e, _v), do: e

  # A read model's or processor's name, in the namespace too: an automation's
  # `todo` names its view by it, and two packs' processors mustn't collide.
  defp named(nil, _ns), do: nil
  defp named(%Element{name: name} = e, ns) when is_binary(name), do: %{e | name: "#{ns}/#{name}"}
  defp named(e, _ns), do: e

  # Removed from the app: every slice a tombstone, its events still readable.
  defp retire(slice, %Date{} = date) do
    if slice.status == :retired,
      do: slice,
      else: %{slice | status: :retired, since: date, sunset: nil, access: nil}
  end

  defp retire(slice, _retired), do: slice

  @doc """
  The model module of `version` of a pack (its spec or module); `nil` when
  it has none.
  """
  def version_model(%Spec{versions: versions}, version) do
    case Enum.find(versions, &(elem(&1, 0) == version)) do
      nil -> nil
      found -> elem(found, 1)
    end
  end

  def version_model(pack, version) when is_atom(pack),
    do: version_model(pack.__datumo_pack__(), version)

  @doc """
  The hooks `version` of a pack asks the app for: the version's own
  (`{2, Model.V2, hooks: [...]}`), or the pack's `hooks:`. A new hook is a
  new model version: an app on an older one isn't asked for it.
  """
  def hooks(%Spec{} = spec, version) do
    case Enum.find(spec.versions, &(elem(&1, 0) == version)) do
      {_, _, opts} -> Keyword.get(opts, :hooks, spec.hooks)
      _ -> spec.hooks
    end
  end

  def hooks(pack, version) when is_atom(pack), do: hooks(pack.__datumo_pack__(), version)

  @doc """
  The capabilities `version` of a pack requires, as `{module, opts}`
  (`opts` may hold `contract:`): its `requires:`. `[]` when it lists none.
  """
  def requires(%Spec{} = spec, version) do
    spec
    |> version_opts(version)
    |> Keyword.get(:requires, [])
    |> Enum.map(fn
      {module, opts} when is_atom(module) and is_list(opts) -> {module, opts}
      module when is_atom(module) -> {module, []}
    end)
  end

  def requires(pack, version) when is_atom(pack), do: requires(pack.__datumo_pack__(), version)

  @doc """
  The variables `version` of a pack needs in the server's `.env` (`env:`),
  each `{name, kind}`; the deploy recipe prefixes the app's name.
  """
  def env(%Spec{} = spec, version), do: spec |> version_opts(version) |> Keyword.get(:env, [])
  def env(pack, version) when is_atom(pack), do: env(pack.__datumo_pack__(), version)

  defp version_opts(%Spec{versions: versions}, version) do
    case Enum.find(versions, &(elem(&1, 0) == version)) do
      {_, _, opts} -> opts
      _ -> []
    end
  end

  @doc "The model versions a pack provides, in order."
  def versions(pack) do
    spec = if is_atom(pack), do: pack.__datumo_pack__(), else: pack
    spec.versions |> Enum.map(&elem(&1, 0)) |> Enum.sort()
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

  defp hook_problems([], nil), do: []

  defp hook_problems([_ | _], nil),
    do: ["`hooks:` names the module with its hooks (mix datumo.pack.install writes it)"]

  defp hook_problems(specs, module) do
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
  Makes `model`'s packs known to `hook/3`, `settings/1` and `model/1`: a
  module with `use Datumo.Model` (`Datumo.App` calls it when it starts), or
  the model as data (`Datumo.Model.Test` and `mix datumo.check` call it to
  run the packs' scenarios).
  """
  def register(model) when is_atom(model), do: register(model.__datumo_model__(), model)
  def register(%Model{} = model), do: register(model, nil)

  defp register(%Model{} = model, module) do
    for %Use{} = use <- model.packs do
      entry = %{use: use, model: model, module: module}
      key = {__MODULE__, use.module}

      if :persistent_term.get(key, nil) != entry, do: :persistent_term.put(key, entry)
    end

    :ok
  end

  @doc "The app's settings for `pack` (its `pack` line, with the defaults)."
  def settings(pack), do: registered!(pack).use.settings

  @doc "Calls the app's hook `name` of `pack` with `args`."
  def hook(pack, name, args) when is_list(args),
    do: apply(registered!(pack).use.hooks, name, args)

  @doc """
  The app's model, as data, that brought `pack` in: what a pack reads of
  the app (its purposes, its personal fields), never its slices.
  """
  def model(pack), do: registered!(pack).model

  @doc """
  The app's model module (`use Datumo.Model`) that brought `pack` in; `nil`
  when only the data was registered (scenarios).
  """
  def app_model(pack), do: registered!(pack).module

  @doc """
  The actor as the app's identity audits it (`audit/1`, the map kept in an
  event's metadata): `%{"system" => true}` for an automation, `%{}` when
  the identity doesn't say. What a pack's command records of who sent it.
  """
  def audit(_pack, :system), do: %{"system" => true}

  def audit(pack, actor) do
    with module when module != nil <- app_model(pack),
         identity when identity != nil <- module.__datumo_identity__(),
         true <- Datumo.Exported.exported?(identity, :audit, 1) do
      identity.audit(actor)
    else
      _ -> %{}
    end
  end

  @doc false
  # The pack's own checks of the app's model (`problems/2` in the pack
  # module, optional), for `mix datumo.check`.
  def problems(%Model{} = model) do
    for %Use{module: pack, retired: nil} = use <- model.packs,
        Code.ensure_loaded?(pack),
        function_exported?(pack, :problems, 2),
        message <- pack.problems(model, use),
        do: "pack #{use.name}: #{message}"
  end

  defp registered!(pack) do
    :persistent_term.get({__MODULE__, pack}, nil) ||
      raise ArgumentError,
            "#{inspect(pack)} isn't in a registered app model (Datumo.App registers it)"
  end
end
