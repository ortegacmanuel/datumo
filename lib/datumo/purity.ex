defmodule Datumo.Purity do
  @moduledoc """
  What a function calls that a pure one wouldn't: the clock, a random value,
  a file, the network, another process, the store.

  It reads the compiled code, so an alias, an import or a macro hides
  nothing, and follows the calls into the app's own modules. A library is
  judged by name, not followed: each call is known to be pure, known not to
  be, or `:unknown`. An unknown one is reported too, so a new library can't
  slip in unseen.

  `Datumo.Rules.PureSlices` runs it over an app's deciders and views.

  ## What it doesn't see

    * a value computed when the module compiles (`@today Date.utc_today()`);
    * settings a pure-looking function reads (the time-zone database of
      `DateTime.shift_zone/2`, `Decimal`'s context);
    * what a protocol's implementation does (`String.Chars` for a struct).

  So a clean result says that nothing impure is called, not that the
  function is proved pure.
  """

  @type reason ::
          :clock
          | :random
          | :files
          | :network
          | :process
          | :config
          | :output
          | :store
          | :capability
          | :recorded_time
          | :dynamic
          | :unknown

  @type finding :: %{
          reason: reason(),
          call: mfa() | nil,
          path: [mfa()],
          line: non_neg_integer()
        }

  # Every function of these is pure, but for the ones `impure/1` names.
  @pure [
    Access,
    Base,
    Bitwise,
    Calendar,
    Calendar.ISO,
    Collectable,
    Date,
    Date.Range,
    DateTime,
    Decimal,
    Duration,
    Enum,
    Enumerable,
    Exception,
    Float,
    Function,
    Inspect,
    Inspect.Algebra,
    Integer,
    JSON,
    Jason,
    Kernel,
    Keyword,
    List,
    Macro,
    Map,
    MapSet,
    NaiveDateTime,
    Path,
    Range,
    Regex,
    Stream,
    String,
    String.Chars,
    Time,
    Tuple,
    URI,
    Version,
    Datumo.Event,
    Datumo.Query,
    :array,
    :base64,
    :binary,
    :calendar,
    :elixir_erl_pass,
    :elixir_utils,
    :gb_sets,
    :gb_trees,
    :io_lib,
    :lists,
    :maps,
    :math,
    :orddict,
    :ordsets,
    :proplists,
    :queue,
    :re,
    :sets,
    :string,
    :unicode
  ]

  # Pure functions of modules that aren't.
  @pure_functions [
    {IO, :iodata_to_binary},
    {IO, :iodata_length},
    {IO, :chardata_to_string},
    {:crypto, :hash},
    {:crypto, :mac},
    {:crypto, :hash_equals},
    {Ecto.UUID, :cast},
    {Ecto.UUID, :cast!},
    {Ecto.UUID, :dump},
    {Ecto.UUID, :dump!},
    {Ecto.UUID, :load},
    {Ecto.UUID, :load!},
    {Datumo.StateView, :model_query},
    {Code, :ensure_loaded},
    {Code, :ensure_loaded!},
    {Code, :ensure_loaded?}
  ]

  # Erlang's own functions beyond guards and operators.
  @pure_bifs ~w(append_element atom_to_binary atom_to_list binary_part
    binary_to_atom binary_to_existing_atom binary_to_float binary_to_integer
    binary_to_list binary_to_term bitstring_to_list convert_time_unit crc32
    delete_element error exit float_to_binary float_to_list fun_info
    function_exported insert_element integer_to_binary integer_to_list
    iolist_size iolist_to_binary iolist_to_iovec list_to_atom list_to_binary
    list_to_bitstring list_to_existing_atom list_to_float list_to_integer
    list_to_tuple make_fun make_tuple max md5 min phash2 raise setelement
    split_binary term_to_binary throw tuple_to_list)a

  @doc """
  What `roots` (`{module, function, arity}`) and everything they reach call
  that isn't pure, each once with the shortest path to it.

    * `own:` which modules are followed, a function of the module.
    * `trusted:` modules or `{module, function}` taken as pure, unfollowed.

  Returns `{findings, used}`: `used` are the `trusted:` entries some call met.
  A root its module doesn't define is skipped.
  """
  def check(roots, opts) do
    own = Keyword.fetch!(opts, :own)
    trusted = MapSet.new(Keyword.get(opts, :trusted, []))

    search(
      Enum.map(roots, &{&1, [&1]}),
      %{own: own, trusted: trusted, graphs: %{}, seen: MapSet.new(roots), found: [], used: []}
    )
  end

  # Breadth first, so the first path to a call is the shortest.
  defp search([], acc), do: {Enum.reverse(acc.found), Enum.uniq(acc.used)}

  defp search(level, acc) do
    {next, acc} =
      Enum.reduce(level, {[], acc}, fn {{module, _, _} = mfa, path}, {next, acc} ->
        {graph, acc} = graph(module, acc)

        case graph do
          :unreadable -> {next, found(acc, :unknown, mfa, path, 0)}
          %{} -> Enum.reduce(Map.get(graph, mfa, []), {next, acc}, &visit(&1, path, &2))
        end
      end)

    search(Enum.reverse(next), acc)
  end

  defp visit({reason, line}, path, {next, acc}) when is_atom(reason),
    do: {next, found(acc, reason, nil, path, line)}

  defp visit({{module, function, _} = call, line}, path, {next, acc}) do
    trust = Enum.find([module, {module, function}], &(&1 in acc.trusted))

    cond do
      trust != nil ->
        {next, %{acc | used: [trust | acc.used]}}

      call in acc.seen ->
        {next, acc}

      true ->
        acc = %{acc | seen: MapSet.put(acc.seen, call)}

        cond do
          acc.own.(module) and not capability?(module) -> {[{call, path ++ [call]} | next], acc}
          reason = judge(call) -> {next, found(acc, reason, call, path, line)}
          true -> {next, acc}
        end
    end
  end

  defp found(acc, reason, call, path, line),
    do: %{acc | found: [%{reason: reason, call: call, path: path, line: line} | acc.found]}

  ## What a call outside the app is: `nil` when it's pure

  defp judge({:erlang, function, arity}), do: bif(function, arity)

  # What `raise` builds: an exception, from its fields or its message.
  defp judge({_module, :exception, 1}), do: nil

  defp judge({module, function, arity}) do
    cond do
      {module, function} in @pure_functions -> nil
      reason = impure({module, function, arity}) -> reason
      module in @pure -> nil
      capability?(module) -> :capability
      true -> :unknown
    end
  end

  defp capability?(module), do: Datumo.Capability.capability?(module)

  defp impure({DateTime, f, _}) when f in [:utc_now, :now, :now!], do: :clock
  defp impure({NaiveDateTime, f, _}) when f in [:utc_now, :local_now], do: :clock
  defp impure({Date, :utc_today, _}), do: :clock
  defp impure({Time, :utc_now, _}), do: :clock

  defp impure({:calendar, f, _}) when f in [:local_time, :universal_time], do: :clock
  defp impure({System, f, _}) when f in [:unique_integer], do: :random

  defp impure({m, f, _})
       when m in [System, :os] and
              f in [:monotonic_time, :system_time, :os_time, :time_offset, :timestamp],
       do: :clock

  defp impure({m, _, _}) when m in [System, :os], do: :config
  defp impure({Enum, f, _}) when f in [:random, :shuffle, :take_random], do: :random
  defp impure({m, _, _}) when m in [:rand, :random, :crypto, Ecto.UUID], do: :random
  defp impure({Stream, f, _}) when f in [:interval, :timer], do: :process
  defp impure({Calendar, :put_time_zone_database, _}), do: :config

  defp impure({Path, f, a}) when {f, a} in [absname: 1, expand: 1, relative_to_cwd: 1],
    do: :files

  defp impure({Path, :wildcard, _}), do: :files

  defp impure({m, _, _}) when m in [File, File.Stream, :file, :filelib, :prim_file], do: :files
  defp impure({m, _, _}) when m in [IO, :io, Logger, :logger], do: :output
  defp impure({m, _, _}) when m in [Application, :application], do: :config

  defp impure({m, _, _})
       when m in [Req, Finch, HTTPoison, Tesla, Mint.HTTP, :httpc, :gen_tcp, :gen_udp, :ssl],
       do: :network

  defp impure({m, _, _})
       when m in [
              Agent,
              DynamicSupervisor,
              GenServer,
              Node,
              Phoenix.PubSub,
              Port,
              Process,
              Registry,
              Supervisor,
              Task,
              Task.Supervisor,
              :ets,
              :gen_server,
              :global,
              :persistent_term,
              :rpc,
              :timer
            ],
       do: :process

  defp impure({m, _, _})
       when m in [
              Datumo.Decide,
              Datumo.Entry,
              Datumo.Ledger,
              Datumo.Reader,
              Datumo.Store,
              Datumo.Vault,
              Fact
            ],
       do: :store

  defp impure({Datumo.StateView, :read, _}), do: :store
  defp impure(_), do: nil

  defp bif(f, _)
       when f in [
              :now,
              :timestamp,
              :date,
              :time,
              :localtime,
              :universaltime,
              :monotonic_time,
              :system_time,
              :time_offset
            ],
       do: :clock

  defp bif(f, _) when f in [:make_ref, :unique_integer], do: :random
  # `receive` has no function: `walk/3` names it so.
  defp bif(:receive, _), do: :process
  # `apply/3`: whatever it's given.
  defp bif(:apply, _), do: :dynamic

  defp bif(f, a) do
    cond do
      f in [:self, :node, :nodes] -> :process
      f in @pure_bifs or :erl_internal.guard_bif(f, a) -> nil
      :erl_internal.arith_op(f, a) or :erl_internal.bool_op(f, a) -> nil
      :erl_internal.comp_op(f, a) or :erl_internal.list_op(f, a) -> nil
      true -> :process
    end
  end

  ## What a module's functions call: `%{mfa => [{mfa | :dynamic | …, line}]}`

  defp graph(module, %{graphs: graphs} = acc) do
    case graphs do
      %{^module => graph} ->
        {graph, acc}

      _ ->
        graph = read(module)
        {graph, put_in(acc.graphs[module], graph)}
    end
  end

  defp read(module) do
    with {^module, beam, _path} <- :code.get_object_code(module),
         {:ok, {_, [debug_info: {:debug_info_v1, backend, data}]}} <-
           :beam_lib.chunks(beam, [:debug_info]),
         {:ok, forms} <- backend.debug_info(:erlang_v1, module, data, []) do
      for {:function, _, name, arity, clauses} <- forms, into: %{} do
        {{module, name, arity}, clauses |> walk(module, []) |> Enum.reverse() |> Enum.uniq()}
      end
    else
      _ -> :unreadable
    end
  end

  defp walk({:call, l, {:remote, _, {:atom, _, m}, {:atom, _, f}}, args}, module, acc),
    do: walk(args, module, [{{m, f, length(args)}, line(l)} | acc])

  defp walk({:call, l, {:remote, _, m, f}, args}, module, acc),
    do: walk([m, f | args], module, [{:dynamic, line(l)} | acc])

  defp walk({:call, l, {:atom, _, f}, args}, module, acc),
    do: walk(args, module, [{{module, f, length(args)}, line(l)} | acc])

  defp walk({:fun, l, {:function, f, a}}, module, acc) when is_atom(f),
    do: [{{module, f, a}, line(l)} | acc]

  defp walk({:fun, l, {:function, {:atom, _, m}, {:atom, _, f}, {:integer, _, a}}}, _, acc),
    do: [{{m, f, a}, line(l)} | acc]

  defp walk({:fun, l, {:function, _, _, _}}, _, acc), do: [{:dynamic, line(l)} | acc]

  defp walk({:receive, l, clauses}, module, acc),
    do: walk(clauses, module, [{{:erlang, :receive, 0}, line(l)} | acc])

  defp walk({:receive, l, clauses, timeout, body}, module, acc),
    do: walk([clauses, timeout, body], module, [{{:erlang, :receive, 0}, line(l)} | acc])

  # When an event was written and who caused it are the record's, not the
  # fact's: a decision or a view that needs them has them in the event.
  defp walk({:string, l, ~c"event_metadata"}, _, acc), do: [{:recorded_time, line(l)} | acc]

  defp walk(tuple, module, acc) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> walk(module, acc)

  defp walk([head | tail], module, acc), do: walk(tail, module, walk(head, module, acc))
  defp walk(_, _, acc), do: acc

  defp line(l) when is_integer(l), do: l
  defp line({l, _column}), do: l
  defp line(l) when is_list(l), do: l |> Keyword.get(:location, 0) |> line()
  defp line(_), do: 0
end
