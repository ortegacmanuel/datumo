defmodule Datumo.RateLimit do
  @moduledoc """
  A request limit for `Datumo.Web` and `Datumo.MCP.Plug`: so many requests a
  minute per caller, then 429 with `Retry-After` until the minute ends.

      forward "/api", Datumo.Web, model: MyApp.Model,
        rate_limit: [per_minute: 120, anonymous_per_minute: 30]

  A caller with an actor is counted by who it is (the identity module's
  `audit/1` when it has one, else the actor), wherever it calls from. A
  caller without one is counted by `conn.remote_ip`. Behind a proxy that is
  the proxy's address unless the app sets the real one, so every anonymous
  caller then shares one count: a ceiling for all anonymous traffic
  together, not a limit per visitor. Limit each address at the proxy too.

  `Datumo.App` starts it; an app that serves the model without
  `Datumo.App` adds `Datumo.RateLimit` to its supervision tree. The counts
  live in memory on this node (ETS) and are lost on restart: a limit is
  not a fact of the domain.

  Without `rate_limit:`, nothing is counted.
  """

  use GenServer

  @table __MODULE__
  @window 60_000

  @doc false
  def start_link(_opts \\ []) do
    case GenServer.start_link(__MODULE__, nil, name: __MODULE__) do
      {:error, {:already_started, _pid}} -> :ignore
      other -> other
    end
  end

  @doc false
  def child_spec(opts),
    do: %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}}

  @doc """
  The plug option, checked: `nil` (no limit), or a map with
  `:per_minute` and `:anonymous_per_minute` (each `nil` for no limit; the
  anonymous one defaults to `:per_minute`).
  """
  def options(nil), do: nil

  def options(opts) when is_list(opts) do
    per_minute = Keyword.get(opts, :per_minute)
    anonymous = Keyword.get(opts, :anonymous_per_minute, per_minute)

    for {key, n} <- [per_minute: per_minute, anonymous_per_minute: anonymous],
        n != nil and not (is_integer(n) and n > 0) do
      raise ArgumentError,
            "rate_limit: #{key} must be a positive integer or nil, got #{inspect(n)}"
    end

    %{per_minute: per_minute, anonymous_per_minute: anonymous}
  end

  @doc """
  Counts one request from `caller` (`{:actor, term}` or `{:ip, address}`)
  against `limits`. `:ok`, or `{:error, retry_after_seconds}` when the
  caller has used its minute.
  """
  def hit(nil, _caller), do: :ok

  def hit(limits, {kind, _} = caller) do
    case if(kind == :actor, do: limits.per_minute, else: limits.anonymous_per_minute) do
      nil -> :ok
      limit -> count(caller, limit)
    end
  end

  @doc "Who is calling, as the limit counts it."
  def caller(_conn, actor, identity) when actor != nil do
    if identity && Datumo.Exported.exported?(identity, :audit, 1),
      do: {:actor, identity.audit(actor)},
      else: {:actor, actor}
  end

  def caller(conn, nil, _identity), do: {:ip, conn.remote_ip}

  defp count(caller, limit) do
    now = System.system_time(:millisecond)
    window = div(now, @window)
    key = {caller, window}

    n =
      try do
        :ets.update_counter(@table, key, 1, {key, 0})
      rescue
        ArgumentError ->
          raise "Datumo.RateLimit isn't running: Datumo.App starts it, " <>
                  "or add Datumo.RateLimit to the app's supervision tree"
      end

    if n <= limit,
      do: :ok,
      else: {:error, div((window + 1) * @window - now + 999, 1000)}
  end

  @impl true
  def init(nil) do
    :ets.new(@table, [:set, :public, :named_table, write_concurrency: true])
    schedule()
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, state) do
    current = div(System.system_time(:millisecond), @window)
    :ets.select_delete(@table, [{{{:_, :"$1"}, :_}, [{:<, :"$1", current}], [true]}])
    schedule()
    {:noreply, state}
  end

  defp schedule, do: Process.send_after(self(), :sweep, @window)
end
