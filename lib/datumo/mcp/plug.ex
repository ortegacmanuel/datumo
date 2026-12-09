if Code.ensure_loaded?(Plug) do
  defmodule Datumo.MCP.Plug do
    @moduledoc """
    `Datumo.MCP` over HTTP: the MCP Streamable HTTP transport, stateless and
    without streams. A client POSTs one JSON-RPC message and gets its answer
    as JSON; a notification gets 202. There are no sessions and no
    server-sent events (GET answers 405), which the protocol allows.

    In a Phoenix app, forward a path to it:

        forward "/mcp", Datumo.MCP.Plug, model: Library.Model

    Without Phoenix, Bandit serves it:

        {Datumo.MCP.Plug, model: Library.Model, port: 4002}

    ## Who is calling

    As in `Datumo.Web`: the identity module's `identify(conn)` says who, or
    `nil`; never `:system`. Without an actor a client sees and calls only the
    `:public` tools. With `require_actor: true`, a request without one gets
    401 and `WWW-Authenticate: Bearer`, as a client expects when it must
    send a token.

    ## Request limit

    `rate_limit: [per_minute: 120, anonymous_per_minute: 30]`, as in
    `Datumo.Web` (see `Datumo.RateLimit`). Over it, HTTP 429 with
    `Retry-After` and a JSON-RPC error (-32002, "rate limited"). A request
    without a token counts against its address before it gets its 401.

    ## Origin

    A request that sends an `Origin` header must come from the server's own
    host or from one in `origins:` (a list of origins, e.g.
    `["https://app.example.com"]`); any other gets 403. This keeps a web page
    on another site from reaching a server on the user's machine (DNS
    rebinding). Clients that aren't browsers send no `Origin`.
    """

    @behaviour Plug

    import Plug.Conn

    @parsers Plug.Parsers.init(parsers: [:json], pass: ["*/*"], json_decoder: Jason)

    def child_spec(opts) do
      {port, opts} = Keyword.pop(opts, :port, 4002)

      %{
        id: {__MODULE__, Keyword.fetch!(opts, :model)},
        start: {Bandit, :start_link, [[plug: {__MODULE__, opts}, port: port]]}
      }
    end

    @impl true
    def init(opts) do
      model = Keyword.fetch!(opts, :model)
      Code.ensure_loaded!(model)

      %{
        model: model,
        identity: model.__datumo_identity__(),
        require_actor: Keyword.get(opts, :require_actor, false),
        origins: Keyword.get(opts, :origins, []),
        rate_limit: Datumo.RateLimit.options(Keyword.get(opts, :rate_limit))
      }
    end

    @impl true
    def call(conn, opts) do
      cond do
        not origin_allowed?(conn, opts) ->
          json(conn, 403, Datumo.MCP.error(nil, -32600, "origin not allowed"))

        conn.method != "POST" ->
          conn |> put_resp_header("allow", "POST") |> send_resp(405, "") |> halt()

        not version_supported?(conn) ->
          json(conn, 400, Datumo.MCP.error(nil, -32600, "unsupported MCP-Protocol-Version"))

        true ->
          post(conn, opts)
      end
    end

    defp post(conn, opts) do
      actor = actor(conn, opts)
      caller = Datumo.RateLimit.caller(conn, actor, opts.identity)

      with :ok <- limit(conn, opts, caller) do
        authorized(conn, opts, actor)
      end
    end

    # Counted before the 401, so a caller trying tokens is limited by address.
    defp limit(conn, opts, caller) do
      case Datumo.RateLimit.hit(opts.rate_limit, caller) do
        :ok ->
          :ok

        {:error, retry_after} ->
          conn
          |> put_resp_header("retry-after", Integer.to_string(retry_after))
          |> json(429, Datumo.MCP.error(nil, -32002, "rate limited"))
      end
    end

    defp authorized(conn, opts, actor) do
      if actor == nil and opts.require_actor do
        conn
        |> put_resp_header("www-authenticate", "Bearer")
        |> json(401, Datumo.MCP.error(nil, -32001, "unauthorized"))
      else
        case parse(conn) do
          {:ok, conn, message} ->
            case Datumo.MCP.handle(opts.model, message, actor) do
              {:reply, response} -> json(conn, 200, response)
              :noreply -> conn |> send_resp(202, "") |> halt()
            end

          {:error, conn} ->
            json(conn, 400, Datumo.MCP.error(nil, -32700, "parse error"))
        end
      end
    end

    defp parse(conn) do
      conn = Plug.Parsers.call(conn, @parsers)

      case conn.body_params do
        %{"_json" => message} -> {:ok, conn, message}
        %Plug.Conn.Unfetched{} -> {:error, conn}
        message when message == %{} -> {:error, conn}
        message -> {:ok, conn, message}
      end
    rescue
      Plug.Parsers.ParseError -> {:error, conn}
    end

    defp origin_allowed?(conn, opts) do
      case get_req_header(conn, "origin") do
        [] ->
          true

        [origin | _] ->
          origin in opts.origins or URI.parse(origin).host == conn.host
      end
    end

    defp version_supported?(conn) do
      case get_req_header(conn, "mcp-protocol-version") do
        [] -> true
        [version | _] -> version in Datumo.MCP.protocol_versions()
      end
    end

    defp actor(conn, %{identity: identity}) do
      actor =
        if identity && Datumo.Exported.exported?(identity, :identify, 1),
          do: identity.identify(conn),
          else: nil

      if actor == :system, do: raise(ArgumentError, "a request can't be :system"), else: actor
    end

    defp json(conn, status, body) do
      conn
      |> put_resp_content_type("application/json")
      |> send_resp(status, Jason.encode!(body))
      |> halt()
    end
  end
end
