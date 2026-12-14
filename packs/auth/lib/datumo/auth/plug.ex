if Code.ensure_loaded?(Plug.Conn) do
  defmodule Datumo.Auth.Plug do
    @moduledoc """
    The session cookie, on every request: finds its session ("Session"),
    assigns the actor (`conn.assigns.datumo_auth`, what
    `Datumo.Auth.Identity.identify/1` returns), renews the token when it's
    due ("Renew session", a new cookie), and drops a cookie whose session
    is over.

        plug :fetch_cookies
        plug Datumo.Auth.Plug

    `sign_in/3` and `sign_out/1` are for the app's sign-in screen: they
    send the pack's commands and set or clear the cookie. The cookie
    (`cookie:` on the pack line, `"datumo_session"`) is `HttpOnly`,
    `SameSite=Lax`, `Secure` over HTTPS, and lives as long as a session.
    `model:` names the app's model when there's more than one.

    **Phoenix LiveView** (since 0.1.1): a LiveView's socket gets the Plug
    session, never the app's other cookies. Set `session:` on the pack line
    (`session: "auth_token"`) and the token lives under that key in the Plug
    session instead of its own cookie: put this plug after
    `:fetch_session`, and read the actor in an `on_mount` with
    `Datumo.Auth.Identity.from_session(session["auth_token"])`. The session
    cookie then sets how long the browser keeps it (its `max_age`); the
    session's own rule still decides whether it's valid. Signing in and out
    renew the session's id; whatever else the session holds stays.
    """
    @behaviour Plug

    import Plug.Conn

    alias Datumo.Auth.{Identity, Session, Throttle, Token}

    @impl true
    def init(opts), do: opts

    @impl true
    def call(conn, opts) do
      model = Keyword.get(opts, :model) || Datumo.Pack.app_model(Datumo.Auth)
      conn = fetch(conn)

      case token(conn) do
        nil ->
          conn

        token ->
          case model.read("datumo.auth/Session", %{token: token}, :system) do
            %{valid: true, renewable: renewable} = session ->
              case Identity.session_actor(model, session) do
                nil ->
                  drop_token(conn)

                actor ->
                  conn
                  |> renew(model, token, renewable)
                  |> assign(:datumo_auth, actor)
              end

            _ ->
              drop_token(conn)
          end
      end
    end

    # Another request may have renewed it first: the old token still works
    # for its grace, and the next request carries the new cookie.
    defp renew(conn, _model, _token, false), do: conn

    defp renew(conn, model, token, true) do
      new = Token.new()

      case model.execute(
             "datumo.auth/Renew session",
             %{previous_token: token, token: new},
             :system
           ) do
        {:ok, _events} -> put_token(conn, new)
        _ -> conn
      end
    end

    @doc """
    Signs in with an email and a password: `{:ok, conn}` with the cookie set
    and the actor assigned, or `{:error, reason}` (`:invalid_credentials`,
    `{:throttled, seconds}`, a changeset). Attempts from the request's IP
    address are counted too (`Datumo.Auth.Throttle`).
    """
    def sign_in(conn, email, password, opts \\ []) do
      model = Keyword.get(opts, :model) || Datumo.Pack.app_model(Datumo.Auth)
      token = Token.new()

      with :ok <- throttled(Throttle.ip(conn.remote_ip)),
           {:ok, [started | _]} <-
             model.execute(
               "datumo.auth/Start session",
               %{email: email, password: password, token: token},
               :system
             ) do
        {:ok,
         conn
         |> fetch()
         |> renew_id()
         |> put_token(token)
         |> assign(:datumo_auth, Identity.actor(model, started.account_id, nil))}
      end
    end

    @doc "Signs out: ends the request's session and clears its token."
    def sign_out(conn, opts \\ []) do
      model = Keyword.get(opts, :model) || Datumo.Pack.app_model(Datumo.Auth)
      conn = fetch(conn)

      if token = token(conn),
        do: model.execute("datumo.auth/End session", %{token: token}, :system)

      conn
      |> drop_token()
      |> renew_id()
      |> assign(:datumo_auth, nil)
    end

    @doc """
    Signs out everywhere (model version 2): every session of the caller's
    account ends, and this request's device goes on with a new one (a new
    token in the cookie). `{:ok, conn}` or `{:error, reason}`.
    """
    def sign_out_everywhere(conn, opts \\ []) do
      model = Keyword.get(opts, :model) || Datumo.Pack.app_model(Datumo.Auth)
      conn = fetch(conn)
      actor = conn.assigns[:datumo_auth]
      token = Token.new()

      with {:ok, _} <-
             model.execute("datumo.auth/Revoke sessions", %{token: token}, actor) do
        {:ok, conn |> renew_id() |> put_token(token)}
      end
    end

    @doc """
    Changes the caller's password (model version 2), with their current
    password, or within 20 minutes of signing in on this device: the other
    sessions end, this device goes on with a new one. `{:ok, conn}`, or
    `{:error, :reauthenticate}` (ask for the current password), or another
    error.
    """
    def change_password(conn, current_password, new_password, opts \\ []) do
      model = Keyword.get(opts, :model) || Datumo.Pack.app_model(Datumo.Auth)
      conn = fetch(conn)
      token = Token.new()

      params = %{
        current_password: current_password,
        session_token: token(conn),
        password: new_password,
        token: token,
        locale: opts[:locale]
      }

      with {:ok, _} <-
             model.execute("datumo.auth/Change password", params, conn.assigns[:datumo_auth]) do
        {:ok, conn |> renew_id() |> put_token(token)}
      end
    end

    defp throttled(:ok), do: :ok
    defp throttled({:error, seconds}), do: {:error, {:throttled, seconds}}

    # Where the token lives: the Plug session under `session:`, or its own
    # cookie (`cookie:`).
    defp fetch(conn), do: if(session_key(), do: conn, else: fetch_cookies(conn))

    defp token(conn) do
      case session_key() do
        nil -> conn.cookies[cookie()]
        key -> get_session(conn, key)
      end
    end

    defp put_token(conn, token) do
      case session_key() do
        nil ->
          days = Session.rule().session_days

          put_resp_cookie(
            conn,
            cookie(),
            token,
            cookie_opts(conn) ++ [max_age: days * 24 * 3600]
          )

        key ->
          put_session(conn, key, token)
      end
    end

    defp drop_token(conn) do
      case session_key() do
        nil -> delete_resp_cookie(conn, cookie(), cookie_opts(conn))
        key -> delete_session(conn, key)
      end
    end

    # Against session fixation: a new session id when who's signed in changes.
    defp renew_id(conn),
      do: if(session_key(), do: configure_session(conn, renew: true), else: conn)

    defp session_key do
      case Datumo.Pack.settings(Datumo.Auth).session do
        key when is_binary(key) and key != "" -> key
        _ -> nil
      end
    end

    defp cookie_opts(conn),
      do: [http_only: true, same_site: "Lax", secure: conn.scheme == :https]

    defp cookie, do: Datumo.Pack.settings(Datumo.Auth).cookie
  end
end
