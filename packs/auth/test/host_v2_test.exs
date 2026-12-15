defmodule Datumo.Auth.HostV2ModelTest do
  # Version 2's scenarios, run in an app that brings it in.
  use Datumo.Model.Test, model: HostV2.Model
end

defmodule Datumo.Auth.V2Test do
  use ExUnit.Case, async: false
  import Plug.Test

  alias Datumo.Auth.{Identity, Token}
  alias Datumo.Auth.Plug, as: AuthPlug

  @secret String.duplicate("s", 32)
  @password "correct horse battery staple"
  @other "another long passphrase here"

  setup do
    {:ok, inner} = Datumo.Store.Memory.start_link()
    :persistent_term.put({HostV2, :store}, inner)

    start_supervised!(
      {Datumo.App,
       model: HostV2.Model,
       store: inner,
       start?: false,
       personal: [vault: {Datumo.Vault.Memory, []}, secret: @secret]}
    )

    {:ok, inner: inner, store: {Datumo.Store.Personal, HostV2.Model}}
  end

  defp exec(slice, params, actor \\ :system),
    do: HostV2.Model.execute("datumo.auth/" <> slice, params, actor)

  defp automation(name),
    do: Enum.find(Datumo.App.automations(HostV2.Model), &(&1.name == "datumo.auth/" <> name))

  defp mails(store), do: Datumo.Mail.Test.run(automation("Send account email"), store)

  defp sign_in(email, password),
    do: AuthPlug.sign_in(conn(:post, "/sign-in"), email, password)

  defp cookie(conn), do: conn.resp_cookies["datumo_session"].value

  defp request(token),
    do: conn(:get, "/") |> put_req_cookie("datumo_session", token) |> AuthPlug.call([])

  defp admin do
    {:ok, [%{account_id: id}]} =
      exec("Register account", %{email: "root@example.com", password: @password})

    {:ok, _} = exec("Grant role", %{account_id: id, role: "admin"})
    Identity.actor(HostV2.Model, id, nil)
  end

  test "invite, the mail with its link, accept, sign in", %{store: store} do
    admin = admin()

    {:ok, [sent]} =
      exec("Invite account", %{email: "ana@example.com", roles: ["admin"], locale: "es"}, admin)

    assert sent.roles == ["admin"]
    refute inspect(sent.fingerprint) =~ "ana@"

    # A pending account can't sign in, and its email is taken.
    assert {:error, :invalid_credentials} = sign_in("ana@example.com", @password)

    assert {:error, :email_taken} =
             exec("Register account", %{email: "ana@example.com", password: @password})

    {[_], [email]} = mails(store)
    assert email.to == [{"", "ana@example.com"}]
    assert email.subject == "[host] invitation"
    token = Datumo.Mail.Test.token(email, "/invitation/")

    # Sent once: the next pass has nothing owed.
    assert {[], []} = mails(store)

    assert {:error, %{errors: [password: _]}} =
             exec("Accept invitation", %{token: token, password: "short"})

    assert {:error, :invalid_link} =
             exec("Accept invitation", %{token: Token.new(), password: @password})

    {:ok, [_accepted, %{role: "admin"}]} =
      exec("Accept invitation", %{token: token, password: @password})

    assert {:error, :already_accepted} =
             exec("Accept invitation", %{token: token, password: @password})

    {:ok, conn} = sign_in("ana@example.com", @password)
    assert conn.assigns.datumo_auth.roles == ["admin"]
  end

  test "someone who may not grant roles invites without them; who may not invite, can't" do
    admin = admin()
    {:ok, [ana]} = exec("Register account", %{email: "ana@example.com", password: @password})
    member = Identity.actor(HostV2.Model, ana.account_id, nil)

    # `invite: :admin` (the default): a member may not invite.
    assert {:error, %{errors: [email: {"may not be invited by this caller", _}]}} =
             exec("Invite account", %{email: "bea@example.com", roles: ["admin"]}, member)

    assert {:ok, [%{roles: ["admin"]}]} =
             exec("Invite account", %{email: "bea@example.com", roles: ["admin"]}, admin)

    assert {:error, :account_exists} =
             exec("Invite account", %{email: "ana@example.com"}, admin)
  end

  test "a reset: the mail, the link, the new password, every old session refused", %{
    store: store
  } do
    {:ok, _} = exec("Register account", %{email: "ana@example.com", password: @password})
    {:ok, before} = sign_in("ana@example.com", @password)
    old = cookie(before)
    assert request(old).assigns.datumo_auth

    # An unknown email gets the same answer, and no mail.
    assert {:ok, [%{reason: "no_account"}]} =
             exec("Request password reset", %{email: "nadie@example.com"})

    assert {:ok, [%{__struct__: Datumo.Auth.Events.PasswordResetRequested}]} =
             exec("Request password reset", %{email: "ana@example.com", locale: "es"})

    # Again right away: declined, the same answer.
    assert {:ok, [%{reason: "too_soon"}]} =
             exec("Request password reset", %{email: "ana@example.com"})

    {[_], [email]} = mails(store)
    assert email.subject == "[host] password_reset"
    token = Datumo.Mail.Test.token(email, "/reset/")

    assert {:ok, [_reset, %{reason: "password_reset"}]} =
             exec("Reset password", %{token: token, password: @other})

    assert {:error, :invalid_link} = exec("Reset password", %{token: token, password: @other})

    # The old session is over; the old password too; the new one works.
    refute request(old).assigns[:datumo_auth]
    assert {:error, :invalid_credentials} = sign_in("ana@example.com", @password)
    assert {:ok, _} = sign_in("ana@example.com", @other)

    # The notice that it was reset.
    {[_], [notice]} = mails(store)
    assert notice.subject == "[host] password_reset_done"
  end

  test "change password: with a recent sign-in, or the current password; this device goes on",
       %{store: store} do
    {:ok, _} = exec("Register account", %{email: "ana@example.com", password: @password})
    {:ok, here} = sign_in("ana@example.com", @password)
    {:ok, there} = sign_in("ana@example.com", @password)
    here = request(cookie(here))

    {:ok, changed} = AuthPlug.change_password(here, nil, @other)
    assert request(cookie(changed)).assigns.datumo_auth
    refute request(cookie(there)).assigns[:datumo_auth]

    {[_], [notice]} = mails(store)
    assert notice.subject == "[host] password_changed"

    # A session that isn't a fresh sign-in needs the current password.
    actor = request(cookie(changed)).assigns.datumo_auth

    assert {:error, :reauthenticate} =
             exec("Change password", %{password: @password, session_token: Token.new()}, actor)

    assert {:error, :wrong_password} =
             exec("Change password", %{password: @password, current_password: "wrong one"}, actor)

    assert {:ok, _} =
             exec("Change password", %{password: @password, current_password: @other}, actor)
  end

  test "sign out everywhere: the other devices are out, this one stays" do
    {:ok, _} = exec("Register account", %{email: "ana@example.com", password: @password})
    {:ok, a} = sign_in("ana@example.com", @password)
    {:ok, b} = sign_in("ana@example.com", @password)
    old = cookie(a)

    {:ok, a2} = AuthPlug.sign_out_everywhere(request(old))
    assert request(cookie(a2)).assigns.datumo_auth
    refute request(old).assigns[:datumo_auth]
    refute request(cookie(b)).assigns[:datumo_auth]

    # Signing in again right after, in the same second, works.
    {:ok, c} = sign_in("ana@example.com", @password)
    assert request(cookie(c)).assigns.datumo_auth
  end

  test "an erased account's sessions and keys stop at once", %{store: store} do
    {:ok, [%{account_id: id}]} =
      exec("Register account", %{email: "ana@example.com", password: @password})

    {:ok, conn} = sign_in("ana@example.com", @password)
    token = cookie(conn)
    key = Token.new()
    actor = request(token).assigns.datumo_auth
    {:ok, _} = exec("Issue API key", %{token: key, name: "cli"}, actor)
    assert Identity.from_key(key, HostV2.Model)

    :ok = Datumo.Store.Personal.erase(HostV2.Model, id, :account)

    refute request(token).assigns[:datumo_auth]
    refute Identity.from_key(key, HostV2.Model)

    # What the app's erasure automation records, and a mail owed to the
    # erased account is cancelled, not sent.
    assert {:ok, [%{reason: "erasure"}]} =
             exec("Revoke sessions", %{account_id: id, reason: "erasure"})

    {:ok, _} = exec("Request password reset", %{email: "ana@example.com"})
    assert {[], []} = mails(store)
  end

  test "invite only: nobody signs up from outside; an admin still registers" do
    key = {Datumo.Pack, Datumo.Auth}
    entry = :persistent_term.get(key)
    :persistent_term.put(key, put_in(entry.use.settings.sign_up, :invite_only))
    admin = admin()

    assert {:error, %{errors: [email: {_, [validation: :invite_only]}]}} =
             exec("Register account", %{email: "ana@example.com", password: @password}, nil)

    assert {:ok, _} =
             exec("Register account", %{email: "ana@example.com", password: @password}, admin)
  end

  test "a withdrawn invitation: its link stops, the email is free again", %{store: store} do
    admin = admin()
    {:ok, [sent]} = exec("Invite account", %{email: "ana@example.com"}, admin)
    {[_], [email]} = mails(store)
    token = Datumo.Mail.Test.token(email, "/invitation/")

    {:ok, _} = exec("Withdraw invitation", %{account_id: sent.account_id}, admin)

    assert {:error, :invalid_link} =
             exec("Accept invitation", %{token: token, password: @password})

    # Until the email is forgotten, the address is held.
    assert {:error, :invitation_being_withdrawn} =
             exec("Invite account", %{email: "ana@example.com"}, admin)

    assert [{_, :ok}] =
             Datumo.Processor.run_once(automation("Forget withdrawn invitation"), store)

    assert {:ok, [again]} =
             exec("Register account", %{email: "ana@example.com", password: @password})

    assert again.account_id != sent.account_id
  end

  test "the first admin: invited by the operator, once" do
    assert {:ok, %{link: "https://host.example/invitation/" <> token, mail: :on}} =
             Datumo.Auth.invite_admin("root@example.com", model: HostV2.Model)

    assert {:ok, _} = exec("Accept invitation", %{token: token, password: @password})
    {:ok, conn} = sign_in("root@example.com", @password)
    assert conn.assigns.datumo_auth.roles == ["admin"]

    assert {:error, :admin_exists} =
             Datumo.Auth.invite_admin("other@example.com", model: HostV2.Model)

    assert {:ok, _} =
             Datumo.Auth.invite_admin("other@example.com", model: HostV2.Model, force: true)
  end

  test "a link's token: the same for a request every time, never in its event" do
    a = Datumo.Auth.Link.token("r1")
    assert a == Datumo.Auth.Link.token("r1")
    assert a != Datumo.Auth.Link.token("r2")
    assert Datumo.Auth.Link.fingerprint("r1") == Token.fingerprint(a)
  end

  test "invite_admin over ssh: valid bash, the result as a line, the node never halted" do
    script =
      Mix.Tasks.Datumo.Auth.InviteAdmin.script(:shop, "you@example.com", force: false)

    path = Path.join(System.tmp_dir!(), "ia#{System.unique_integer([:positive])}.sh")
    File.write!(path, script)
    assert {_, 0} = System.cmd("bash", ["-n", path])
    File.rm(path)

    assert script =~ ~s|rpc 'case Datumo.Auth.invite_admin("you@example.com", [force: false])|
    refute script =~ "halt"

    # The expression the node runs parses.
    [_, expr] = Regex.run(~r/rpc '(.*)'$/m, script)
    assert {:ok, _} = Code.string_to_quoted(expr)
  end
end
