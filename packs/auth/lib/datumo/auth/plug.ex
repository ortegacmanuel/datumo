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
    """
    @behaviour Plug

    import Plug.Conn

    alias Datumo.Auth.{Identity, Session, Throttle, Token}

    @impl true
    def init(opts), do: opts

    @impl true
    def call(conn, opts) do
      model = Keyword.get(opts, :model) || Datumo.Pack.app_model(Datumo.Auth)
      conn = fetch_cookies(conn)
      cookie = cookie()

      case conn.cookies[cookie] do
        nil ->
          conn

        token ->
          case model.read("datumo.auth/Session", %{token: token}, :system) do
            %{valid: true, account_id: id, renewable: renewable} ->
              conn
              |> renew(model, token, renewable)
              |> assign(:datumo_auth, Identity.actor(model, id, nil))

            _ ->
              delete_resp_cookie(conn, cookie, cookie_opts(conn))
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
        {:ok, _events} -> put_cookie(conn, new)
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
         |> put_cookie(token)
         |> assign(:datumo_auth, Identity.actor(model, started.account_id, nil))}
      end
    end

    @doc "Signs out: ends the cookie's session and clears the cookie."
    def sign_out(conn, opts \\ []) do
      model = Keyword.get(opts, :model) || Datumo.Pack.app_model(Datumo.Auth)
      conn = fetch_cookies(conn)
      cookie = cookie()

      if token = conn.cookies[cookie],
        do: model.execute("datumo.auth/End session", %{token: token}, :system)

      conn
      |> delete_resp_cookie(cookie, cookie_opts(conn))
      |> assign(:datumo_auth, nil)
    end

    defp throttled(:ok), do: :ok
    defp throttled({:error, seconds}), do: {:error, {:throttled, seconds}}

    defp put_cookie(conn, token) do
      days = Session.rule().session_days

      put_resp_cookie(
        conn,
        cookie(),
        token,
        cookie_opts(conn) ++ [max_age: days * 24 * 3600]
      )
    end

    defp cookie_opts(conn),
      do: [http_only: true, same_site: "Lax", secure: conn.scheme == :https]

    defp cookie, do: Datumo.Pack.settings(Datumo.Auth).cookie
  end
end
