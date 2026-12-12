defmodule Datumo.Auth.EndToEndTest do
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn

  alias Datumo.Auth.{Identity, Token}
  alias Datumo.Auth.Plug, as: AuthPlug

  @secret String.duplicate("s", 32)
  @password "correct horse battery staple"

  setup do
    {:ok, inner} = Datumo.Store.Memory.start_link()
    :persistent_term.put({Host, :store}, inner)

    start_supervised!(
      {Datumo.App,
       model: Host.Model,
       store: inner,
       personal: [vault: {Datumo.Vault.Memory, []}, secret: @secret]}
    )

    {:ok, inner: inner}
  end

  defp register(email, password \\ @password, actor \\ :system),
    do:
      Host.Model.execute(
        "datumo.auth/Register account",
        %{email: email, password: password},
        actor
      )

  defp admin do
    {:ok, [%{account_id: id}]} = register("root@example.com")

    {:ok, _} =
      Host.Model.execute("datumo.auth/Grant role", %{account_id: id, role: "admin"}, :system)

    Identity.actor(Host.Model, id, nil)
  end

  defp sign_in(email, password),
    do: AuthPlug.sign_in(conn(:post, "/sign-in"), email, password)

  defp cookie(conn), do: conn.resp_cookies["datumo_session"].value

  test "an admin registers an account; the email and the hash never reach the events", %{
    inner: inner
  } do
    admin = admin()
    assert admin.roles == ["admin"]

    {:ok, [account]} = register("ana@example.com", @password, admin)
    assert "$argon2id$" <> _ = account.password_hash

    [record] =
      Datumo.Store.read(inner, Datumo.Query.tags(["datumo.auth.account:#{account.account_id}"]))
      |> Enum.filter(&(&1["event_type"] == "datumo.auth.AccountRegistered"))

    assert %{"$personal" => _} = record["event_data"]["email"]
    assert %{"$personal" => _} = record["event_data"]["password_hash"]
    refute inspect(record) =~ "ana@example.com"

    # Someone who isn't an admin may not (the app's access); the same email is taken.
    member = Identity.actor(Host.Model, account.account_id, nil)
    assert {:error, :forbidden} = register("bea@example.com", @password, member)
    assert {:error, :email_taken} = register(" ANA@example.com ", @password, admin)
  end

  test "a new password is long enough and not a common one" do
    assert {:error, %{errors: [password: {_, [validation: :password_too_short]}]}} =
             register("ana@example.com", "short one")

    assert {:error, %{errors: [password: {_, [validation: :password_too_common]}]}} =
             register("ana@example.com", "passwordpassword123")

    assert {:error, %{errors: [password: {_, [validation: :password_too_common]}]}} =
             register("ana@example.com", "ana is the best of them all")

    assert {:error, %{errors: [email: _]}} = register("not an email")
  end

  test "sign in, the cookie's session is the actor, sign out" do
    {:ok, [%{account_id: id}]} = register("ana@example.com")

    assert {:error, :invalid_credentials} =
             sign_in("ana@example.com", "correct horse battery stable")

    assert {:error, :invalid_credentials} = sign_in("nadie@example.com", @password)

    {:ok, conn} = sign_in(" Ana@Example.com", @password)
    token = cookie(conn)
    assert %{http_only: true, same_site: "Lax"} = conn.resp_cookies["datumo_session"]
    assert conn.assigns.datumo_auth == %{account_id: id, roles: [], key_id: nil}

    # The next request: the plug finds the session in the cookie.
    conn = conn(:get, "/") |> put_req_cookie("datumo_session", token) |> AuthPlug.call([])
    assert %{account_id: ^id} = conn.assigns.datumo_auth
    assert %{account_id: ^id} = Identity.identify(conn)
    assert Identity.allowed?(conn.assigns.datumo_auth, :signed_in)
    refute Identity.allowed?(conn.assigns.datumo_auth, :admin)

    # Signing out ends it: the cookie is no one's, and the plug drops it.
    conn(:post, "/sign-out") |> put_req_cookie("datumo_session", token) |> AuthPlug.sign_out()
    assert Identity.from_session(token, Host.Model) == nil

    conn = conn(:get, "/") |> put_req_cookie("datumo_session", token) |> AuthPlug.call([])
    assert conn.assigns[:datumo_auth] == nil
    assert conn.resp_cookies["datumo_session"].max_age == 0
  end

  test "too many attempts for an email are refused before any password is compared" do
    {:ok, _} = register("ana@example.com")

    for _ <- 1..10,
        do:
          assert({:error, :invalid_credentials} = sign_in("ana@example.com", "wrong wrong wrong"))

    assert {:error, %{errors: [email: {_, [validation: :throttled, seconds: _]}]}} =
             sign_in("ana@example.com", @password)

    # Another email from the same address isn't: an office shares one.
    {:ok, _} = register("bea@example.com")
    assert {:ok, _} = sign_in("bea@example.com", @password)
  end

  test "an API key acts as its account, can't issue keys, and stops when revoked" do
    {:ok, [%{account_id: id}]} = register("ana@example.com")
    ana = Identity.actor(Host.Model, id, nil)
    token = Token.new()

    {:ok, [%{key_id: key_id}]} =
      Host.Model.execute("datumo.auth/Issue API key", %{name: "ERP", token: token}, ana)

    bearer = conn(:get, "/api") |> put_req_header("authorization", "Bearer " <> token)
    assert %{account_id: ^id, key_id: ^key_id} = key_actor = Identity.identify(bearer)

    assert {:error, :key_cannot_issue_keys} =
             Host.Model.execute(
               "datumo.auth/Issue API key",
               %{name: "x", token: Token.new()},
               key_actor
             )

    assert [%{key_id: ^key_id, name: "ERP", revoked_at: nil}] =
             Host.Model.read("datumo.auth/API keys", %{}, ana)

    {:ok, _} = Host.Model.execute("datumo.auth/Revoke API key", %{key_id: key_id}, ana)
    assert Identity.identify(bearer) == nil
  end

  test "an imported bcrypt account signs in, and its hash becomes Argon2id", %{inner: inner} do
    hash = Bcrypt.hash_pwd_salt(@password)

    {:ok, _} =
      Host.Model.execute(
        "datumo.auth/Import account",
        %{
          account_id: "u-17",
          email: "ana@example.com",
          password_hash: hash,
          registered_at: "2026-03-01T09:00:00Z",
          imported_from: "namu.UsuarioRegistrado"
        },
        :system
      )

    {:ok, _} = sign_in("ana@example.com", @password)

    assert [%{"event_type" => "datumo.auth.PasswordRehashed"}] =
             Datumo.Store.read(inner, Datumo.Query.types(["datumo.auth.PasswordRehashed"]))

    # Once: the next sign-in finds Argon2id.
    {:ok, _} = sign_in("ana@example.com", @password)
    assert [_] = Datumo.Store.read(inner, Datumo.Query.types(["datumo.auth.PasswordRehashed"]))
  end

  test "an erased account no longer signs in, and its email is free again" do
    {:ok, [%{account_id: id}]} = register("ana@example.com")
    :ok = Datumo.Store.Personal.erase(Host.Model, id, :account)

    assert {:error, :invalid_credentials} = sign_in("ana@example.com", @password)
    assert {:ok, [%{account_id: other}]} = register("ana@example.com")
    assert other != id
  end
end
