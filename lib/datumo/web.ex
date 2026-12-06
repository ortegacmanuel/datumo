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
        `Model.execute/3`.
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

    ## Responses

    | | |
    |---|---|
    | 200 | `{"events": [{"type", "data"}]}`, or the view |
    | 401 | no actor, and the slice isn't public |
    | 403 | the actor may not call the slice |
    | 404 | no slice with that slug, or not of that kind; or a view that reads `nil` (missing, or not the actor's) |
    | 409 | the decider said no: `{"error": "<reason>"}` |
    | 422 | the params don't make a command: `{"errors": {"<field>": ["…"]}}` |
    | 503 | the store can't be reached |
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
      Code.ensure_loaded!(model)
      slices = for {_chapter, slice} <- Datumo.Model.slices(model.__datumo_model__()), do: slice

      by_slug =
        Enum.reduce(slices, %{}, fn slice, acc ->
          slug = slug(slice.name)

          if Map.has_key?(acc, slug),
            do: raise(ArgumentError, "two slices share the slug #{inspect(slug)}")

          Map.put(acc, slug, slice)
        end)

      %{
        model: model,
        identity: model.__datumo_identity__(),
        slices: by_slug,
        openapi: Keyword.get(opts, :openapi, []),
        docs: Keyword.get(opts, :docs, false)
      }
    end

    @impl true
    def call(conn, opts) do
      conn = Plug.Parsers.call(conn, @parsers)

      case {conn.method, conn.path_info} do
        {"GET", []} -> json(conn, 200, index(opts))
        {"GET", ["openapi.json"]} -> json(conn, 200, openapi(conn, opts))
        {"GET", ["docs"]} when opts.docs -> docs(conn, opts)
        {"POST", ["commands", slug]} -> command(conn, opts, slug)
        {"GET", ["views", slug]} -> view(conn, opts, slug)
        _ -> json(conn, 404, %{error: "not_found"})
      end
    end

    @doc "A slice's slug: its title in lower case, ASCII, words joined by `-`."
    def slug(title) do
      title
      |> String.normalize(:nfd)
      |> String.replace(~r/\p{Mn}/u, "")
      |> String.downcase()
      |> String.replace(~r/['’]/u, "")
      |> String.replace(~r/[^a-z0-9]+/, "-")
      |> String.trim("-")
    end

    defp command(conn, opts, slug) do
      with {:ok, slice} <- slice(opts, slug, :state_change) do
        actor = actor(conn, opts)
        params = Map.drop(conn.body_params, ["_json"])

        case opts.model.execute(slice.name, params, actor) do
          {:ok, events} -> json(conn, 200, %{events: Enum.map(events, &event/1)})
          {:error, %Ecto.Changeset{} = cs} -> json(conn, 422, %{errors: errors(cs)})
          {:error, reason} -> error(conn, reason, actor)
        end
      else
        :error -> json(conn, 404, %{error: "unknown_slice"})
      end
    end

    defp view(conn, opts, slug) do
      with {:ok, slice} <- slice(opts, slug, :state_view) do
        actor = actor(conn, opts)
        conn = fetch_query_params(conn)

        case opts.model.read(slice.name, args(slice, conn.query_params), actor) do
          {:error, reason} when reason in [:forbidden, :unknown_slice, :store_unavailable] ->
            error(conn, reason, actor)

          nil ->
            json(conn, 404, %{error: "not_found"})

          view ->
            json(conn, 200, view)
        end
      else
        :error -> json(conn, 404, %{error: "unknown_slice"})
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

    defp slice(opts, slug, type) do
      case opts.slices[slug] do
        %Slice{type: ^type, access: access} = slice when not is_nil(access) -> {:ok, slice}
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

    defp args(%Slice{read_model: %{module: read_model}}, params) do
      Code.ensure_loaded!(read_model)

      cond do
        Datumo.Exported.exported?(read_model, :args, 1) -> read_model.args(params)
        params == %{} -> nil
        true -> params
      end
    end

    defp error(conn, :forbidden, nil), do: json(conn, 401, %{error: "unauthorized"})
    defp error(conn, :forbidden, _actor), do: json(conn, 403, %{error: "forbidden"})
    defp error(conn, :unknown_slice, _), do: json(conn, 404, %{error: "unknown_slice"})
    defp error(conn, :store_unavailable, _), do: json(conn, 503, %{error: "store_unavailable"})
    defp error(conn, reason, _), do: json(conn, 409, %{error: reason})

    defp index(opts) do
      slices = opts.slices |> Enum.filter(fn {_, s} -> s.access end) |> Enum.sort()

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

    defp event(event) do
      %{type: type, data: data} = Datumo.Event.to_event(event)
      %{type: type, data: data}
    end

    defp errors(changeset) do
      Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
        Enum.reduce(opts, message, fn {key, value}, acc ->
          String.replace(acc, "%{#{key}}", to_string(value))
        end)
      end)
    end

    defp json(conn, status, body) do
      conn
      |> put_resp_content_type("application/json")
      |> send_resp(status, Jason.encode!(body))
      |> halt()
    end
  end
end
