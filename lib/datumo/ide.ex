if Code.ensure_loaded?(Plug) do
  defmodule Datumo.IDE do
    @moduledoc """
    The model, seen and verified, in the browser: `mix datumo.ide`.

    It's a tool to **view, verify and inspect** the model; it never edits
    it. The model stays in code, the one source of truth. The page is the
    model's (`Datumo.Model.Diagram.html/2`) with the code checked against it
    on top (`Datumo.Verify`): each slice green, red or grey, each scenario
    passing or failing with why, the architecture rules, and the slices
    without scenarios.

    Since 0.7.96 the canvas tells the story: each line shows its values
    (`field: value`) with its markers as badges; a view step shows its
    record or its rows (at most 5, then "+k more"); a repeat is a column of
    its own, lighter, with its own lines; each view step has an arrow from
    each event it reads (from a chapter before, a portal; from later in
    the chapter, a red arrow). Each step's story runs as the verification
    does: when it fails the step is red and what the code computed shows
    beside what the line says. A card (click) lists each line's values,
    types, markers and origin, a derived module's source, a view step's
    rows and args, and why its story fails. The verify panel lists the
    failing steps and each warning rule's pending slices, linked to them.

    Since 0.7.98 a view step marks what changed since the view last showed
    with the same args: `+` a new row, `~` a changed one (or a changed
    field of a record), "− k gone" the rows it no longer shows. When the
    app lands on the story (`config :my_app, Datumo.Loop, landing: :story`,
    `Datumo.Loop.story?/1`), a dotted arrow goes from each state change to
    the result frame it lands on.

    It serves only the machine it runs on: it listens on `127.0.0.1`, answers
    only requests addressed to `localhost`/`127.0.0.1` (against DNS
    rebinding), and only with the token `mix datumo.ide` prints (the first
    visit puts it in a cookie). It doesn't start the app: the scenarios run
    in memory, as `mix test` runs them.

    While it's open, the page asks every couple of seconds whether anything
    changed; asking recompiles the project (only what changed), and when the
    model or the verification differ the page reloads. A compile error shows
    on the page until it's fixed.

    Routes, behind the token: `/` the page, `/model.json` the model
    (`Datumo.Model.to_map/1`), `/verify.json` the verification
    (`Datumo.Verify.to_map/1`), `/stamp` what the page polls, `/live.json`
    and `/live/events.json?type=` what the Live lens reads from the app node,
    `/live/view.json?name=&args=` a view the Inspect lens reads there
    (`Datumo.Inspector`, with `mix datumo.ide --node`).
    """

    @behaviour Plug

    import Plug.Conn

    @cookie "datumo_ide"

    @impl true
    def init(opts), do: Keyword.fetch!(opts, :token)

    @impl true
    def call(conn, token) do
      conn = conn |> fetch_query_params() |> fetch_cookies()

      cond do
        conn.host not in ["127.0.0.1", "localhost"] ->
          send_text(conn, 403, "Datumo IDE serves only localhost")

        given?(conn.query_params["token"], token) ->
          conn
          |> put_resp_cookie(@cookie, token, http_only: true, same_site: "Strict")
          |> put_resp_header("location", "/")
          |> send_resp(303, "")

        given?(conn.cookies[@cookie], token) ->
          route(conn)

        true ->
          send_text(conn, 401, "Open the URL `mix datumo.ide` printed: it carries the token.")
      end
    end

    defp given?(value, token) when is_binary(value), do: Plug.Crypto.secure_compare(value, token)
    defp given?(_, _), do: false

    defp route(%{method: "GET", path_info: []} = conn) do
      %{html: html} = Datumo.IDE.State.current()

      conn
      |> put_resp_content_type("text/html")
      |> put_resp_header("cache-control", "no-store")
      |> send_resp(200, html)
    end

    defp route(%{method: "GET", path_info: ["stamp"]} = conn),
      do: send_text(conn, 200, Datumo.IDE.State.current().stamp)

    defp route(%{method: "GET", path_info: ["model.json"]} = conn),
      do: send_json(conn, Datumo.Model.to_map(Datumo.IDE.State.current().model))

    defp route(%{method: "GET", path_info: ["verify.json"]} = conn) do
      case Datumo.IDE.State.current().report do
        nil -> send_json(conn, %{"error" => "the project doesn't compile"})
        report -> send_json(conn, Datumo.Verify.to_map(report))
      end
    end

    defp route(%{method: "GET", path_info: ["live.json"]} = conn),
      do: send_json(conn, Datumo.IDE.Live.snapshot())

    defp route(%{method: "GET", path_info: ["live", "events.json"]} = conn) do
      case conn.query_params["type"] do
        type when is_binary(type) -> send_json(conn, Datumo.IDE.Live.events(type))
        _ -> send_text(conn, 400, "type= is missing")
      end
    end

    defp route(%{method: "GET", path_info: ["live", "view.json"]} = conn) do
      case conn.query_params do
        %{"name" => name} = q when is_binary(name) ->
          send_json(conn, Datumo.IDE.Live.view(name, q["args"] || ""))

        _ ->
          send_text(conn, 400, "name= is missing")
      end
    end

    defp route(%{method: "GET", path_info: ["assets", file]} = conn)
         when file in ["ide.js", "ide.css"] do
      type = if String.ends_with?(file, ".js"), do: "text/javascript", else: "text/css"

      conn
      |> put_resp_content_type(type)
      |> put_resp_header("cache-control", "no-store")
      |> send_resp(200, File.read!(Path.join(Application.app_dir(:datumo, "priv/ide"), file)))
    end

    defp route(conn), do: send_text(conn, 404, "not found")

    defp send_text(conn, status, text) do
      conn
      |> put_resp_content_type("text/plain")
      |> put_resp_header("cache-control", "no-store")
      |> send_resp(status, text)
    end

    defp send_json(conn, data) do
      conn
      |> put_resp_content_type("application/json")
      |> put_resp_header("cache-control", "no-store")
      |> send_resp(200, Jason.encode!(data))
    end
  end
end
