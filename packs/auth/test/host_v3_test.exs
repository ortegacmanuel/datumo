defmodule Datumo.Auth.HostV3ModelTest do
  # Version 3's scenarios, run in an app that brings it in.
  use Datumo.Model.Test, model: HostV3.Model
end

defmodule Datumo.Auth.V3Test do
  use ExUnit.Case, async: false

  alias Datumo.Auth.Identity

  @secret String.duplicate("s", 32)
  @password "correct horse battery staple"

  setup do
    {:ok, inner} = Datumo.Store.Memory.start_link()
    :persistent_term.put({HostV3, :store}, inner)

    start_supervised!(
      {Datumo.App,
       model: HostV3.Model,
       store: inner,
       start?: false,
       personal: [vault: {Datumo.Vault.Memory, []}, secret: @secret]}
    )

    {:ok, store: {Datumo.Store.Personal, HostV3.Model}}
  end

  defp exec(slice, params, actor \\ :system),
    do: HostV3.Model.execute("datumo.auth/" <> slice, params, actor)

  defp pending(actor), do: HostV3.Model.read("datumo.auth/Pending invitations", %{}, actor)

  defp automation(name),
    do: Enum.find(Datumo.App.automations(HostV3.Model), &(&1.name == "datumo.auth/" <> name))

  defp token(store, to) do
    {_, mails} = Datumo.Mail.Test.run(automation("Send account email"), store)
    mail = Enum.find(mails, &(&1.to == [{"", to}]))
    Datumo.Mail.Test.token(mail, "/invitation/")
  end

  defp admin do
    {:ok, [%{account_id: id}]} =
      exec("Register account", %{email: "root@example.com", password: @password})

    {:ok, _} = exec("Grant role", %{account_id: id, role: "admin"})
    Identity.actor(HostV3.Model, id, nil)
  end

  test "pending invitations: listed with their email until accepted or withdrawn", %{store: store} do
    admin = admin()
    {:ok, _} = exec("Invite account", %{email: "ana@example.com", locale: "es"}, admin)
    {:ok, _} = exec("Invite account", %{email: "bea@example.com", roles: ["admin"]}, admin)

    assert [%{email: "bea@example.com", roles: ["admin"]}, %{email: "ana@example.com"}] =
             pending(admin)

    # Only an admin reads it (the app's access).
    {:ok, [%{account_id: other}]} =
      exec("Register account", %{email: "otro@example.com", password: @password})

    assert {:error, _} = pending(Identity.actor(HostV3.Model, other, nil))

    # Invited again: still one row, with the newest link.
    [%{invitation_id: first} | _] = Enum.filter(pending(admin), &(&1.email == "ana@example.com"))
    {:ok, _} = exec("Invite account", %{email: "ana@example.com"}, admin)
    [ana] = Enum.filter(pending(admin), &(&1.email == "ana@example.com"))
    assert ana.invitation_id != first

    {:ok, _} =
      exec("Accept invitation", %{token: token(store, "ana@example.com"), password: @password})

    [bea] = pending(admin)
    assert bea.email == "bea@example.com"

    {:ok, _} = exec("Withdraw invitation", %{account_id: bea.account_id}, admin)
    assert pending(admin) == []
  end
end
