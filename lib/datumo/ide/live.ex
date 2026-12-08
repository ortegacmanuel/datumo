defmodule Datumo.IDE.Live do
  @moduledoc false
  # The IDE's line to a running app: `mix datumo.ide --node app@host`. The
  # IDE's own node connects to the app's and calls `Datumo.Inspector` there
  # with `:erpc`, which only reads. Without `--node` the Live lens says how
  # to attach.

  @key {__MODULE__, :target}
  @timeout 10_000

  @doc """
  Connects this node to `target` (`"app@host"`, or `"app"` for this host)
  and checks that the app's Datumo has the inspector. Starts distribution
  for this node first if it isn't on (as `datumo_ide_…`, short or long
  names as the target's). `{:ok, node} | {:error, message}`.
  """
  def attach(target, model, cookie \\ nil) do
    target = full_name(target)

    with :ok <- distribute(target),
         :ok <- cookie(target, cookie),
         :ok <- connect(target),
         :ok <- check(target, model) do
      :persistent_term.put(@key, {target, model})
      {:ok, target}
    end
  end

  @doc "The attached node, or nil."
  def target do
    case :persistent_term.get(@key, nil) do
      {node, _model} -> node
      nil -> nil
    end
  end

  @doc "What the Live lens shows: the app's snapshot, or why there is none."
  def snapshot do
    case :persistent_term.get(@key, nil) do
      nil ->
        %{"attached" => false}

      {node, model} ->
        case call(node, :snapshot, [model]) do
          {:ok, snap} ->
            Map.put(snap, "attached", true)

          {:error, message} ->
            %{"attached" => true, "node" => to_string(node), "error" => message}
        end
    end
  end

  @doc "The last events of `type` on the attached node."
  def events(type) when is_binary(type) do
    case :persistent_term.get(@key, nil) do
      nil ->
        %{"error" => "not attached"}

      {node, model} ->
        case call(node, :events, [model, type, 20]) do
          {:ok, {:error, :unknown_type}} -> %{"error" => "the model names no event #{type}"}
          {:ok, events} -> %{"type" => type, "events" => events}
          {:error, message} -> %{"error" => message}
        end
    end
  end

  @doc "Reads the view `name` with `raw` arguments on the attached node."
  def view(name, raw) when is_binary(name) and is_binary(raw) do
    case :persistent_term.get(@key, nil) do
      nil ->
        %{"error" => "not attached"}

      {node, model} ->
        case call(node, :view, [model, name, raw]) do
          {:ok, {:error, message}} -> %{"error" => message}
          {:ok, view} -> view
          {:error, "undefined function" <> _} -> %{"error" => older(node)}
          {:error, message} -> %{"error" => message}
        end
    end
  end

  defp older(node), do: "#{node}'s Datumo is older than 0.7.22: it can't read views"

  @doc false
  def detach, do: :persistent_term.erase(@key)

  defp call(node, fun, args) do
    {:ok, :erpc.call(node, Datumo.Inspector, fun, args, @timeout)}
  rescue
    e in ErlangError -> {:error, reason(e.original)}
  catch
    :exit, reason -> {:error, reason(reason)}
  end

  defp reason({:erpc, :noconnection}), do: "the node is down or unreachable"
  defp reason({:erpc, :timeout}), do: "the node didn't answer in #{div(@timeout, 1000)}s"
  defp reason({:exception, :undef, _stack}), do: "undefined function"
  defp reason({:exception, e, _stack}) when is_exception(e), do: Exception.message(e)
  defp reason(other), do: inspect(other)

  defp full_name(target) do
    target = to_string(target)

    if String.contains?(target, "@") do
      String.to_atom(target)
    else
      {:ok, host} = :inet.gethostname()
      String.to_atom("#{target}@#{host}")
    end
  end

  defp distribute(target) do
    if Node.alive?() do
      :ok
    else
      [_, host] = target |> Atom.to_string() |> String.split("@", parts: 2)
      long? = String.contains?(host, ".")
      me = "datumo_ide_#{System.unique_integer([:positive])}"
      name = if long?, do: String.to_atom("#{me}@#{host_for(host)}"), else: String.to_atom(me)

      case Node.start(name, if(long?, do: :longnames, else: :shortnames)) do
        {:ok, _} ->
          :ok

        {:error, reason} ->
          {:error,
           "couldn't start distribution here (#{inspect(reason)}): is epmd running? " <>
             "It is when the app runs with --sname or --name"}
      end
    end
  end

  # A long name on loopback when the app is on loopback; else this host's.
  defp host_for(host) when host in ["127.0.0.1", "localhost"], do: host
  defp host_for(_host), do: :net_adm.localhost() |> to_string()

  defp cookie(_target, nil), do: :ok

  defp cookie(target, cookie) do
    true = Node.set_cookie(target, String.to_atom(cookie))
    :ok
  end

  defp connect(target) do
    if Node.connect(target) == true,
      do: :ok,
      else:
        {:error,
         "couldn't connect to #{target}: is it running (with --sname/--name), " <>
           "and is the cookie the same (--cookie)?"}
  end

  defp check(target, model) do
    case call(target, :version, []) do
      {:ok, 1} ->
        case :erpc.call(target, Code, :ensure_loaded?, [model], @timeout) do
          true -> :ok
          false -> {:error, "#{target} has no #{inspect(model)}: is it the app?"}
        end

      {:ok, other} ->
        {:error,
         "#{target}'s Datumo speaks inspector version #{inspect(other)}; this IDE speaks 1"}

      {:error, _} ->
        {:error, "#{target} has no Datumo.Inspector: its Datumo is older than 0.7.21"}
    end
  end
end
