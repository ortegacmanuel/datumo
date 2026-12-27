if Code.ensure_loaded?(Plug) do
  defmodule Datumo.Web do
    @moduledoc """
    The model over HTTP, as JSON: a Plug that calls the model's entry point
    (`Datumo.Entry`), so a request is checked exactly as a screen is.

    In a Phoenix app, forward a path to it:

        forward "/api", Datumo.Web, model: Library.Model

    Without Phoenix, Bandit serves it (`plug` and `bandit` are optional
    dependencies of Datumo; add them to the app):

        {Datumo.Web, model: Library.Model, port: 4001}

    ## Routes

      * `GET /` — the model's slices that can be called: each command with
        its fields (without the ones the server fills) and each view, with its
        `access`.
      * `POST /commands/<slug>` — a JSON body of params →
        `Model.execute/3`. Its answer: the events written, where the person
        goes next (`next`) and, with `Datumo.Available` on, what they can
        do now (`available`; `Datumo.Transport.loop/5`).
      * `GET /openapi.json` — the OpenAPI 3.1 description of these routes
        (`Datumo.Web.OpenAPI`). Its options go in `openapi:`, e.g.
        `openapi: [version: "1", security_schemes: %{"bearer" => %{"type" =>
        "http", "scheme" => "bearer"}}]`.
      * `GET /docs` — only with `docs: true`: a page (Scalar) to read the
        OpenAPI and send requests to the running system, through these same
        routes and checks. It loads Scalar from jsDelivr, pinned and checked
        with its SRI hash; requests go straight to this API (no Scalar proxy,
        telemetry, cloud buttons or AI agent). Meant for development: turn it on where you want it
        (`docs: Mix.env() == :dev`, or from config).
      * `GET /views/<slug>?…` — query params → `Model.read/3`. The read model
        turns them into its args with `args/1` when it has one; otherwise its
        args are the params (string keys), or `nil` when there are none.

    A slug is the slice's title in lower case, accents and apostrophes
    dropped, words joined by `-`: "Member's loans" → `members-loans`.

    ## Who is calling

    The model's identity module says, from the request:
    `identify(conn)` returns the actor, or `nil` (see `Datumo.Identity`).
    Without `identify/1` every request is anonymous and reaches only the
    `:public` slices. A request is never `:system`.

    ## Request limit

    `rate_limit: [per_minute: 120, anonymous_per_minute: 30]` caps the
    requests a caller makes in a minute: an actor by who it is, a caller
    without one by its address. Over it, 429 and `Retry-After`. See
    `Datumo.RateLimit` (and what it says about proxies). Without the option
    there is no limit.

    ## Responses

    | | |
    |---|---|
    | 200 | `{"events": [{"type", "data"}]}`, or the view |
    | 401 | no actor, and the slice isn't public |
    | 403 | the actor may not call the slice |
    | 404 | no slice with that slug, or not of that kind; or a view that reads `nil` (missing, or not the actor's) |
    | 409 | the decider said no: `{"error": "<reason>", "message": "<words>"}` |
    | 422 | the params don't make a command: `{"errors": {"<field>": ["…"]}}` |
    | 429 | over the request limit (`rate_limit:`, see `Datumo.RateLimit`): `{"error": "rate_limited"}`, with `Retry-After` |
    | 503 | the store can't be reached |

    An error the entry point or the decider gives also carries its
    `"message"`: the words the model's vocabulary says for it
    (`Datumo.Vocabulary.message/3`), so a client shows what a screen would.
    """

    @behaviour Plug

    import Plug.Conn

    alias Datumo.Model.Slice

    @parsers Plug.Parsers.init(parsers: [:json], pass: ["*/*"], json_decoder: Jason)

    def child_spec(opts) do
      {port, opts} = Keyword.pop(opts, :port, 4001)

      %{
        id: {__MODULE__, Keyword.fetch!(opts, :model)},
        start: {Bandit, :start_link, [[plug: {__MODULE__, opts}, port: port]]}
      }
    end

    @impl true
    def init(opts) do
      model = Keyword.fetch!(opts, :model)
      by_slug = Datumo.Transport.slices(model)

      %{
        model: model,
        identity: model.__datumo_identity__(),
        slices: by_slug,
        ordered: Datumo.Transport.ordered(model),
        retired: Datumo.Transport.retired_slugs(model),
        openapi: Keyword.get(opts, :openapi, []),
        docs: Keyword.get(opts, :docs, false),
        rate_limit: Datumo.RateLimit.options(Keyword.get(opts, :rate_limit))
      }
    end

    @impl true
    def call(conn, opts) do
      conn = Plug.Parsers.call(conn, @parsers)
      actor = actor(conn, opts)
      caller = Datumo.RateLimit.caller(conn, actor, opts.identity)

      case Datumo.RateLimit.hit(opts.rate_limit, caller) do
        :ok ->
          route(conn, opts, actor)

        {:error, retry_after} ->
          conn
          |> put_resp_header("retry-after", Integer.to_string(retry_after))
          |> json(429, %{error: "rate_limited"})
      end
    end

    defp route(conn, opts, actor) do
      case {conn.method, conn.path_info} do
        {"GET", []} -> json(conn, 200, index(opts))
        {"GET", ["openapi.json"]} -> json(conn, 200, openapi(conn, opts))
        {"GET", ["docs"]} when opts.docs -> docs(conn, opts)
        {"POST", ["commands", slug]} -> command(conn, opts, slug, actor)
        {"GET", ["views", slug]} -> view(conn, opts, slug, actor)
        _ -> json(conn, 404, %{error: "not_found"})
      end
    end

    @doc "A slice's slug: its title in lower case, ASCII, words joined by `-`."
    defdelegate slug(title), to: Datumo.Transport

    defp command(conn, opts, slug, actor) do
      with {:ok, slice} <- slice(opts, slug, :state_change) do
        conn = deprecation(conn, slice)
        params = Map.drop(conn.body_params, ["_json"])

        case opts.model.execute(slice.name, params, actor) do
          {:ok, events} ->
            json(
              conn,
              200,
              Map.put(
                Datumo.Transport.loop(opts.model, slice, params, events, actor),
                "events",
                Enum.map(events, &Datumo.Transport.event/1)
              )
            )

          {:error, %Ecto.Changeset{} = cs} ->
            json(conn, 422, %{errors: Datumo.Vocabulary.errors(opts.model, slice, cs)})

          {:error, reason} ->
            error(conn, reason, actor, words(opts, slice, reason))
        end
      else
        :error -> missing(conn, opts, slug)
      end
    end

    defp words(opts, slice, reason), do: Datumo.Vocabulary.message(opts.model, slice, reason)

    defp view(conn, opts, slug, actor) do
      with {:ok, slice} <- slice(opts, slug, :state_view) do
        conn = conn |> deprecation(slice) |> fetch_query_params()

        case opts.model.read(
               slice.name,
               Datumo.Transport.view_args(slice, conn.query_params),
               actor
             ) do
          {:error, reason}
          when reason in [:forbidden, :unknown_slice, :retired_slice, :store_unavailable] ->
            error(conn, reason, actor, words(opts, slice, reason))

          nil ->
            json(conn, 404, %{error: "not_found"})

          view ->
            json(conn, 200, view)
        end
      else
        :error -> missing(conn, opts, slug)
      end
    end

    defp openapi(conn, opts) do
      server = "/" <> Enum.join(conn.script_name, "/")
      Datumo.Web.OpenAPI.spec(opts.model, Keyword.put_new(opts.openapi, :server, server))
    end

    # Scalar, pinned and checked (SRI): the page loads it from jsDelivr.
    @scalar_version "1.87.0"
    @scalar_src "https://cdn.jsdelivr.net/npm/@scalar/api-reference@#{@scalar_version}/dist/browser/standalone.js"
    @scalar_sri "sha384-+sgZYb2eSTs2GLw3iFI0qYbCoogQntMNTpDj7r+JdL53zyrzVGjlh2zhF9SPmc7M"

    defp docs(conn, opts) do
      title = opts.model.__datumo_model__().name |> Plug.HTML.html_escape()
      spec = "/" <> Enum.join(conn.script_name ++ ["openapi.json"], "/")

      # Requests go straight from the page to this API: no proxy, no telemetry,
      # none of Scalar's cloud buttons, AI agent or MCP, so a token typed in the
      # page reaches only this server.
      config =
        Jason.encode!(%{
          url: spec,
          proxyUrl: "",
          telemetry: false,
          showDeveloperTools: "never",
          agent: %{disabled: true},
          mcp: %{disabled: true}
        })

      html = """
      <!DOCTYPE html>
      <html lang="en">
      <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>#{title} · API</title>
      </head>
      <body>
        <div id="app"></div>
        <script src="#{@scalar_src}" integrity="#{@scalar_sri}" crossorigin="anonymous"></script>
        <script>Scalar.createApiReference("#app", #{config})</script>
      </body>
      </html>
      """

      conn
      |> put_resp_content_type("text/html")
      |> send_resp(200, html)
      |> halt()
    end

    # A retired slice is gone, not unknown: 410, naming nothing in its place.
    defp missing(conn, opts, slug) do
      if MapSet.member?(opts.retired, slug),
        do: json(conn, 410, %{error: "retired_slice"}),
        else: json(conn, 404, %{error: "unknown_slice"})
    end

    defp deprecation(conn, slice) do
      Enum.reduce(Datumo.Model.Lifecycle.headers(slice), conn, fn {k, v}, conn ->
        put_resp_header(conn, k, v)
      end)
    end

    defp slice(opts, slug, type) do
      case opts.slices[slug] do
        %Slice{type: ^type} = slice -> {:ok, slice}
        _ -> :error
      end
    end

    defp actor(conn, %{identity: identity}) do
      actor =
        if identity && Datumo.Exported.exported?(identity, :identify, 1),
          do: identity.identify(conn),
          else: nil

      if actor == :system, do: raise(ArgumentError, "a request can't be :system"), else: actor
    end

    defp error(conn, reason, actor, message) do
      {status, error} = status(reason, actor)
      json(conn, status, %{error: error, message: message})
    end

    defp status(:forbidden, nil), do: {401, "unauthorized"}
    defp status(:forbidden, _actor), do: {403, "forbidden"}
    defp status(:unknown_slice, _), do: {404, "unknown_slice"}
    defp status(:retired_slice, _), do: {410, "retired_slice"}
    defp status(:store_unavailable, _), do: {503, "store_unavailable"}
    defp status(reason, _), do: {409, reason}

    defp index(opts) do
      # In the model's order (since 0.7.103).
      slices = opts.ordered

      commands =
        for {slug, %Slice{type: :state_change} = s} <- slices do
          %{slug: slug, name: s.name, access: s.access, fields: fields(s.command.module)}
        end

      views =
        for {slug, %Slice{type: :state_view} = s} <- slices,
            do: %{slug: slug, name: s.name, access: s.access}

      %{model: opts.model.__datumo_model__().name, commands: commands, views: views}
    end

    defp fields(module) do
      Code.ensure_loaded!(module)

      generated =
        if Datumo.Exported.exported?(module, :__datumo_generated__, 0),
          do: module.__datumo_generated__(),
          else: []

      for field <- module.__schema__(:fields),
          field not in generated,
          field != :id,
          into: %{},
          do: {field, inspect(module.__schema__(:type, field))}
    end

    defp json(conn, status, body) do
      conn
      |> put_resp_content_type("application/json")
      |> send_resp(status, Jason.encode!(body))
      |> halt()
    end
  end
end
