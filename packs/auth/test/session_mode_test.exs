defmodule Datumo.Auth.SessionModeTest do
  # `session:` on the pack line: the token lives in the Plug session, where a
  # LiveView's `on_mount` can read it, instead of its own cookie.
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn

  alias Datumo.Auth.Identity
  alias Datumo.Auth.Plug, as: AuthPlug

  @secret String.duplicate("s", 32)
  @password "correct horse battery staple"
  @key "auth_token"

  setup do
    {:ok, inner} = Datumo.Store.Memory.start_link()
    :persistent_term.put({Host, :store}, inner)

    start_supervised!(
      {Datumo.App,
       model: Host.Model,
       store: inner,
       personal: [vault: {Datumo.Vault.Memory, []}, secret: @secret]}
    )

    # The host's pack line, with `session:` set (Datumo.App registered it).
    key = {Datumo.Pack, Datumo.Auth}
    entry = :persistent_term.get(key)
    settings = Map.put(entry.use.settings, :session, @key)
    :persistent_term.put(key, put_in(entry.use.settings, settings))
    on_exit(fn -> :persistent_term.put(key, entry) end)

    {:ok, [%{account_id: id}]} =
      Host.Model.execute(
        "datumo.auth/Register account",
        %{email: "ana@example.com", password: @password},
        :system
      )

    {:ok, account_id: id, inner: inner}
  end

  defp request(session \\ %{}), do: conn(:get, "/") |> init_test_session(session)

  test "signing in keeps the token in the session, not in a cookie", %{account_id: id} do
    {:ok, conn} =
      AuthPlug.sign_in(request(%{"anonymous" => "kept"}), "ana@example.com", @password)

    token = get_session(conn, @key)
    assert is_binary(token)
    assert conn.resp_cookies == %{}
    assert conn.assigns.datumo_auth.account_id == id
    # The rest of the session stays; its id is renewed.
    assert get_session(conn, "anonymous") == "kept"
    assert conn.private[:plug_session_info] == :renew

    # The next request, and a LiveView's on_mount, find the actor by it.
    conn = request(%{@key => token}) |> AuthPlug.call([])
    assert conn.assigns.datumo_auth.account_id == id
    assert %{account_id: ^id} = Identity.from_session(token)
    assert Identity.from_session(nil) == nil
  end

  test "a session due for renewal gets a new token in the session", %{
    account_id: id,
    inner: inner
  } do
    # A session started 8 days ago: renewable (after 7), still valid (30).
    token = Datumo.Auth.Token.new()
    started = DateTime.utc_now() |> DateTime.add(-8 * 86_400) |> DateTime.to_iso8601()

    event =
      Datumo.Event.to_event(%Datumo.Auth.Events.SessionStarted{
        account_id: id,
        fingerprint: Datumo.Auth.Token.fingerprint(token),
        started_at: started
      })

    {:ok, _} = Datumo.Store.append(inner, [event], {Datumo.Query.types(["none"]), 0})

    conn = request(%{@key => token}) |> AuthPlug.call([])
    assert conn.assigns.datumo_auth.account_id == id

    renewed = get_session(conn, @key)
    assert is_binary(renewed) and renewed != token
    assert conn.resp_cookies == %{}
    assert Identity.from_session(renewed).account_id == id
  end

  test "signing out ends the session and drops the token", %{account_id: _id} do
    {:ok, conn} = AuthPlug.sign_in(request(), "ana@example.com", @password)
    token = get_session(conn, @key)

    conn = request(%{@key => token, "anonymous" => "kept"}) |> AuthPlug.sign_out()
    assert get_session(conn, @key) == nil
    assert get_session(conn, "anonymous") == "kept"
    assert conn.assigns.datumo_auth == nil

    # The token is no one's now: the plug drops it.
    conn = request(%{@key => token}) |> AuthPlug.call([])
    refute conn.assigns[:datumo_auth]
    assert get_session(conn, @key) == nil
  end
end
